import Foundation
import SwiftUI
import NoiseCore

/// RPCs are serialized; playback is reconciled by the room generation, not by
/// arrival order or local wall-clock time. The realtime channel only invalidates
/// snapshots, with the same sparse fallback as the PWA.
@MainActor
final class ShareCoordinator:ObservableObject{
    @Published private(set) var snapshot:ShareSnapshot?
    @Published private(set) var preferred:ShareMode = .both
    @Published private(set) var busy=false
    @Published private(set) var error:String?
    @Published private(set) var waitingCommand=false
    @Published private(set) var requiresSync=false
    var people:[SocialPerson]{model?.socialDirectory?.friends ?? []}
    private weak var model:AppModel?
    private var epoch=UUID(),uid:String?
    private var loop:Task<Void,Never>?,realtime:Task<Void,Never>?,flight:Task<Void,Never>?
    private struct Work{
        let request:ShareRequest
        let done:CheckedContinuation<ShareSnapshot,Error>
    }
    private var work:[Work]=[]
    private var polling=false,pollAt=0.0,retryAt=0.0,internalDepth=0
    private var lastPublished:SharePublishedTransport?,publishBusy=false,forceSeek=false
    private var readyKey:String?,loadingKey:String?,startedKey:String?,startAttempt:String?,blockedKey:String?,resumeKey:String?
    private var startedAt=0.0,attemptAt=0.0,appliedEntry:String?,guestUnlocked=false
    private var pendingPrepare:DeviceTransport?,prepareRunning=false
    private var remoteCommandID:String?,commandDeadline=0.0,executed=Set<String>(),commandRunning=false
    private var notified=Set<String>(),partyApplied=Set<String>(),partyDurationSent:String?,partyCloseSent:String?
    private var partyCloseRetryAt=0.0,partyVotePending:String?
    private var abandon:ShareAbandon?,abandonRunning=false
        var room:ShareRoom?{snapshot?.room}
    var host:Bool{room?.host != nil && room?.host==uid}
    var guest:Bool{room != nil && !host}
    var party:ShareParty?{room?.party}
    var mode:ShareMode{room?.mode ?? preferred}
    var invited:[ShareInvite]{snapshot?.invites ?? []}
    var members:[ShareMember]{snapshot?.members ?? []}
    var active:Bool{room != nil}
    var applyingLocalTransport:Bool{internalDepth>0}
    var waiting:Bool{room?.waiting==true || waitingCommand || prepareRunning}
    var canUse:Bool{model?.shareAvailable==true && model?.player.djMode==false}
    var needsPlay:Bool{room?.mode == .both && (requiresSync || guest && !guestUnlocked || room?.phase=="paused")}
    private var now:Double{ProcessInfo.processInfo.systemUptime}

