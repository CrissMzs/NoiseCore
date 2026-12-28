import Foundation
import Combine
import AVFoundation
import MediaPlayer
import NoiseCore

/// A single native audio transport for iOS, independent of the macOS UI.
@MainActor
final class MobilePlayer: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published var error: String?
    private var engine = AVPlayer()
    private let pcm=LocalPCMTransport()
    let systemNowPlaying=SystemNowPlaying()
    private var usingPCM=false
    private var pcmSegment:UUID?
    private var preparedNext:String?
    @Published private(set) var blendProgress=0.0
    private var restoringOrder=false
    @Published var shuffle=false{didSet{
        guard shuffle != oldValue,!restoringOrder else{return}
        if shuffle,!pcm.hasCommittedNext,queue.indices.contains(index){queue=Array(queue.prefix(index+1))+queue.dropFirst(index+1).shuffled()}
        refreshMix();persist()
    }}
    enum RepeatMode:String,CaseIterable{case off,all,one}
    @Published var repeatMode=RepeatMode.off{didSet{if !restoringOrder{refreshMix();persist()}}}
    var vocals:((URL)->(URL,Double)?)?{didSet{pcm.vocals=vocals}}
    private var recovery:Task<Void,Never>?
    private var retries=0
    private var lastAdvance=Date.distantPast
    private var advancePosition=0.0
    private var streamOpened=Date.distantPast

    var audioPreferences=NativeAudioPreferences(){didSet{effects?.configure(audioPreferences,visual:visualActive);incomingEffects?.configure(audioPreferences,visual:visualActive);pcm.applyEQ(audioPreferences.equalizer);pcm.setNormalization(audioPreferences.normalization);refreshMix()}}
    private var effects:StreamAudioEffects?
    private var incomingEffects:StreamAudioEffects?
    private var visualActive=false
    private var visualRequested=false
    private var lowPower=false
    var visualAmplitude:Double{playing ? (usingPCM ? pcm.visualAmplitude:effects?.amplitude ?? 0):0}
    func useVisualMeter(_ active:Bool){visualRequested=active;updateVisualMeter()}
    func setLowPower(_ active:Bool){guard lowPower != active else{return};lowPower=active;updateVisualMeter()}
    private func updateVisualMeter(){
        let active=visualRequested && !lowPower
        guard visualActive != active else{return}
        visualActive=active;pcm.setVisualMeter(active);effects?.configure(audioPreferences,visual:active);incomingEffects?.configure(audioPreferences,visual:active)
    }
    private func installEffects(_ item:AVPlayerItem,incoming:Bool=false){
        guard let effect=StreamAudioEffects()else{return}
        effect.configure(audioPreferences,visual:visualActive)
        if incoming{incomingEffects=effect}else{effects=effect}
        Task{[weak self,weak item] in
            guard let self,let item,let tracks=try? await item.asset.loadTracks(withMediaType:.audio),let track=tracks.first else{return}
            guard incoming ? self.incomingEffects === effect : self.effects === effect else{return}
            item.audioMix=effect.mix(track:track)
        }
    }

    private var localPlayback=false
    private(set) var entry=UUID()
    var sample:((Track,UUID,Double,Double,Double,Bool)->Void)?
    var boundary:((ListenBoundary)->Void)?
    var fillQueue:((Track)->[Track])?
    var crossfade:Double=0{didSet{refreshMix()}}
    var originPlaylist:String?
    var originAlbum:String?
    var mixForPair:((Track,Track)->MixPlan?)?
    private var overlap:AVPlayer?
    private var overlapStart:Double=0
    private var overlapTarget:Int?
    private var overlapPlan:MixPlan?
    private var overlapFlight:Task<Void,Never>?
    private var clock: Any?
    private var status: NSKeyValueObservation?
    private var ended: NSObjectProtocol?
    private var interruption: NSObjectProtocol?
    private var routeChange: NSObjectProtocol?
    private var commands: [(MPRemoteCommand, Any)] = []
    private var flight: Task<Void,Never>?
    private var epoch = UUID()
    private var wantsPlay = false
    private var resumeAfterInterruption = false
    private var lastSave = Date.distantPast
    private var savedQueueState:QueueState?
    private var queueUpdatedMS:Double?
    var canPersistQueue:(()->Bool)?
    var localURL: ((Track)->URL?)?
    var remoteURL: ((Track) async throws -> URL)?
    var canPlay: ((Track)->Bool)?
    var didChange: ((Track?)->Void)?
    var save: ((PlaybackSnapshot)->Void)?

    init() {
        attachClock()
        pcm.onPosition={[weak self] value,playing,loading in self?.pcmPosition(value,playing:playing,loading:loading)}
        pcm.onEnd={[weak self] in self?.advance(automatic:true)}
        pcm.onError={[weak self] _ in guard let self,let song=self.track,self.usingPCM else{return};self.load(song,offset:self.position,play:self.wantsPlay,preferPCM:false,continuation:true)}
        setupNotifications()
        installCommands()
    }
    private func attachClock(){
        let observed=engine
        clock = engine.addPeriodicTimeObserver(forInterval: CMTime(seconds:0.15,preferredTimescale:600),queue:.main){[weak self,weak observed] value in
            Task { @MainActor in
                guard let self,self.engine === observed,!self.usingPCM,self.track != nil,value.seconds.isFinite else{return}
                self.position=max(0,value.seconds)
                if abs(self.position-self.advancePosition)>0.45{self.advancePosition=self.position;self.lastAdvance=Date();self.retries=0}
                self.playing=self.engine.timeControlStatus == .playing
                if self.wantsPlay,self.engine.currentItem?.status == .readyToPlay {self.loading=self.engine.timeControlStatus == .waitingToPlayAtSpecifiedRate}
                if self.playing,let track=self.track{
                    self.sample?(track,self.entry,self.position,self.duration,1,self.localPlayback)
                    self.updateOverlap()
                }
                self.publish()
                if Date().timeIntervalSince(self.lastSave)>5{self.persist()}
            }
        }
    }
    private func setupNotifications(){
        interruption=NotificationCenter.default.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main){[weak self] notification in
            let type=notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options=notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task{@MainActor in
                guard let self,let type,let event=AVAudioSession.InterruptionType(rawValue:type) else{return}
                if event == .began{self.resumeAfterInterruption=self.wantsPlay;self.pause()}
                else if self.resumeAfterInterruption,AVAudioSession.InterruptionOptions(rawValue:options).contains(.shouldResume){self.resumeAfterInterruption=false;self.resume()}
            }
        }
        routeChange=NotificationCenter.default.addObserver(forName:AVAudioSession.routeChangeNotification,object:nil,queue:.main){[weak self] notification in
            let reason=notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue{Task{@MainActor in self?.pause()}}
        }
    }
    private func activate() throws {
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playback,mode:.default)
        try session.setActive(true)
    }
    func start(_ rows:[Track],at id:String,offset:Double=0){
        guard let i=rows.firstIndex(where:{$0.id==id})else{return}
        queue=shuffle ? [rows[i]]+rows.indices.filter{$0 != i}.map{rows[$0]}.shuffled():rows;index=shuffle ? 0:i;load(rows[i],offset:max(0,rows[i].duration>0 ? min(rows[i].duration,offset):offset),play:true)
    }
    var transport:DeviceTransport{.init(track:track?.id,entry:track == nil ? nil:entry.uuidString.lowercased(),position:position,duration:duration,playing:playing && !loading)}
    var wantsPlayback:Bool{wantsPlay}
    private var seekingShared=false
    var sharedReady:Bool{engine.currentItem?.status == .readyToPlay && !loading && !seekingShared}
    func prepareShared(_ song:Track,at position:Double){
        if track?.id != song.id || !queue.indices.contains(index){queue=[song];index=0};load(song,offset:position,play:false,preferPCM:false,continuation:track?.id==song.id,preparePaused:true)
    }
    func selectShared(_ song:Track,at position:Double,play:Bool){originPlaylist=nil;originAlbum=nil;queue=[song];index=0;load(song,offset:position,play:play,preferPCM:false,preparePaused:!play)}
    func insertNext(_ song:Track){guard !pcm.hasCommittedNext else{return};let at=min(queue.count,index+1);queue.insert(song,at:at);preparedNext=nil;refreshMix();persist()}
    func restore(_ snapshot:PlaybackSnapshot,rows:[Track]){
        let lookup=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        guard snapshot.trackIDs.indices.contains(snapshot.index),let selected=lookup[snapshot.trackIDs[snapshot.index]]else{return}
        let prefix=snapshot.trackIDs.prefix(snapshot.index).compactMap{lookup[$0]}
        queue=prefix+[selected]+snapshot.trackIDs.dropFirst(snapshot.index+1).compactMap{lookup[$0]}
        index=prefix.count;queueUpdatedMS=snapshot.queueUpdatedMS;savedQueueState=QueueState(snapshot);originPlaylist=snapshot.originPlaylist;originAlbum=snapshot.originAlbum;restoringOrder=true;shuffle=snapshot.shuffle;repeatMode=RepeatMode(rawValue:snapshot.repeatMode) ?? .off;restoringOrder=false
        load(selected,offset:snapshot.position,play:false)
    }
    private func load(_ song:Track,offset:Double,play:Bool,preferPCM:Bool=true,continuation:Bool=false,recovering:Bool=false,preparePaused:Bool=false){
        boundary?(continuation ? .seek:.switchTrack);if !continuation{entry=UUID()};cancelOverlap()
        if !recovering{retries=0};lastAdvance=Date();advancePosition=offset
        recovery?.cancel();recovery=nil
        flight?.cancel();epoch=UUID();let token=epoch
        clearItem()
        track=song;position=max(0,offset);duration=song.duration;wantsPlay=play;playing=false;error=nil
        loading=play || preparePaused;didChange?(song);persist();publish(force:true)
        // Restoring a nonlocal track must not sign or contact the server until Play.
        if !play && !preparePaused{return}
        if let file=localURL?(song){
            if preferPCM && play{
                usingPCM=true;localPlayback=true
                flight=Task{[weak self] in
                    guard let self else{return}
                    do{try self.activate();try await self.pcm.start(url:file,index:self.index,offset:offset,play:self.wantsPlay);guard self.epoch==token else{return};self.pcm.setPlaying(self.wantsPlay);self.refreshMix()}
                    catch{guard self.epoch==token,!Task.isCancelled else{return};self.pcm.stop();self.usingPCM=false;self.install(file,offset:offset,token:token)}
                }
            }else{install(file,offset:offset,token:token)}
            return
        }
        flight=Task(priority:.userInitiated){[weak self] in
            guard let self,let resolve=self.remoteURL else{return}
            do{
                let url=try await resolve(song)
                guard self.epoch==token,!Task.isCancelled else{return}
                if self.localURL?(song) != nil{self.load(song,offset:offset,play:self.wantsPlay,continuation:true);return};self.install(url,offset:offset,token:token)
            }catch{
                guard self.epoch==token,!Task.isCancelled else{return}
                if let file=self.localURL?(song){self.install(file,offset:offset,token:token);return}
                if self.recover(force:true){return};self.loading=false;self.wantsPlay=false;self.error=error.localizedDescription;self.publish()
            }
        }
    }
    private func install(_ url:URL,offset:Double,token:UUID){
        guard token==epoch else{return}
        localPlayback=url.isFileURL;streamOpened=Date()
        let item=AVPlayerItem(url:url)
        engine.replaceCurrentItem(with:item);installEffects(item)
        status=item.observe(\.status,options:[.initial,.new]){[weak self,weak item] _,_ in
            Task{@MainActor in
                guard let self,let item,self.epoch==token,self.engine.currentItem===item else{return}
                switch item.status{
                case .readyToPlay:
                    if item.duration.seconds.isFinite,item.duration.seconds>0{self.duration=item.duration.seconds}
                    self.loading=false;self.publish()
                case .failed:
                    if self.recover(force:true){return};self.error=item.error?.localizedDescription ?? "No se pudo reproducir.";self.wantsPlay=false;self.loading=false;self.playing=false;self.publish()
                default:break
                }
            }
        }
        ended=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){[weak self] _ in
            Task{@MainActor in guard let self,self.epoch==token else{return};self.advance(automatic:true)}
        }
        if offset>0{
            seekingShared=true
            engine.seek(to:CMTime(seconds:offset,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero){[weak self] _ in
                Task{@MainActor in guard let self,self.epoch==token else{return};self.seekingShared=false;if self.wantsPlay{self.begin()}}
            }
        }else if wantsPlay{begin()}
    }
    private func begin(){
        do{try activate();engine.play();playing=true;watch();publish()}
        catch{self.error=error.localizedDescription;wantsPlay=false;loading=false;playing=false;publish(force:true)}
    }
    func toggle(){if wantsPlay{pause()}else{resume()}}
    func resume(){
        guard let track else{return}
        if usingPCM{wantsPlay=true;do{try activate();pcm.setPlaying(true)}catch{self.error=error.localizedDescription};return}
        if !localPlayback,localURL?(track) != nil || (!localPlayback && Date().timeIntervalSince(streamOpened)>300){load(track,offset:position,play:true,continuation:true);return}
        if engine.currentItem==nil || engine.currentItem?.status == .failed {load(track,offset:position,play:true);return}
        wantsPlay=true;lastAdvance=Date();advancePosition=position;retries=0;begin();persist()
    }
    func pause(){boundary?(.pause);cancelOverlap();recovery?.cancel();recovery=nil;wantsPlay=false;pcm.setPlaying(false);engine.pause();playing=false;loading=false;persist();publish()}
    func seek(_ time:Double){
        guard time.isFinite,track != nil else{return}
        boundary?(.seek);cancelOverlap();position=min(max(0,time),max(0,duration));lastAdvance=Date();advancePosition=position
        if usingPCM,let track{load(track,offset:position,play:wantsPlay,continuation:true);return}
        engine.seek(to:CMTime(seconds:position,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
        persist();publish(force:true)
    }
    func next(){advance(automatic:false)}
    private func advance(automatic:Bool){
        if automatic{boundary?(.ended)}
        if automatic,repeatMode == .one,let track{load(track,offset:0,play:true);return}
        if repeatMode == .all,!queue.indices.dropFirst(index+1).contains(where:{canPlay?(queue[$0]) ?? true}),let i=queue.indices.first(where:{canPlay?(queue[$0]) ?? true}){index=i;load(queue[i],offset:0,play:true);return}
        if !queue.indices.dropFirst(index+1).contains(where:{canPlay?(queue[$0]) ?? true}),let track,let more=fillQueue?(track),!more.isEmpty{queue += more}
        guard let i=queue.indices.dropFirst(index+1).first(where:{canPlay?(queue[$0]) ?? true})else{pause();return}
        index=i;load(queue[i],offset:0,play:true)
    }
    func previous(){
        if position>3{seek(0);return}
        guard let i=queue.indices.prefix(index).last(where:{canPlay?(queue[$0]) ?? true})else{seek(0);return}
        index=i;load(queue[i],offset:0,play:true)
    }
    func jump(_ i:Int){
        guard queue.indices.contains(i),canPlay?(queue[i]) ?? true else{return}
        index=i;load(queue[i],offset:0,play:true)
    }
    func stop(){
        boundary?(.reset);cancelOverlap();flight?.cancel();epoch=UUID();clearItem()
        wantsPlay=false;playing=false;loading=false;track=nil;queue=[];position=0;duration=0;error=nil
        didChange?(nil);systemNowPlaying.stop()
    }
    private func pcmPosition(_ value:PCMClockSpan.Position,playing:Bool,loading:Bool){
        guard usingPCM,queue.indices.contains(value.index)else{return}
        let changed=pcmSegment != value.segment
        if changed{
            if pcmSegment != nil{boundary?(.switchTrack);entry=UUID()}
            pcmSegment=value.segment;index=value.index;track=queue[index];didChange?(track);preparedNext=nil
        }
        self.position=value.seconds;self.duration=value.duration;self.playing=playing;self.loading=loading && wantsPlay;blendProgress=value.coverProgress
        if playing,let track{sample?(track,entry,position,duration,value.rate,true)}
        publish(force:changed);if changed || Date().timeIntervalSince(lastSave)>5{persist()}
        if changed{refreshMix()}
    }
    func refreshMix(){
        guard usingPCM,pcm.active,!pcm.hasCommittedNext,queue.indices.contains(index)else{return}
        let next:Int?
        if repeatMode == .one{next=index}else if shuffle{next=nil}else{next=queue.indices.dropFirst(index+1).first(where:{canPlay?(queue[$0]) ?? true}) ?? (repeatMode == .all ? queue.indices.first:nil)}
        guard let next,let url=localURL?(queue[next])else{pcm.setNext(url:nil,index:nil,plan:nil);preparedNext=nil;return}
        var plan=next==index ? nil:mixForPair?(queue[index],queue[next])
        if plan==nil,crossfade>0,next != index{var p=MixPlan();p.duration=crossfade;plan=p}
        guard audioPreferences.gapless || plan != nil else{pcm.setNext(url:nil,index:nil,plan:nil);preparedNext=nil;return}
        let key=queue[next].id+"|"+String(next)+"|"+String(describing:plan)
        guard preparedNext != key else{return};preparedNext=key
        pcm.setNext(url:url,index:next,plan:plan)
    }
    func cycleRepeat(){let all=RepeatMode.allCases;repeatMode=all[((all.firstIndex(of:repeatMode) ?? 0)+1)%all.count]}
    func removeUpcoming(_ index:Int){guard index>self.index,queue.indices.contains(index),!pcm.hasCommittedNext else{return};queue.remove(at:index);preparedNext=nil;refreshMix();persist()}
    @discardableResult private func recover(force:Bool=false)->Bool{
        guard wantsPlay,!usingPCM,let song=track,retries<2,force || Date().timeIntervalSince(lastAdvance)>10 else{return false}
        retries+=1;let token=epoch,at=position
        recovery?.cancel();recovery=Task{[weak self] in
            do{try await Task.sleep(for:.milliseconds(500))}catch{return}
            guard let self,self.epoch==token,self.wantsPlay else{return}
            self.load(song,offset:at,play:true,continuation:true,recovering:true)
        };return true
    }
    private func watch(){
        recovery?.cancel();let token=epoch
        recovery=Task{[weak self] in
            while !Task.isCancelled{
                do{try await Task.sleep(for:.seconds(2))}catch{return}
                guard let self,self.epoch==token,self.wantsPlay,!self.usingPCM else{return}
                if self.duration>0,self.position>=self.duration-0.5{return}
                if self.recover(){return}
                if self.retries>=2,Date().timeIntervalSince(self.lastAdvance)>15{self.pause();self.error="Pulsa reproducir para recuperar el audio.";return}
            }
        }
    }
    private func cancelOverlap(){
        overlapFlight?.cancel();overlapFlight=nil;overlap?.pause();overlap=nil;overlapTarget=nil;overlapPlan=nil;incomingEffects=nil;engine.volume=1
    }
    private func updateOverlap(){
        guard !shuffle,repeatMode != .one,wantsPlay,duration>0,queue.indices.contains(index+1)else{return}
        let next=queue[index+1]
        let custom=track.flatMap{mixForPair?($0,next)}
        let seconds=custom?.duration ?? crossfade
        guard seconds>0,seconds.isFinite else{return}
        let start=custom.map{$0.window(outDuration:duration,inDuration:next.duration).outStart} ?? max(0,duration-seconds)
        if overlap==nil,overlapFlight==nil,position>=max(0,start-5),position<start+0.5{
            let token=epoch,target=index+1
            overlapFlight=Task{[weak self] in
                guard let self else{return}
                defer{if self.epoch==token{self.overlapFlight=nil}}
                do{
                    let url:URL
                    if let file=self.localURL?(next){url=file}else if let resolve=self.remoteURL{url=try await resolve(next)}else{return}
                    guard self.epoch==token,!Task.isCancelled,self.wantsPlay,self.position<=start+0.5 else{return}
                    let incoming=AVPlayer(url:url);incoming.volume=0
                    let offset=custom.map{$0.window(outDuration:self.duration,inDuration:next.duration).inStart} ?? 0
                    if offset>0{await incoming.seek(to:CMTime(seconds:offset,preferredTimescale:600))}
                    guard self.epoch==token,!Task.isCancelled,self.wantsPlay else{return}
                    if let item=incoming.currentItem{self.installEffects(item,incoming:true)}
                    self.overlap=incoming;self.overlapStart=start;self.overlapTarget=target;self.overlapPlan=custom
                }catch{}
            }
        }
        guard let incoming=overlap,incoming.currentItem?.status == .readyToPlay,position>=overlapStart else{return}
        if incoming.rate==0{incoming.play()}
        let elapsed=position-overlapStart
        let f=min(1,max(0,elapsed/max(0.1,seconds)))
        if let plan=overlapPlan{
            engine.volume=Float(MixPlan.clamp(MixPlan.curveValue(plan.outVolume,at:f),0,1))
            incoming.volume=Float(MixPlan.clamp(MixPlan.curveValue(plan.inVolume,at:f),0,1))
        }else{engine.volume=Float(1-f);incoming.volume=Float(f)}
        if f>=0.98 || position>=duration-0.12,let target=overlapTarget,queue.indices.contains(target){
            let at=incoming.currentTime().seconds
            guard at.isFinite,at>0 else{return}
            let song=queue[target]
            // Keep the incoming AVPlayer alive rather than re-opening/retiming the same file.
            boundary?(.ended);entry=UUID();flight?.cancel();epoch=UUID()
            let token=epoch
            engine.pause();status=nil
            if let ended{NotificationCenter.default.removeObserver(ended);self.ended=nil}
            if let clock{engine.removeTimeObserver(clock);self.clock=nil}
            engine.replaceCurrentItem(with:nil);engine=incoming;effects=incomingEffects;incomingEffects=nil;engine.volume=1;overlap=nil;overlapTarget=nil;overlapPlan=nil
            track=song;index=target;duration=song.duration;position=at;localPlayback=localURL?(song) != nil;playing=true;loading=false
            if let item=engine.currentItem{
                if item.duration.seconds.isFinite,item.duration.seconds>0{duration=item.duration.seconds}
                ended=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){[weak self] _ in Task{@MainActor in guard let self,self.epoch==token else{return};self.advance(automatic:true)}}
            }
            attachClock();lastAdvance=Date();advancePosition=position;watch();didChange?(song);persist();publish(force:true)
        }
    }
    private func clearItem(){
        recovery?.cancel();recovery=nil;pcm.stop();usingPCM=false;pcmSegment=nil;preparedNext=nil;blendProgress=0;localPlayback=false;seekingShared=false
        engine.pause();status=nil;effects=nil
        if let ended{NotificationCenter.default.removeObserver(ended);self.ended=nil}
        engine.replaceCurrentItem(with:nil)
    }
    var playbackSnapshot:PlaybackSnapshot?{
        guard track != nil,queue.indices.contains(index)else{return nil}
        return PlaybackSnapshot(trackIDs:queue.map(\.id),index:index,position:position,shuffle:shuffle,repeatMode:repeatMode.rawValue,volume:1,originPlaylist:originPlaylist,originAlbum:originAlbum,queueUpdatedMS:queueUpdatedMS)
    }
    func persist(){
        guard canPersistQueue?() != false,var snapshot=playbackSnapshot else{return}
        if let state=QueueState(snapshot){
            if !state.sameOrder(savedQueueState){queueUpdatedMS=Date().timeIntervalSince1970*1000}
            savedQueueState=state;snapshot.queueUpdatedMS=queueUpdatedMS
        }
        lastSave=Date();save?(snapshot)
    }
    private func publish(force:Bool=false){
        systemNowPlaying.update(track:track,position:position,duration:duration,
                                playing:playing && !loading,requestArtwork:wantsPlay || playing,
                                interval:2,force:force)
    }
    private func installCommands(){
        let center=MPRemoteCommandCenter.shared()
        func add(_ command:MPRemoteCommand,_ action:@escaping @MainActor (MobilePlayer)->Void){
            command.isEnabled=true
            let target=command.addTarget{[weak self] _ in
                Task{@MainActor in if let self{action(self)}};return .success
            };commands.append((command,target))
        }
        add(center.playCommand){$0.resume()};add(center.pauseCommand){$0.pause()};add(center.togglePlayPauseCommand){$0.toggle()}
        add(center.nextTrackCommand){$0.next()};add(center.previousTrackCommand){$0.previous()}
        center.changePlaybackPositionCommand.isEnabled=true
        let target=center.changePlaybackPositionCommand.addTarget{[weak self] event in
            guard let event=event as? MPChangePlaybackPositionCommandEvent else{return .commandFailed}
            let time=event.positionTime;Task{@MainActor in self?.seek(time)};return .success
        };commands.append((center.changePlaybackPositionCommand,target))
    }
}