    func bind(_ model:AppModel){self.model=model}
    func start(){
        guard loop==nil,let model,let uid=model.account?.id,!model.isOffline else{return}
        self.uid=uid;let epoch=self.epoch
        abandon=(try? model.store.read(ShareAbandon.self,name:"share-abandon")).flatMap{$0.uid==uid ? $0:nil}
        pollAt=0
        loop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==epoch,self.model?.account?.id==uid else{return}
                self.tick()
                // Keep the synchronization barrier at 200 ms; no room means
                // the realtime channel can wake the otherwise idle coordinator.
                let delay=self.active || self.abandon != nil || self.waitingCommand ? 200:1000
                do{try await Task.sleep(for:.milliseconds(delay),tolerance:.milliseconds(30))}catch{return}
            }
        }
        realtime=Task{[weak self] in
            var backoff=2.0
            while !Task.isCancelled{
                guard let self,self.epoch==epoch,let client=self.model?.socialClient else{return}
                do{
                    try await client.listenShareSignals{[weak self] event in
                        await self?.receivedSignal(event,epoch:epoch)
                    }
                }catch{}
                guard self.epoch==epoch,!Task.isCancelled else{return}
                self.model?.friendActivity.disconnected();self.signal()
                do{try await Task.sleep(for:.seconds(backoff))}catch{return};backoff=min(45,backoff*2)
            }
        }
    }
    private func receivedSignal(_ event:InboxEvent,epoch:UUID){
        guard self.epoch==epoch else{return}
        switch event{
        case .connected:signal();model?.wakeDeviceSnapshot();model?.scheduleSocialRefresh();model?.friendActivity.connected()
        case .signal(let table,let payload):
            if table=="noise_share_signals"{signal()}
            else if table=="noise_device_signals"{model?.wakeDeviceSnapshot()}
            else if table=="directory-changed"{model?.scheduleSocialRefresh(payload.string)}
            else if ["noise_social_activity","noise_social_notifications"].contains(table){model?.friendActivity.signal(table:table,row:payload)}
        default:break
        }
    }
    func signal(){pollAt=min(pollAt,now)}
    func reloadPeople()async{await model?.refreshSocialDirectory(force:true)}
    func rememberAbandon(){
        guard host,let room,let uid,let model else{return}
        let marker=ShareAbandon(room:room.id,uid:uid)
        do{try model.store.write(marker,name:"share-abandon");abandon=marker}
        catch{model.notification="No se pudo guardar el cierre de Share."}
    }
    func stop(markHost:Bool=false){
        if markHost{rememberAbandon()}
        let pause=guest || room?.mode == .both
        epoch=UUID();loop?.cancel();loop=nil;realtime?.cancel();realtime=nil;flight?.cancel();flight=nil
        for item in work{item.done.resume(throwing:NoiseError.changedAccount)};work=[]
        if let player=model?.player{
            local{if pause{player.pauseCommand()};if guest{player.leaveRemoteDisplay()};player.configureShare(active:false,both:false,guest:false)}
        }
        snapshot=nil;uid=nil;busy=false;error=nil;waitingCommand=false;requiresSync=false;preferred = .both
        polling=false;pollAt=0;retryAt=0;lastPublished=nil;publishBusy=false;forceSeek=false
        clearBarrier();appliedEntry=nil;pendingPrepare=nil;prepareRunning=false;remoteCommandID=nil;commandDeadline=0;executed=[];commandRunning=false
        notified=[];partyApplied=[];partyDurationSent=nil;partyCloseSent=nil;partyCloseRetryAt=0;partyVotePending=nil;abandon=nil;abandonRunning=false;guestUnlocked=false
    }
    func deviceTakenOver(){model?.friendActivity.disconnected();stop();start()}
    private func local<T>(_ action:()->T)->T{internalDepth+=1;defer{internalDepth-=1};return action()}
    private func shareable(_ track:Track?)->Bool{
        guard let track else{return false}
        return !track.isLocal && track.visible != false && UUID(uuidString:track.id) != nil && track.source != nil
    }
    private func transport(playing:Bool?=nil,position:Double?=nil)->DeviceTransport{
        guard let p=model?.player,shareable(p.track)else{return .init(track:nil,entry:nil,position:0,duration:0,playing:false)}
        return DeviceTransport(track:p.track?.id,entry:p.shareEntry,position:position ?? p.position,duration:p.duration,playing:playing ?? p.deviceTransport.playing)
    }
    private func request(_ value:ShareRequest)async throws->ShareSnapshot{
        guard model?.shareAvailable==true,uid==model?.account?.id,!Task.isCancelled,work.count<32 else{throw NoiseError.unauthorized}
        return try await withCheckedThrowingContinuation{continuation in
            work.append(Work(request:value,done:continuation));drain()
        }
    }
    private func drain(){
        guard flight==nil else{return}
        let epoch=self.epoch
        flight=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==epoch{self.flight=nil;if !self.work.isEmpty{self.drain()}}}
            while self.epoch==epoch,!self.work.isEmpty,!Task.isCancelled{
                let item=self.work.removeFirst()
                do{
                    guard let model=self.model,model.shareAvailable,let client=model.socialClient,let uid=self.uid,model.account?.id==uid else{throw NoiseError.changedAccount}
                    let next=try await client.noiseShare(item.request,previous:self.snapshot,expectedUID:uid)
                    guard self.epoch==epoch,model.account?.id==uid,!Task.isCancelled else{throw NoiseError.changedAccount}
                    self.retryAt=0;self.error=nil;self.merge(next)
                    if let error=next.partyError,!error.isEmpty{throw ShareFailure(message:error)}
                    item.done.resume(returning:next)
                }catch{
                    if self.epoch==epoch{
                        if !(error is ShareFailure){self.retryAt=self.now+15};self.error=error.localizedDescription
                        if item.request.action == .publish{self.lastPublished=nil}
                    }
                    item.done.resume(throwing:error)
                }
            }
        }
    }
    private func submit(_ request:ShareRequest,completion:((Bool)->Void)?=nil){
        let epoch=self.epoch
        Task{[weak self] in
            guard let self else{return}
            do{_ = try await self.request(request);if self.epoch==epoch{completion?(true)}}
            catch{if self.epoch==epoch{self.error=error.localizedDescription;completion?(false)}}
        }
    }
    private func clearBarrier(){
        readyKey=nil;loadingKey=nil;startedKey=nil;startAttempt=nil;blockedKey=nil;resumeKey=nil;startedAt=0;attemptAt=0
    }
    private func merge(_ next:ShareSnapshot){
        guard let model else{return}
        let old=room,oldGuest=guest,new=next.room
        let changedRoom=old?.id != new?.id,changedKey=old?.key != new?.key
        if changedRoom{
            lastPublished=nil;waitingCommand=false;remoteCommandID=nil;executed=[];commandRunning=false;appliedEntry=nil;partyApplied=[];partyDurationSent=nil;partyCloseSent=nil;partyCloseRetryAt=0;partyVotePending=nil
            if old != nil && new==nil{
                local{if oldGuest || old?.mode == .both{model.player.pauseCommand()};if oldGuest{model.player.leaveRemoteDisplay()}}
                guestUnlocked=false;requiresSync=false;model.notification="Terminó tu sesión de Nøise Share."
            }
        }
        if changedKey{clearBarrier()}
        if old?.mode != new?.mode, new?.mode == .both{local{model.player.pauseCommand()}}
        snapshot=next
        if changedRoom,new != nil{model.enterSharedPlayback()}
        local{model.player.configureShare(active:new != nil,both:new?.mode == .both,guest:guest)}
        if party != nil,host,model.player.repeatMode != .off{model.player.repeatMode = .off}
        if old?.party != nil,new?.party==nil{model.player.clearPartyWinner()}
        if old?.party?.round != new?.party?.round{partyDurationSent=nil;partyCloseSent=nil;partyCloseRetryAt=0;partyVotePending=nil}
        for invite in next.invites where notified.insert(invite.id).inserted{model.notification=invite.name+" te invitó a Nøise Share.";model.inbox.notify(.system,invite.name+" te invitó a Nøise Share.",id:invite.id)}
        notified.formIntersection(next.invites.map(\.id))
        if let result=new?.commandResult,result==remoteCommandID{
            if new?.commandOK==false{model.notification="El anfitrión no pudo completar el cambio."}
            waitingCommand=false;remoteCommandID=nil
        }
        if changedRoom,new==nil{model.refillRecommendations()}
    }
    private func tick(){
        guard let model,model.shareAvailable,model.account?.id==uid else{return}
        if let snapshot,room != nil,snapshot.leaseExpired(),retryAt>0{
            let wasHost=host;stop(markHost:true);model.notification=wasHost ? "Nøise Share finalizado por falta de conexión.":"Sin conexión. Se recuperará la sesión al volver.";start();return
        }
        if let abandon,!abandonRunning,now>=retryAt{
            abandonRunning=true
            submit(.init(.abandon,["p_room":.string(abandon.room)])){[weak self] ok in
                guard let self else{return}
                self.abandonRunning=false
                if ok{self.abandon=nil;try? self.model?.store.removeState(name:"share-abandon")}
            }
            return
        }
        if abandon != nil{return}
        if !polling,now>=pollAt,now>=retryAt{
            polling=true;pollAt=now+(room==nil ? 120:30)
            let value=room.map{ShareRequest(.heartbeat,["p_room":.string($0.id)])} ?? ShareRequest(.snapshot)
            submit(value){[weak self] _ in self?.polling=false}
        }
        if waitingCommand,now>=commandDeadline{
            waitingCommand=false;remoteCommandID=nil;model.notification="El anfitrión no confirmó el cambio.";signal()
        }
        guard let room,let snapshot,now>=retryAt else{return}
        if host,let command=room.command,room.party==nil,!commandRunning,executed.insert(command.id).inserted{
            if executed.count>128{executed=[command.id]}
            commandRunning=true;let epoch=self.epoch
            Task{[weak self] in await self?.execute(command,roomID:room.id,epoch:epoch)}
        }
        reconcile(room,snapshot: snapshot)
        observeParty(room,snapshot:snapshot)
        if host,room.mode == .single,room.phase != "preparing",!busy,!commandRunning,!model.player.loading,!publishBusy{
            let value=transport()
            if SharePublishedTransport.changed(value,previous:lastPublished,uptime:now,seek:forceSeek){
                forceSeek=false;lastPublished=SharePublishedTransport(value,uptime:now);publishBusy=true
                submit(.transport(.publish,room:room.id,transport:value)){[weak self] _ in self?.publishBusy=false}
            }
        }
    }
    private func reconcile(_ r:ShareRoom,snapshot:ShareSnapshot){
        guard let model,!commandRunning,!prepareRunning else{return}
        let p=model.player,k=r.key
        if r.mode == .single{
            if guest{
                let song=r.trackID.flatMap{model.track($0)}
                let display=DeviceTransport(track:r.trackID,entry:r.entry,position:r.position,duration:r.duration>0 ? r.duration:song?.duration ?? 0,playing:r.playing)
                local{p.applyRemoteDisplay(song:song,state:display,position:min(display.duration>0 ? display.duration:86400,snapshot.position()))}
            }else if r.phase=="preparing"{
                if blockedKey != k{blockedKey=k;local{p.seek(r.position);p.playCommand()}}
                if p.playing,!p.loading,!publishBusy{
                    publishBusy=true;let value=transport()
                    lastPublished=SharePublishedTransport(value,uptime:now)
                    submit(.transport(.publish,room:r.id,transport:value)){[weak self] _ in self?.publishBusy=false}
                }
            }
            return
        }
        if r.phase=="paused"{
            local{if p.wantsLocalPlayback{p.pauseCommand()}}
            if guest,let song=r.trackID.flatMap({model.track($0)}),p.track?.id != song.id{
                let display=DeviceTransport(track:song.id,entry:r.entry,position:r.position,duration:song.duration,playing:false)
                local{p.applyRemoteDisplay(song:song,state:display,position:r.position)}
            }
            return
        }
        if r.phase=="preparing"{
            if p.wantsLocalPlayback{local{p.pauseCommand()}}
            if guest && !guestUnlocked || requiresSync{return}
            guard let song=r.trackID.flatMap({model.track($0)}),shareable(song)else{error="La canción no está disponible en este dispositivo.";return}
            if loadingKey != k{
                loadingKey=k;let newEntry=appliedEntry != r.entry;appliedEntry=r.entry
                local{p.prepareShare(song,offset:r.position,guest:guest,newEntry:newEntry)}
            }
            if p.error != nil,blockedKey != k{blockedKey=k;requiresSync=true;submit(.barrier(.blocked,room:r));return}
            if p.sharePrepared(trackID:song.id,position:r.position),readyKey != k{
                readyKey=k
                submit(.barrier(.ready,room:r)){[weak self] ok in if !ok,self?.room?.key==k{self?.readyKey=nil}}
            }
            return
        }
        guard r.phase=="scheduled",let remaining=snapshot.secondsToStart() else{return}
        if startedKey==k{
            if now-startedAt>15,r.startedCount<r.joinedCount,blockedKey != k{
                blockedKey=k;local{p.pauseCommand()};submit(.barrier(.blocked,room:r));return
            }
            if p.playing,!p.loading,abs(p.position-snapshot.position())>2.5{local{p.seek(snapshot.position())}}
            if host,!p.wantsLocalPlayback,!p.loading,p.position>=max(0,p.duration-0.25),blockedKey != k{
                blockedKey=k;submit(.transport(.publish,room:r.id,transport:transport(playing:false)))
            }
            return
        }
        if guest && (!guestUnlocked || requiresSync){return}
        if readyKey != k{
            if host{
                guard p.track?.id==r.trackID else{return}
                if blockedKey != k{blockedKey=k;prepareHost(snapshot.position())}
            }else if remaining<=0{recoverGuest(r,snapshot:snapshot)}
            return
        }
        if startAttempt==k{
            if p.playing{
                startedKey=k;startedAt=now;submit(.barrier(.started,room:r)){[weak self] ok in if !ok,self?.room?.key==k{self?.startedKey=nil;self?.startAttempt=nil}}
            }else if blockedKey != k && (now-attemptAt>5 || p.error != nil){
                blockedKey=k;requiresSync=true;local{p.pauseCommand()};submit(.barrier(.blocked,room:r))
            }
            return
        }
        guard remaining<=0,blockedKey != k else{return}
        if remaining < -2{
            if guest{recoverGuest(r,snapshot:snapshot)}else{blockedKey=k;submit(.barrier(.blocked,room:r))}
            return
        }
        guard let track=r.trackID,p.sharePrepared(trackID:track,position:r.position)else{blockedKey=k;requiresSync=true;submit(.barrier(.blocked,room:r));return}
        startAttempt=k;attemptAt=now;local{p.playCommand()}
    }
    private func recoverGuest(_ r:ShareRoom,snapshot:ShareSnapshot){
        guard guest,guestUnlocked,!requiresSync,let model,let song=r.trackID.flatMap({model.track($0)}),shareable(song)else{return}
        let k=r.key,position=snapshot.position()
        if resumeKey != k{
            resumeKey=k;appliedEntry=r.entry;local{model.player.prepareShare(song,offset:position,guest:true,newEntry:true)}
        }
        if model.player.error != nil{requiresSync=true;return}
        if model.player.sharePrepared(trackID:song.id,position:model.player.position){
            if abs(model.player.position-position)>1.5{
                local{model.player.seek(position)}
                return
            }
            readyKey=k;startAttempt=k;attemptAt=now;local{model.player.playCommand()}
        }
    }
    func playerAskedToStart(_ track:Track,position:Double){
        guard host,room?.mode == .both else{return}
        guard shareable(track)else{model?.notification="Esta canción no está disponible para compartir.";return}
        prepareHost(position)
    }
    private func prepareHost(_ position:Double){
        guard host,let room,room.mode == .both,let model,shareable(model.player.track)else{return}
        local{model.player.pauseCommand()}
        pendingPrepare=transport(playing:true,position:position)
        guard !prepareRunning else{return}
        prepareRunning=true;let epoch=self.epoch
        Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==epoch{self.prepareRunning=false}}
            while let value=self.pendingPrepare,self.epoch==epoch,self.room?.id==room.id{
                self.pendingPrepare=nil
                do{_ = try await self.request(.transport(.prepare,room:room.id,transport:value))}
                catch{if self.epoch==epoch{self.error=error.localizedDescription;self.requiresSync=true}}
            }
        }
    }
    func gate(_ type:String,track:Track?,position:Double)->Bool{
        guard internalDepth==0,let room,let model else{return false}
        if guest{
            switch type{
            case "select","enqueue":
                guard shareable(track),let track else{model.notification="Esta canción no está disponible para compartir.";return true}
                if party != nil{propose(track)}else if type=="select"{remoteCommand("select",position:0,track:track)}else{model.notification="El anfitrión administra la cola."}
            case "shuffle","repeat":model.notification="El anfitrión administra la cola."
            case "toggle" where needsPlay:unlock()
            case "play" where needsPlay:unlock()
            default:if party==nil,["toggle","play","pause","next","prev","seek"].contains(type){remoteCommand(type,position:position,track:nil)}
            }
            return true
        }
        if party != nil,type=="repeat"{model.notification="La repetición está desactivada durante Nøise Party.";return true}
        if (type=="select" || type=="enqueue"),!shareable(track){model.notification="Esta canción no está disponible para compartir.";return true}
        if room.mode == .single{if type=="seek"{forceSeek=true};return false}
        switch type{
        case "toggle":
            if model.player.wantsLocalPlayback || room.phase=="preparing" || room.phase=="scheduled"{pauseHost()}
            else{prepareHost(model.player.position)}
            return true
        case "play":if !model.player.wantsLocalPlayback{prepareHost(model.player.position)};return true
        case "pause":pauseHost();return true
        case "seek" where room.phase=="preparing" || room.playing:prepareHost(position);return true
        default:return false
        }
    }
    private func pauseHost(){
        guard let room,let model else{return}
        pendingPrepare=nil;local{model.player.pauseCommand()}
        submit(.transport(.publish,room:room.id,transport:transport(playing:false)))
    }
    private func remoteCommand(_ type:String,position:Double,track:Track?){
        guard guest,!waitingCommand,party==nil,let room else{return}
        waitingCommand=true;commandDeadline=now+20;remoteCommandID=nil;let epoch=self.epoch
        Task{[weak self] in
            guard let self else{return}
            do{
                let value=try await self.request(.init(.command,["p_room":.string(room.id),"p_command":.string(type),"p_position":.number(MixPlan.clamp(position,0,86400)),"p_track":track.map{.string($0.id)} ?? .null]))
                guard self.epoch==epoch,self.room?.id==room.id else{return}
                let id=value.room?.pendingCommand;self.remoteCommandID=id
                if id==nil || value.room?.commandResult==id{self.waitingCommand=false;if value.room?.commandOK==false{self.model?.notification="El anfitrión no pudo completar el cambio."}}
            }catch{if self.epoch==epoch{self.waitingCommand=false;self.error=error.localizedDescription}}
        }
    }
    private func execute(_ command:DeviceSessionState.Command,roomID:String,epoch:UUID)async{
        guard let model,host,room?.id==roomID else{return}
        var ok=false
        defer{if self.epoch==epoch,self.room?.id==roomID{commandRunning=false;submit(.init(.ack,["p_room":.string(roomID),"p_command":.string(command.id),"p_playing":.bool(ok)]))}}
        guard (snapshot?.serverNow() ?? 0)-command.at<=30000 else{return}
        let p=model.player
        switch command.type{
        case "select":guard let song=command.track.flatMap({model.track($0)}),shareable(song)else{return};p.selectShareHost(song,play:true)
        case "next":p.next()
        case "prev":p.previous()
        case "seek":p.seek(command.position)
        case "pause":p.pauseCommand()
        case "play":p.playCommand()
        case "toggle":p.toggle()
        default:return
        }
        let deadline=now+10
        while (prepareRunning || room?.mode == .single && p.loading),now<deadline,self.epoch==epoch,room?.id==roomID{
            do{try await Task.sleep(for:.milliseconds(100))}catch{return}
        }
        guard self.epoch==epoch,room?.id==roomID,!prepareRunning,p.error==nil,room?.mode != .both || !requiresSync else{return}
        if room?.mode == .single{
            guard !p.loading else{return}
            let value=transport();lastPublished=SharePublishedTransport(value,uptime:now)
            do{_ = try await request(.transport(.publish,room:roomID,transport:value))}catch{return}
        }
        guard self.epoch==epoch,room?.id==roomID else{return}
        ok=p.track != nil && p.error==nil && (command.type != "select" || p.track?.id==command.track)
    }
    func action(_ action:ShareAction,id:String?=nil,mode:ShareMode?=nil)async{
        guard canUse,!busy,let model else{self.error="Conecta tu cuenta para usar Nøise Share.";return}
        if action == .mode,room==nil,let mode{preferred=mode;return}
        busy=true;let epoch=self.epoch
        defer{if self.epoch==epoch{busy=false}}
        do{
            if action == .invite,room==nil{
                let value=transport()
                guard value.track != nil else{throw ShareFailure(message:"Elige una canción de tu catálogo.")}
                _=try await request(.init(.create,["p_mode":.string(preferred.rawValue)]))
                guard let room else{throw NoiseError.invalidResponse}
                if room.mode == .both{
                    local{model.player.pauseCommand()}
                    _=try await request(.transport(value.playing ? .prepare:.publish,room:room.id,transport:value))
                }else{
                    lastPublished=SharePublishedTransport(value,uptime:now);_=try await request(.transport(.publish,room:room.id,transport:value))
                }
            }
            if action == .accept{guestUnlocked=true;requiresSync=false;local{model.player.pauseCommand()}}
            let roomID=(action == .accept || action == .decline) ? id:room?.id
            guard let roomID else{throw NoiseError.invalidResponse}
            var args:[String:JSONValue]=["p_room":.string(roomID)]
            if action == .invite || action == .remove{guard let id else{throw NoiseError.invalidFile};args["p_user"] = .string(id)}
            if action == .mode{guard host,let mode,mode != room?.mode else{return};local{model.player.pauseCommand()};args["p_mode"] = .string(mode.rawValue)}
            if action == .partyEnable || action == .partyDisable{guard host else{return};args["p_duration"] = .number(transport().duration)}
            if [.accept,.decline,.end,.leave].contains(action){args["p_user"] = .null}
            _=try await request(.init(action,args))
        }catch{if self.epoch==epoch{self.error=error.localizedDescription;model.notification=error.localizedDescription}}
    }
    func unlock(){
        guestUnlocked=true;requiresSync=false
        guard let room,room.mode == .both else{return}
        if room.phase=="paused"{if host{prepareHost(model?.player.position ?? room.position)}else if party==nil{remoteCommand("play",position:0,track:nil)}}
        else if room.phase=="preparing"{loadingKey=nil;readyKey=nil;blockedKey=nil}
        else if room.phase=="scheduled",host{prepareHost(snapshot?.position() ?? room.position)}
        else if guest{readyKey=nil;startAttempt=nil;resumeKey=nil;blockedKey=nil}
    }
    private func observeParty(_ room:ShareRoom,snapshot:ShareSnapshot){
        guard host,let p=room.party,let model,model.player.shareEntry==p.entry,model.player.track?.id==p.track else{return}
        if p.closed{
            let marker=room.id+":"+p.round
            guard let winner=p.winner,partyApplied.insert(marker).inserted else{return}
            guard let track=model.track(winner),shareable(track)else{model.notification="La canción ganadora no está disponible.";return}
            model.player.insertPartyWinner(track);model.notification="Ganó "+track.title;return
        }
        let duration=model.player.duration
        if duration>0,abs(duration-p.duration)>1,partyDurationSent != p.round{
            partyDurationSent=p.round;submit(.init(.partyDuration,["p_room":.string(room.id),"p_entry":.string(p.entry),"p_duration":.number(MixPlan.clamp(duration,0,86400))])){[weak self] ok in if !ok{self?.partyDurationSent=nil}};return
        }
        if p.duration>0,room.playing,p.remaining(position:snapshot.position())<=0,partyCloseSent != p.round,now>=partyCloseRetryAt{
            partyCloseSent=p.round;partyCloseRetryAt=now+0.8
            submit(.init(.partyClose,["p_room":.string(room.id),"p_entry":.string(p.round)])){[weak self] _ in if self?.party?.closed != true{self?.partyCloseSent=nil}}
        }
    }
    func propose(_ track:Track){
        guard let room,let party,!party.closed,shareable(track)else{model?.notification="La votación terminó o la canción no está disponible.";return}
        submit(.init(.partyPropose,["p_room":.string(room.id),"p_entry":.string(party.round),"p_track":.string(track.id)])){[weak self] ok in if ok{self?.model?.notification="Propuesta enviada"}}
    }
    func vote(_ id:String){
        guard let room,let party,!party.closed,let uid,party.votes[uid]==nil,partyVotePending != party.round,party.candidates.contains(where:{$0.id==id})else{return}
        partyVotePending=party.round
        submit(.init(.partyVote,["p_room":.string(room.id),"p_entry":.string(party.round),"p_track":.string(id)])){[weak self] _ in if self?.partyVotePending==party.round{self?.partyVotePending=nil}}
    }
    func partyRemaining()->Double{guard let p=party,let snapshot else{return 0};return p.remaining(position:snapshot.position())}
    private struct ShareFailure:LocalizedError{let message:String;var errorDescription:String?{message}}
}
