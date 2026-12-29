import Foundation
import SwiftUI
import UIKit
import AVFoundation
import Network
import NoiseCore
import Combine
import ImageIO

@MainActor
final class MobileModel:ObservableObject{
    let player=MobilePlayer()
    @Published private(set) var member:Member?
    @Published private(set) var catalog:[Track]=[]
    @Published private(set) var journal=LibraryJournal()
    @Published private(set) var downloaded=Set<String>()
    @Published private(set) var downloadQueue=DownloadQueue()
    @Published var offlinePreferences=OfflinePreferences(){didSet{if !restoringTransfers{try? store.write(offlinePreferences,name:"offline-preferences")}}}
    @Published var storeIntegrated=true{didSet{if !restoringTransfers{try? store.write(storeIntegrated,name:"store-integrated")}}}
    @Published var storeProvider=MobileStoreProvider.automatic{didSet{if !restoringTransfers{try? store.write(storeProvider,name:"store-provider")}}}
    var pendingDownloads:[Track]{downloadQueue.jobs.map(\.track)}
    private var restoringTransfers=false
    let importer=MobileImporter()
    let telegramLink=MobileTelegramLink()
    @Published private(set) var automaticDownloads=AutomaticDownloads()
    @Published var annualPreview=false
    var annualPreviewOwner:Bool{member != nil && member?.id.lowercased()==config?.ownerId}
    @Published private(set) var progress:Double?
    @Published private(set) var downloadActive:String?
    @Published private(set) var lyrics:LyricsDocument?{didSet{lyricsDisplay=LyricPresentation.grouped(lyrics?.lines ?? []);voiceTimeline=LyricVoiceTimeline(lyricsDisplay)}}
    @Published private(set) var lyricsDisplay:[LyricLine]=[]
    private(set) var voiceTimeline=LyricVoiceTimeline([])
    @Published private(set) var lyricsLoading=false
    @Published private(set) var lyricsSaved=false
    @Published private(set) var online=true
    @Published var offline=false{didSet{UserDefaults.standard.set(offline,forKey:"ios.offline");if !offline{refresh();pump();startSessionLoops()}else{interruptTransfers();shareLoop?.cancel();shareLoop=nil;deviceLoop?.cancel();deviceLoop=nil;playbackQueueLoop?.cancel();playbackQueueLoop=nil;if shareSnapshot?.room?.mode == .both{player.pause()};shareSnapshot=nil;deviceSnapshot=nil}}}
    @Published var lyricPrefs=LyricPreferences(){didSet{try? store.write(lyricPrefs,name:"lyric-preferences");loadLyrics(player.track)}}
    @Published var notice:String?
    @Published private(set) var busy=false
    @Published private(set) var syncStatus="Modo local"
    @Published private(set) var config:Deployment?
    @Published private(set) var restoringAccount=true
    private let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NoiseCore",isDirectory:true)
    private var store:OfflineStore
    private var client:CloudClient?
    private var epoch=UUID()
    private var refreshTask:Task<Void,Never>?
    private var syncTask:Task<Void,Never>?
    private var libraryPoll:Task<Void,Never>?
    private var downloadTask:Task<Void,Never>?
    private var downloadWake:Task<Void,Never>?
    private var activeDownload:DownloadJob?
    private var downloadRun=UUID()
    private var sceneForeground=true
    private var lyricTask:Task<Void,Never>?
    private var lyricToken=UUID()
    @Published private(set) var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    private var powerObserver:AnyCancellable?
    private var lyricsVisible=false
    private var started=false
    private let monitor=NWPathMonitor()
    private let memory=NSCache<NSString,UIImage>()
    private var images:[String:Task<UIImage?,Never>]=[:]
    private var freshDownloads:[Track]=[]{didSet{manifestByID=Dictionary(freshDownloads.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})}}
    private var manifestByID:[String:Track]=[:]
    @Published var autoplayEnabled=UserDefaults.standard.object(forKey:"ios.autoplay") as? Bool ?? true {didSet{UserDefaults.standard.set(autoplayEnabled,forKey:"ios.autoplay")}}
    @Published var crossfade=UserDefaults.standard.double(forKey:"ios.crossfade"){didSet{UserDefaults.standard.set(crossfade,forKey:"ios.crossfade");player.crossfade=crossfade}}
    @Published var motionEnabled=UserDefaults.standard.object(forKey:"ios.motion") as? Bool ?? true{didSet{UserDefaults.standard.set(motionEnabled,forKey:"ios.motion")}}
    @Published var audioPrefs=NativeAudioPreferences(){didSet{player.audioPreferences=audioPrefs;try? store.write(audioPrefs,name:"audio-preferences")}}
    @Published var wavesEnabled=UserDefaults.standard.object(forKey:"ios.waves") as? Bool ?? true{didSet{UserDefaults.standard.set(wavesEnabled,forKey:"ios.waves")}}
    @Published private(set) var listening=ListeningJournal()
    @Published private(set) var moments=MomentJournal()
    @Published private(set) var sessions=ListeningSessions()
    @Published private(set) var recent:[String]=[]
    @Published var djPrefs=DJPreferences()
    private var tracker=ListeningTracker()
    private var statsTask:Task<Void,Never>?
    private var lastStatsSave=Date.distantPast
    private var graph:DiscoveryGraph?
    @Published private(set) var storeMatchIndex=StoreMatchIndex(catalog:[])
    private var importRefreshPending=false
    private var graphTask:Task<Void,Never>?
    private var motionCache:MotionArtworkCache?
    private var spotify:SpotifyCatalog?
    @Published var spotifyClient=""
    @Published private(set) var social:SocialDirectory?
    @Published private(set) var approvals:ApprovalDirectory?
    @Published private(set) var managedUsers:[ManagedUser]=[]
    @Published private(set) var managedNext:Int?
    @Published private(set) var shareSnapshot:ShareSnapshot?
    @Published private(set) var deviceSnapshot:DeviceSnapshot?
    private var shareLoop:Task<Void,Never>?
    private var shareBusy=false
    private var sharedPrepared:String?
    private var sharedStarted:String?
    private var sharedReadyKey:String?
    private var sharedStartAttempt:String?
    private var sharePublished:DeviceTransport?
    private var sharePublishedAt=Date.distantPast
    private var sharedCommands=Set<String>()
    private var partyRounds=Set<String>()
    private var deviceID=UUID().uuidString.lowercased()
    private var outgoingHandoff:(String,DeviceTransport)?
    var currentDeviceID:String{deviceID}
    var connectedDevices:[ConnectedDevice]{deviceSnapshot?.connected() ?? []}
    var activePlaybackDevice:String?{deviceSnapshot?.active()==true ? deviceSnapshot?.session?.device:nil}
    var canTransferDevices:Bool{online && !offline && shareSnapshot?.room==nil && activePlaybackDevice != nil && deviceSnapshot?.session?.transport.track != nil}
    private var receivingHandoff:Bool{deviceSnapshot?.session?.device==deviceID && deviceSnapshot?.session?.commands.contains(where:{$0.type=="handoff"})==true}
    func transferDevice(to target:String)async throws{
        guard canTransferDevices,let snapshot=deviceSnapshot,let owner=snapshot.session?.device,target != owner else{return}
        if target==deviceID && (!snapshot.supportsTransfer || !snapshot.connected().contains(where:{$0.id==owner})){try await takeDevice();return}
        guard target==deviceID || connectedDevices.contains(where:{$0.id==target})else{return}
        _ = try await deviceRequest("transfer",args:["p_command":.object(["device":.string(owner),"target":.string(target)])])
    }
    private let accountQueueReplica=QueueReplica(),roomQueueReplica=QueueReplica()
    @Published private(set) var displayedRemoteQueue:QueueState?
    private var queueScope:String?,queueRoom:String?
    var queueReadOnly:Bool{((shareSnapshot?.room).map{$0.host != member?.id} ?? false) || (deviceSnapshot?.active()==true && !ownsDevice) || receivingHandoff}
    func visibleQueue()->[VisibleQueueRow]{
        if queueReadOnly{
            guard let state=displayedRemoteQueue else{return []}
            let lookup=Dictionary(catalog.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
            return state.ids.enumerated().compactMap{offset,id in lookup[id].map{VisibleQueueRow(id:offset,track:$0)}}
        }
        return player.queue.enumerated().map{VisibleQueueRow(id:$0.offset,track:$0.element)}
    }
    var visibleQueueIndex:Int{queueReadOnly ? displayedRemoteQueue?.index ?? player.index:player.index}
    private func syncPlaybackQueue()async{
        guard let client,let uid=member?.id,online,!offline else{return}
        let generation=epoch
        if queueScope != uid{accountQueueReplica.reset();roomQueueReplica.reset();displayedRemoteQueue=nil;queueScope=uid;queueRoom=nil}
        let room=shareSnapshot?.room,guest=room.map{$0.host != uid} ?? false
        if room?.id != queueRoom{roomQueueReplica.reset();displayedRemoteQueue=nil;if queueRoom != nil{accountQueueReplica.reset(preferRemote:true)};queueRoom=room?.id}
        let local=player.playbackSnapshot.flatMap(QueueState.init)
        if let room{
            _ = await roomQueueReplica.poll(client:client,uid:uid,device:deviceID,room:room.id,local:guest ? nil:local,writable:!guest,playing:player.wantsPlayback)
            guard epoch==generation,shareSnapshot?.room?.id==room.id,!Task.isCancelled else{return}
            if guest{
                let shown=roomQueueReplica.remote.flatMap{q in room.trackID.flatMap{q.aligned(to:$0,position:shareSnapshot?.position() ?? 0)} ?? q}
                if (displayedRemoteQueue != nil || shown != nil),shown?.sameOrder(displayedRemoteQueue) != true{displayedRemoteQueue=shown};return
            }
        }
        let recovered=await accountQueueReplica.poll(client:client,uid:uid,device:deviceID,room:nil,local:queueReadOnly ? nil:local,writable:!queueReadOnly,playing:player.wantsPlayback,localUpdatedMS:player.playbackSnapshot?.queueUpdatedMS)
        guard epoch==generation,shareSnapshot?.room?.id==room?.id,!Task.isCancelled else{return}
        if queueReadOnly{
            let state=accountQueueReplica.remote
            let shown=state.flatMap{q in deviceSnapshot?.session?.transport.track.flatMap{q.aligned(to:$0,position:deviceSnapshot?.position() ?? 0)} ?? q}
            if (displayedRemoteQueue != nil || shown != nil),shown?.sameOrder(displayedRemoteQueue) != true{displayedRemoteQueue=shown}
        }
        else if room==nil,let recovered,!player.wantsPlayback,!player.loading,(player.playbackSnapshot.flatMap(QueueState.init)?.sameOrder(local)==true || player.track==nil){
            let ids=Set(catalog.map(\.id));guard recovered.ids.allSatisfy({ids.contains($0)}) else{return}
            if local.map({$0.sameOrder(recovered) && abs($0.position-recovered.position)<2}) != true {player.restore(recovered.snapshot(updatedMS:accountQueueReplica.remoteUpdatedMS),rows:catalog)}
            accountQueueReplica.didRestore(recovered)
        }
    }
    private var deviceLoop:Task<Void,Never>?
    private var playbackQueueLoop:Task<Void,Never>?
    private var deviceBusy=false
    private var deviceCommands=Set<String>()
    private var devicePublished:DeviceTransport?
    private var devicePublishedAt=Date.distantPast
    private var chatCache:[String:[ChatMessage]]=[:]



    init(){
        store=OfflineStore(root:root.appendingPathComponent("guest"))
        offline=UserDefaults.standard.bool(forKey:"ios.offline")
        memory.countLimit=100;memory.totalCostLimit=48*1024*1024
        player.systemNowPlaying.loadArtwork={[weak self] song in
            guard let image=await self?.artwork(song),!Task.isCancelled else{return nil}
            return image.cgImage
        }
        player.localURL={[weak self] track in self?.localURL(track)}
        player.remoteURL={[weak self] track in
            guard let self else{throw NoiseError.changedAccount}
            if let file=self.localURL(track){return file}
            guard !self.offline,self.online,let client=self.client,let source=track.source else{throw NoiseError.missingAudio}
            let url=try await client.sign(self.offlinePreferences.streamQuality.source(for:track) ?? source)
            if let file=self.localURL(track){return file}
            return url
        }
        player.canPlay={[weak self] track in self?.playable(track) ?? false}
        player.didChange={[weak self] track in self?.loadLyrics(track);if let self,let track{self.recent.removeAll{$0==track.id};self.recent.insert(track.id,at:0);self.recent=Array(self.recent.prefix(100));try? self.store.write(self.recent,name:"recent")}}
        player.canPersistQueue={[weak self] in self?.queueReadOnly == false}
        player.save={[weak self] snapshot in if let self,!self.queueReadOnly{try? self.store.write(snapshot,name:"playback")}}
        player.crossfade=crossfade
        player.sample={[weak self] track,entry,position,duration,rate,local in
            guard let self else{return}
            let delta=self.tracker.sample(track:track,entry:entry,position:position,duration:duration,rate:rate,local:local,clock:ProcessInfo.processInfo.systemUptime)
            self.record(delta)
        }
        player.boundary={[weak self] reason in guard let self else{return};let delta=self.tracker.boundary(reason);self.record(delta);self.saveListening()}
        player.fillQueue={[weak self] anchor in
            guard let self,self.autoplayEnabled,let graph=self.graph else{return []}
            return graph.autoplay(anchor:anchor,stats:self.listening.rows,favorites:self.library.favorites,recent:self.recent,playlists:self.playlists,queue:self.player.queue,limit:12).filter{self.playable($0)}
        }
        player.mixForPair={[weak self] a,b in
            guard let self,let id=self.player.originPlaylist,let p=self.playlists.first(where:{$0.id==id}),p.mix.enabled else{return nil}
            return p.mix.plan(a.id,b.id)
        }
        monitor.pathUpdateHandler={[weak self] path in
            let connected=path.status == .satisfied
            Task{@MainActor in
                guard let self else{return};self.online=connected
                if connected{self.refresh();self.pump();self.startSessionLoops()}else{self.interruptTransfers()}
            }
        }
        monitor.start(queue:DispatchQueue(label:"noise.ios.network"))
        applyPowerPolicy()
        powerObserver=NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)
            .receive(on:DispatchQueue.main).sink{[weak self] _ in self?.applyPowerPolicy()}
    }
    private func applyPowerPolicy(){
        let active=ProcessInfo.processInfo.isLowPowerModeEnabled
        let changed=lowPower != active
        if changed{lowPower=active}
        player.setLowPower(active)
        memory.countLimit=active ? 30:100
        memory.totalCostLimit=(active ? 12:48)*1024*1024
        if active{
            if changed{memory.removeAllObjects()}
            if !lyricsVisible{cancelLyricNetwork()}
        }else if changed,lyrics?.hasWords != true{loadLyrics(player.track)}
        if changed{pump()}
    }
    private func cancelLyricNetwork(){
        lyricTask?.cancel();lyricTask=nil;lyricToken=UUID();lyricsLoading=false
    }
    func setLyricsPresentation(_ visible:Bool){
        guard lyricsVisible != visible else{return}
        lyricsVisible=visible
        guard lowPower else{return}
        if visible{if lyrics?.hasWords != true{loadLyrics(player.track)}}
        else{cancelLyricNetwork()}
    }
    var library:LibrarySnapshot{journal.view}
    var playlists:[Playlist]{library.playlists.sorted{a,b in a.pinned != b.pinned ? a.pinned:a.lastPlayed>b.lastPlayed}}
    var favorites:[Track]{rows(library.favorites)}
    var visible:[Track]{offline || !online ? localTracks:catalog}
    var localTracks:[Track]{member==nil ? catalog.filter{$0.isLocal && localURL($0) != nil}:catalog.filter{downloaded.contains($0.id)}}
    func rows(_ ids:[String])->[Track]{
        let map=Dictionary(catalog.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        return ids.compactMap{map[$0]}
    }
    func localURL(_ track:Track)->URL?{
        if let path=track.localPath,FileManager.default.fileExists(atPath:path){return URL(fileURLWithPath:path)}
        return store.audio(track) ?? manifestByID[track.id].flatMap{store.audio($0)}
    }
    func playable(_ track:Track)->Bool{
        if track.isLocal || offline || !online{return localURL(track) != nil}
        return member != nil && (track.source != nil || downloaded.contains(track.id))
    }
    func startup()async{
        guard !started else{return};started=true
        defer{restoringAccount=false}
        if let saved=try? OfflineStore(root:root).read(Deployment.self,name:"deployment"),let c=try? CloudClient(config:saved,vault:KeychainVault(config:saved)){
            config=saved;client=c
            if let user=try? await c.restore(){activate(user,config:saved)}
            else{activateGuest()}
        }else{activateGuest()}
        refresh();pump()
    }
    private func invalidate(){
        epoch=UUID();libraryPoll?.cancel();libraryPoll=nil;refreshTask?.cancel();refreshTask=nil;syncTask?.cancel();syncTask=nil;downloadTask?.cancel();downloadTask=nil;downloadWake?.cancel();downloadWake=nil;activeDownload=nil;downloadRun=UUID();importer.reset();telegramLink.reset();lyricTask?.cancel()
        images.values.forEach{$0.cancel()};images=[:];memory.removeAllObjects();player.persist();player.stop()
        shareLoop?.cancel();shareLoop=nil;deviceLoop?.cancel();deviceLoop=nil;playbackQueueLoop?.cancel();playbackQueueLoop=nil;shareBusy=false;deviceBusy=false;shareSnapshot=nil;deviceSnapshot=nil;outgoingHandoff=nil;deviceCommands=[];devicePublished=nil;devicePublishedAt = .distantPast;sharedPrepared=nil;sharedStarted=nil;sharedReadyKey=nil;sharedStartAttempt=nil;sharedCommands=[];partyRounds=[];approvals=nil;managedUsers=[];chatCache=[:]
        statsTask?.cancel();statsTask=nil;graphTask?.cancel();graph=nil;storeMatchIndex=StoreMatchIndex(catalog:[]);importRefreshPending=false;social=nil;spotify=nil;player.originPlaylist=nil;player.originAlbum=nil;motionCache=nil;tracker=ListeningTracker()
        annualPreview=false;busy=false;downloadActive=nil;progress=nil;lyrics=nil;lyricsSaved=false
    }
    private func activateGuest(){
        invalidate();member=nil;store=OfflineStore(root:root.appendingPathComponent("guest"));readDisk()
        syncStatus="Modo local"
    }
    private func activate(_ user:Member,config:Deployment){
        invalidate();member=user;store=OfflineStore.scoped(root:root,deployment:config,userID:user.id);readDisk()
        syncStatus="Biblioteca local"
    }
    private func readDisk(){
        let stored=(try? store.read([Track].self,name:"catalog")) ?? []
        freshDownloads=(try? store.read([Track].self,name:"download-manifest")) ?? []
        let guest:[Track]=member==nil ? ((try? store.read([Track].self,name:"local-imports")) ?? []).map{row in
            var track=row
            if let path=row.localPath{
                track.localPath=store.root.appendingPathComponent("imports").appendingPathComponent(URL(fileURLWithPath:path).lastPathComponent).path
            }
            return track
        }:[]
        catalog=merge(guest+stored+freshDownloads)
        journal=(try? store.read(LibraryJournal.self,name:"library")) ?? LibraryJournal()
        restoringTransfers=true
        offlinePreferences=(try? store.read(OfflinePreferences.self,name:"offline-preferences")) ?? OfflinePreferences()
        storeProvider=(try? store.read(MobileStoreProvider.self,name:"store-provider")) ?? .automatic
        storeIntegrated=(try? store.read(Bool.self,name:"store-integrated")) ?? true
        restoringTransfers=false
        automaticDownloads=(try? store.read(AutomaticDownloads.self,name:"automatic-downloads")) ?? AutomaticDownloads()
        downloaded=store.downloadedIDs(catalog).union(store.downloadedIDs(freshDownloads))
        if var saved=try? store.read(DownloadQueue.self,name:"ios-download-queue"){
            saved.restored();saved.removeCompleted(downloaded);downloadQueue=saved
        }else{
            var migrated=DownloadQueue()
            let legacy=(try? store.read([Track].self,name:"pending-downloads")) ?? []
            let automatic=(try? store.read(Set<String>.self,name:"automatic-ids")) ?? []
            for track in legacy{_ = migrated.enqueue([track],quality:.high,have:downloaded,automatic:automatic.contains(track.id))}
            downloadQueue=migrated
        }
        try? store.write(downloadQueue,name:"ios-download-queue")
        if let client,let uid=member?.id{
            importer.configure(disk:store,client:client,uid:uid,published:{[weak self] in self?.refreshAfterImport()},knownTracks:{[weak self] in self?.catalog ?? []})
        }
        telegramLink.configure(disk:store,allowed:member != nil && member?.id.lowercased()==config?.ownerId.lowercased())
        telegramLink.setAvailable(sceneForeground && !offline && online)
        lyricPrefs=(try? store.read(LyricPreferences.self,name:"lyric-preferences")) ?? LyricPreferences()
        audioPrefs=(try? store.read(NativeAudioPreferences.self,name:"audio-preferences")) ?? NativeAudioPreferences()
        listening=(try? store.read(ListeningJournal.self,name:"listening")) ?? ListeningJournal()
        moments=(try? store.read(MomentJournal.self,name:"moments")) ?? MomentJournal()
        sessions=(try? store.read(ListeningSessions.self,name:"sessions")) ?? ListeningSessions()
        recent=(try? store.read([String].self,name:"recent")) ?? []
        deviceID=(try? store.read(String.self,name:"device-id")) ?? UUID().uuidString.lowercased();try? store.write(deviceID,name:"device-id")
        if member != nil{startSessionLoops()}
        djPrefs=(try? store.read(DJPreferences.self,name:"dj-preferences")) ?? DJPreferences()
        spotifyClient=(try? store.read(String.self,name:"spotify-client")) ?? ""
        if let uid=member?.id,let config,!spotifyClient.isEmpty{spotify=SpotifyCatalog(scope:config.supabaseUrl+"|"+uid,client:spotifyClient)}
        motionCache=MotionArtworkCache(root:store.root)
        rebuildGraph()
        if let snapshot=try? store.read(PlaybackSnapshot.self,name:"playback"){player.restore(snapshot,rows:catalog)}
    }
    private func merge(_ tracks:[Track])->[Track]{var seen=Set<String>();return tracks.filter{seen.insert($0.id).inserted}}
    @discardableResult
    func validateDeployment(_ deployment:Deployment)async throws->Deployment{
        guard !restoringAccount,member==nil else{throw NoiseError.changedAccount}
        let token=epoch
        let valid=try await DeploymentVerifier.verify(deployment)
        guard epoch==token,member==nil else{throw NoiseError.changedAccount}
        // Commit only after both public endpoints answered successfully.
        try OfflineStore(root:root).write(valid,name:"deployment")
        if config != valid{client=nil}
        config=valid
        return valid
    }
    func signIn(_ deployment:Deployment,email:String,password:String)async throws{
        guard !restoringAccount,member==nil else{throw NoiseError.changedAccount}
        let valid=try deployment.validated(),c=try CloudClient(config:valid,vault:KeychainVault(config:valid))
        let user=try await c.signIn(email:email.trimmingCharacters(in:.whitespacesAndNewlines),password:password)
        try OfflineStore(root:root).write(valid,name:"deployment")
        config=valid;client=c;activate(user,config:valid);refresh();pump()
    }
    func signOut()async{
        if let room=shareSnapshot?.room{_ = try? await shareRequest(room.host==member?.id ? .end:.leave,args:["p_room":.string(room.id)])}
        if ownsDevice{_ = try? await deviceRequest("release")}
        do{try await client?.signOut();client=nil;activateGuest()}
        catch{notice=error.localizedDescription}
    }
    private func refreshAfterImport(){if refreshTask != nil{importRefreshPending=true}else{refresh()}}
    func refresh(){
        guard !offline,online,member != nil,let client,refreshTask==nil else{return}
        let token=epoch;busy=true;syncStatus="Sincronizando…"
        refreshTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token{self.refreshTask=nil;self.busy=false;if self.importRefreshPending{self.importRefreshPending=false;self.refresh()}}}
            do{
                let rows=try await client.catalog()
                guard self.epoch==token,!Task.isCancelled else{return}
                try self.store.write(rows.map{$0.withoutEphemeralCover()},name:"catalog")
                self.catalog=self.merge(rows+self.freshDownloads);self.downloaded=self.store.downloadedIDs(self.catalog).union(self.store.downloadedIDs(self.freshDownloads));self.importer.markPublished(Set(rows.map(\.id)));self.rebuildGraph();self.syncStats();self.pump()
                self.flush()
            }catch{if self.epoch==token{self.syncStatus="Biblioteca local";self.notice=error.localizedDescription}}
        }
        flush()
    }
    func edit(_ operation:LibraryOperation){
        var next=journal
        if member==nil{next.base.apply(operation)}else{next.pending.append(operation)}
        do{try store.write(next,name:"library");journal=next;if operation.action == .mixPair || operation.action == .mixEnabled{player.refreshMix()};flush();pump()}
        catch{notice=error.localizedDescription}
    }
    private func flush(){
        guard !offline,online,let client,member != nil,syncTask==nil else{return}
        let token=epoch
        syncTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token{self.syncTask=nil}}
            do{
                repeat{
                    let pending=self.journal.pending
                    let remote=try await client.flush(pending)
                    guard self.epoch==token,!Task.isCancelled,!self.offline else{return}
                    let oldMix=self.player.originPlaylist.flatMap{id in self.playlists.first(where:{$0.id==id})?.raw["mix"]}
                    var next=self.journal;next.acknowledge(Set(pending.map(\.id)),remote:remote)
                    if next.base != self.journal.base || next.pending != self.journal.pending{
                        try self.store.write(next,name:"library");self.journal=next
                        let newMix=self.player.originPlaylist.flatMap{id in self.playlists.first(where:{$0.id==id})?.raw["mix"]}
                        if oldMix != newMix{self.player.refreshMix()};self.pump()
                    }
                }while !self.journal.pending.isEmpty
                self.syncStatus="En línea"
            }catch{if self.epoch==token{self.syncStatus="Cambios pendientes";self.notice=error.localizedDescription}}
        }
    }
    func play(_ track:Track,in tracks:[Track],playlist:Playlist?=nil,offset:Double=0){
        if let room=shareSnapshot?.room,room.host != member?.id{notice="El anfitrión administra la reproducción. Usa los controles de Nøise Share.";return}
        if deviceSnapshot?.active()==true,!ownsDevice,shareSnapshot?.room==nil{
            guard !track.isLocal else{notice="Esta canción local no está disponible en el otro dispositivo.";return}
            Task{do{_ = try await deviceRequest("command",args:["p_command":.object(["type":.string("select"),"track":.string(track.id),"position":.number(offset)])])}catch{notice=error.localizedDescription}};return
        }
        let rows=tracks.filter{playable($0)}
        guard rows.contains(where:{$0.id==track.id})else{notice="Esta canción aún no está disponible sin conexión.";return}
        player.originPlaylist=playlist?.id;player.originAlbum=nil
        player.start(rows,at:track.id,offset:offset)
        if let playlist{edit(.init(.played,target:playlist.id))}
    }
    func addBookmark(label:String){
        guard let track=player.track else{return}
        let row=MusicBookmark(track:track.id,time:player.position,label:label)
        guard row.valid,library.bookmarks.count<500,!library.bookmarks.contains(where:{$0.track==row.track && abs($0.time-row.time)<0.5}) else{return}
        edit(.init(.addBookmark,target:row.id,bookmark:row))
    }
    func playBookmark(_ bookmark:MusicBookmark){
        guard let song=rows([bookmark.track]).first else{return}
        play(song,in:[song],offset:bookmark.time)
    }
    func favorite(_ track:Track){edit(.init(.favorite,target:track.id,flag:!library.favorites.contains(track.id)))}
    func createPlaylist(_ name:String){
        let title=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !title.isEmpty else{return}
        edit(.init(.createPlaylist,target:UUID().uuidString.lowercased(),text:String(title.prefix(120))))
    }
    @discardableResult private func saveDownloads(_ queue:DownloadQueue)->Bool{
        guard queue != downloadQueue else{return true}
        do{try store.write(queue,name:"ios-download-queue");downloadQueue=queue;return true}
        catch{notice="No se pudo guardar la cola.";return false}
    }
    func enqueue(_ tracks:[Track],playlist:Playlist?=nil){
        guard member != nil else{return}
        var rules=automaticDownloads
        for track in tracks{rules.allow(track.id)}
        if rules != automaticDownloads{automaticDownloads=rules;try? store.write(rules,name:"automatic-downloads")}
        var queue=downloadQueue
        _=queue.enqueue(tracks,quality:offlinePreferences.downloadQuality,have:downloaded)
        if saveDownloads(queue){pump()}
        let token=epoch
        if let playlist{Task{[weak self] in if let self,self.epoch==token{_ = await self.playlistArt(playlist)}}}
    }
    func setAutomatic(_ id:String,enabled:Bool){setAutomaticRule("playlist:"+id,enabled:enabled)}
    func setAutomaticRule(_ rule:String,enabled:Bool){
        var state=automaticDownloads;state.setRule(rule,enabled:enabled)
        do{try store.write(state,name:"automatic-downloads");automaticDownloads=state;pump()}
        catch{notice="No se pudo guardar la regla."}
    }
    func pauseDownloads(_ paused:Bool){
        var queue=downloadQueue;queue.setPaused(paused)
        guard saveDownloads(queue)else{return}
        if paused{downloadWake?.cancel();downloadWake=nil;downloadTask?.cancel()}
        else{pump()}
    }
    func retryDownload(_ id:String){
        var queue=downloadQueue;queue.retry(id)
        if saveDownloads(queue){pump()}
    }
    func removeDownloadJob(_ id:String){
        guard let job=downloadQueue.jobs.first(where:{$0.id==id})else{return}
        var queue=downloadQueue;queue.cancel(id)
        guard saveDownloads(queue)else{return}
        automaticDownloads.skip(id);try? store.write(automaticDownloads,name:"automatic-downloads")
        if activeDownload?.id==id{downloadTask?.cancel()}
        else{store.discardPartial(job.track,source:job.source)}
        pump()
    }
    func removeDownloaded(_ track:Track){
        guard !track.isLocal,player.track?.id != track.id else{notice="Cambia de canción antes de eliminar su archivo.";return}
        do{
            try store.removeAudio(track)
            if let prior=freshDownloads.first(where:{$0.id==track.id}){try store.removeAudio(prior)}
            freshDownloads.removeAll{$0.id==track.id};try store.write(freshDownloads,name:"download-manifest")
            downloaded.remove(track.id);automaticDownloads.skip(track.id);try? store.write(automaticDownloads,name:"automatic-downloads");player.refreshMix();pump()
        }catch{notice="No se pudo eliminar la descarga."}
    }
    private func reconcileAutomatic(){
        guard member != nil,automaticDownloads.enabled || downloadQueue.jobs.contains(where:{$0.automatic==true})else{return}
        let chosen=Set(playlists.filter{automaticDownloads.rules.contains("playlist:"+$0.id)}.flatMap(\.trackIDs))
        let wanted=automaticDownloads.wanted(catalog:catalog,favorites:Set(library.favorites),playlistTracks:chosen)
        var queue=downloadQueue
        let removed=automaticDownloads.reconcile(queue:&queue,wanted:wanted,have:downloaded,quality:offlinePreferences.downloadQuality,canFeed:online && !offline && sceneForeground)
        if saveDownloads(queue),let active=activeDownload,removed.contains(active.id){downloadTask?.cancel()}
    }
    func transferScene(_ foreground:Bool){
        sceneForeground=foreground
        if foreground{flush();startSessionLoops();pump()}else{interruptTransfers()}
    }
    private func interruptTransfers(){
        downloadWake?.cancel();downloadWake=nil
        if let job=activeDownload{
            var queue=downloadQueue;queue.markPending(job.id);_ = saveDownloads(queue)
            downloadTask?.cancel()
        }
        importer.setAvailable(false)
        telegramLink.setAvailable(false)
    }
    func pump(){
        importer.setAvailable(sceneForeground && !offline && online && member != nil)
        telegramLink.setAvailable(sceneForeground && !offline && online)
        downloadWake?.cancel();downloadWake=nil
        reconcileAutomatic()
        guard sceneForeground,!offline,online,member != nil,let client,downloadTask==nil,!downloadQueue.paused else{return}
        var next=downloadQueue
        // One active transfer at a time keeps memory, CPU and mobile data bounded.
        guard let job=next.begin(capacity:1).first else{
            if let retry=downloadQueue.jobs.filter({$0.phase == .pending}).compactMap(\.retryAt).min(){
                let token=epoch
                downloadWake=Task{[weak self] in
                    do{try await Task.sleep(for:.seconds(max(0.5,retry.timeIntervalSinceNow)))}catch{return}
                    guard let self,self.epoch==token else{return};self.pump()
                }
            };return
        }
        guard saveDownloads(next)else{return}
        let token=epoch,disk=store,run=UUID()
        downloadRun=run;activeDownload=job;downloadActive=job.id;progress=nil
        downloadTask=Task{[weak self] in
            guard let self else{return}
            defer{
                if self.epoch==token,self.downloadRun==run{
                    self.downloadTask=nil;self.activeDownload=nil;self.downloadActive=nil;self.progress=nil;self.pump()
                }
            }
            do{
                if disk.audio(job.track,source:job.source)==nil{
                    let url=try await client.sign(job.source,forceRefresh:job.attempts>0)
                    _=try await disk.resumeDownload(job.track,url:url,source:job.source){[weak self] value in
                        Task{@MainActor in
                            guard let self,self.epoch==token,self.downloadRun==run,self.activeDownload?.id==job.id else{return}
                            if value==nil || abs((self.progress ?? -1)-(value ?? -1))>=0.01{self.progress=value}
                        }
                    }
                }
                guard self.epoch==token else{return}
                if Task.isCancelled || self.downloadQueue.jobs.first(where:{$0.id==job.id})?.phase != .active{
                    if !self.downloadQueue.jobs.contains(where:{$0.id==job.id}){disk.discardPartial(job.track,source:job.source);try? disk.removeAudio(job.track,source:job.source)}
                    return
                }
                let manifest=self.merge([job.track]+self.freshDownloads)
                try disk.write(manifest,name:"download-manifest")
                self.freshDownloads=manifest;self.downloaded.insert(job.id)
                var queue=self.downloadQueue;queue.cancel(job.id)
                if !self.saveDownloads(queue){self.downloadQueue=queue}
                self.player.refreshMix()
                Task{[weak self] in if let self,self.epoch==token{_ = await self.artwork(job.track)}}
            }catch{
                guard self.epoch==token else{return}
                var queue=self.downloadQueue
                if Task.isCancelled{
                    if !queue.jobs.contains(where:{$0.id==job.id}){disk.discardPartial(job.track,source:job.source)}
                    else{queue.markPending(job.id)}
                }else{
                    let expired:Bool
                    if case NoiseError.remote(let status)=error{expired=job.attempts==0 && [401,403].contains(status)}else{expired=false}
                    queue.failure(job.id,message:MobileTransferError.description(error),retryable:expired || MobileTransferError.retryable(error))
                }
                if !self.saveDownloads(queue){self.downloadQueue=queue}
            }
        }
    }
    func importFiles(_ files:[URL])async{
        if member != nil{notice="Usa Añadir música para importar a la biblioteca compartida.";return}
        let token=epoch,disk=store
        for url in files.prefix(100){
            guard epoch==token,!Task.isCancelled else{return}
            let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
            let id="local-"+UUID().uuidString,ext=url.pathExtension.lowercased()
            guard ["mp3","m4a","wav","flac","aiff","aac","caf","ogg","opus"].contains(ext)else{continue}
            let folder=disk.root.appendingPathComponent("imports",isDirectory:true)
            let destination=folder.appendingPathComponent(id).appendingPathExtension(ext)
            do{
                try await Task.detached(priority:.utility){
                    let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                    guard props.isRegularFile==true,props.isSymbolicLink != true,(props.fileSize ?? 0)>0 else{throw NoiseError.invalidFile}
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                    try FileManager.default.copyItem(at:url,to:destination)
                }.value
                let asset=AVURLAsset(url:destination),duration=try await asset.load(.duration).seconds
                guard duration.isFinite,duration>0,!(try await asset.loadTracks(withMediaType:.audio)).isEmpty else{throw NoiseError.invalidFile}
                guard epoch==token,!Task.isCancelled else{try? FileManager.default.removeItem(at:destination);return}
                let rows=catalog+[Track(id:id,title:url.deletingPathExtension().lastPathComponent,artist:"Archivo local",duration:duration,localPath:destination.path)]
                try disk.write(rows,name:"local-imports");catalog=rows;rebuildGraph()
            }catch{try? FileManager.default.removeItem(at:destination);if epoch==token{notice=MobileTransferError.description(error)}}
        }
    }
    func artwork(_ track:Track)async->UIImage?{
        if let cover=track.cover,cover.hasPrefix("data:"),let comma=cover.firstIndex(of:","),let bytes=Data(base64Encoded:String(cover[cover.index(after:comma)...])){return UIImage(data:bytes)}
        guard let key=track.coverKey else{return nil}
        return await image(key:key){[client] in guard let client else{return nil};return try? await client.artwork(key)}
    }
    func playlistArt(_ playlist:Playlist)async->UIImage?{
        if let cover=playlist.cover{
            if let bytes=PersonalCover.bytes(cover){return UIImage(data:bytes)}
            if let image=await image(key:"personal:"+cover,fetch:{[client,member] in guard let client,let member else{return nil};return try? await client.personalCover(cover,expectedUID:member.id)}){return image}
        }
        if let first=rows(playlist.trackIDs).first{return await artwork(first)}
        return nil
    }
    private func image(key:String,fetch:@escaping ()async->Data?)async->UIImage?{
        if let cached=memory.object(forKey:key as NSString){return cached}
        if let active=images[key]{return await active.value}
        let token=epoch,disk=store
        let work=Task<UIImage?,Never>{[weak self] in
            guard let self else{return nil}
            var bytes=await Task.detached(priority:.utility){disk.artwork(key).flatMap{try? Data(contentsOf:$0)}}.value
            if bytes==nil,!self.offline,self.online{bytes=await fetch()}
            guard self.epoch==token,!Task.isCancelled,let bytes else{return nil}
            let cg=await Task.detached(priority:.utility){() -> CGImage? in
                guard let source=CGImageSourceCreateWithData(bytes as CFData,nil) else{return nil}
                let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024,kCGImageSourceShouldCacheImmediately:true] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(source,0,options)
            }.value
            guard self.epoch==token,!Task.isCancelled,let cg else{return nil}
            let result=UIImage(cgImage:cg)
            if disk.artwork(key)==nil{_ = try? disk.cacheArtwork(bytes,key:key)}
            self.memory.setObject(result,forKey:key as NSString,cost:Int(min(8_000_000,max(1,result.size.width*result.size.height*4))))
            return result
        }
        images[key]=work;let result=await work.value
        if epoch==token{images[key]=nil}
        return epoch==token ? result:nil
    }
    private func loadLyrics(_ track:Track?){
        lyricTask?.cancel();lyricToken=UUID();lyrics=nil;lyricsLoading=false;lyricsSaved=false
        guard let track else{return}
        let token=lyricToken,disk=store,prefs=lyricPrefs,key="lyric-download-"+OfflineStore.digest(track.id),variant=prefs.effectiveProvider.rawValue+"|"+String(prefs.wordSync)+"|"+String(prefs.preferKanji)
        let saved=try? disk.read(LyricsDocument.self,name:key)
        lyricsSaved=saved?.hasText==true
        lyrics=saved ?? LyricDiskCache.read(disk,trackID:track.id,variant:variant)
        if let file=localURL(track),let local=LocalLyrics.read(beside:file){lyrics=local}
        guard !offline,online,(!lowPower || lyricsVisible),lyrics?.hasWords != true,lyrics?.instrumental != true else{return}
        lyricsLoading=lyrics==nil
        let cloud=client
        lyricTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.lyricToken==token{self.lyricsLoading=false}}
            await withTaskGroup(of:LyricsDocument?.self){group in
                if prefs.standard{group.addTask{await LyricsRemote.standard(track:track,preferences:prefs,client:cloud)}}
                if prefs.karaoke{group.addTask{await LyricsRemote.karaoke(track:track,preferences:prefs)}}
                var enriched=Set<String>()
                while let next=await group.next(){
                    guard self.lyricToken==token,!Task.isCancelled else{group.cancelAll();return}
                    guard let next else{continue}
                    if next.rank(preferences:prefs)>(self.lyrics?.rank(preferences:prefs) ?? 0){
                        self.lyrics=next;self.lyricsLoading=false
                        try? await LyricDiskCache.shared.write(next,disk:disk,trackID:track.id,variant:variant)
                        if self.lyricToken==token,self.lyricsSaved{try? disk.write(next,name:key)}
                    }
                    if prefs.wordSync,!next.hasWords,let id=next.sourceID,next.source == .lrclib,enriched.insert(id).inserted{group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}}
                }
            }
        }
    }
    func saveLyrics(){
        guard let track=player.track else{return}
        let key="lyric-download-"+OfflineStore.digest(track.id)
        do{if lyricsSaved{try store.removeState(name:key);lyricsSaved=false}else if let lyrics,lyrics.hasText{try store.write(lyrics,name:key);lyricsSaved=true}}
        catch{notice=error.localizedDescription}
    }
}

extension MobileModel {
    private func rebuildGraph(){
        graphTask?.cancel();let rows=catalog,token=epoch
        graphTask=Task{let result=await Task.detached(priority:.utility){(DiscoveryGraph(catalog:rows),StoreMatchIndex(catalog:rows))}.value
            guard !Task.isCancelled,epoch==token else{return};graph=result.0;storeMatchIndex=result.1
        }
    }
    private func record(_ deltas:[ListeningDelta]){
        guard !deltas.isEmpty else{return}
        for d in deltas{listening.record(d,allowLocal:member==nil);moments.record(d,allowLocal:member==nil);sessions.record(d,allowLocal:member==nil)}
        if Date().timeIntervalSince(lastStatsSave)>15{saveListening();syncStats()}
    }
    func saveListening(){lastStatsSave=Date();listening.retainCurrentCycles();try? store.write(listening,name:"listening");try? store.write(moments,name:"moments");try? store.write(sessions,name:"sessions")}
    func syncStats(){
        guard !offline,online,let client,let uid=member?.id,statsTask==nil else{return}
        let token=epoch
        statsTask=Task{
            defer{if epoch==token{statsTask=nil}}
            do{
                let patch=listening.patch,version=listening.version
                let answer=try await client.syncListeningStats(version:version,rows:patch,expectedUID:uid)
                guard epoch==token,!Task.isCancelled else{return}
                if let snapshot=answer.snapshot{listening.integrate(snapshot:snapshot,version:answer.version)}else{listening.acknowledge(sent:patch,version:answer.version)}
                let hourly=moments.patch
                let other=try await client.syncMoments(device:moments.device,rows:hourly,expectedUID:uid)
                guard epoch==token,!Task.isCancelled else{return};moments.acknowledge(sent:hourly,others:other);saveListening()
            }catch{if epoch==token{saveListening()}}
        }
    }
    func flow() async->[Track]{
        let rows=visible,stats=listening.rows,likes=library.favorites,rec=recent,lists=playlists,token=epoch
        let result=await Task.detached(priority:.userInitiated){DiscoveryGraph(catalog:rows).flow(stats:stats,favorites:likes,recent:rec,playlists:lists)}.value
        return epoch==token ? result.filter{playable($0)}:[]
    }
    func dj(_ prompt:String,previous:DJIntent?,seen:Set<String>)async throws->(DJIntent,[Track]){
        let token=epoch,rows=visible,stats=listening.rows,likes=library.favorites,rec=recent,lists=playlists,current=player.track
        var intent=DJIntent.local(prompt,catalog:rows,previous:previous)
        if djPrefs.useDJ,!offline,online,let client,let config,let uid=member?.id,let credential=try AIServiceVault(config:config,member:uid,provider:djPrefs.provider).read(){
            if let result=try? await client.djIntent(provider:djPrefs.provider,credential:credential,prompt:prompt,previous:previous,previousPrompt:""){intent=result}
        }
        let chosen=intent
        let batch=await Task.detached(priority:.userInitiated){DJPlanner.batch(catalog:rows,intent:chosen,current:current,stats:stats,favorites:likes,recent:rec,playlists:lists,seen:seen)}.value
        guard epoch==token else{throw NoiseError.changedAccount};return (intent,intent.comand=="ask" ? []:batch.filter{playable($0)})
    }
    func saveAI(_ key:String)async throws{
        guard let config,let uid=member?.id,let client,!offline,online else{throw NoiseError.changedAccount}
        let provider=djPrefs.provider,token=epoch
        let sealed=try await client.sealAI(provider:provider,key:key)
        guard epoch==token else{throw NoiseError.changedAccount}
        try AIServiceVault(config:config,member:uid,provider:provider).save(sealed)
    }
    func saveDJPrefs(){try? store.write(djPrefs,name:"dj-preferences")}
    func noiseData(_ song:Track)async throws->NoiseDataResult{
        let subject=NoiseDataSubject(kind:.song,id:song.id,tracks:[song])
        if let cached=try? store.read(NoiseDataResult.self,name:subject.key){return cached}
        guard let config,let uid=member?.id,let client,!offline,online,let credential=try AIServiceVault(config:config,member:uid,provider:djPrefs.provider).read() else{throw NoiseError.invalidResponse}
        let token=epoch,provider=djPrefs.provider
        let text=try await client.generateNoiseData(provider:provider,credential:credential,kind:subject.kind.relay,context:subject.context,onText:{_ in})
        guard epoch==token else{throw NoiseError.changedAccount};let result=try NoiseDataResult(text:text,kind:subject.kind,provider:provider);try store.write(result,name:subject.key);return result
    }
    func connections(_ song:Track,universe:Bool)async->ConnectionTree{
        let rows=visible;return await Task.detached(priority:.userInitiated){ConnectionTree(graph:DiscoveryGraph(catalog:rows),root:song,universe:universe)}.value
    }
    func motionURL(_ track:Track)async->URL?{
        guard motionEnabled,!lowPower,let album=MotionAlbum(track:track),let cache=motionCache else{return nil}
        if let file=await cache.cached(album){return file}
        return try? await cache.refresh(album,allowNetwork:!offline && online)
    }
    func refreshSocial()async throws{guard let client,member != nil,!offline,online else{throw NoiseError.changedAccount};let token=epoch;let result=try await client.socialDirectory();guard token==epoch else{throw NoiseError.changedAccount};social=result}
    func addFriend(_ code:String)async throws{guard let client,member != nil,!offline,online else{throw NoiseError.changedAccount};let token=epoch;let result=try await client.addFriend(code:code);guard token==epoch else{throw NoiseError.changedAccount};social=result}
    func messages(_ peer:String)async throws->[ChatMessage]{
        guard let uid=member?.id else{throw NoiseError.noSession}
        let key="chat-"+OfflineStore.digest(peer),cached=chatCache[peer] ?? ((try? store.read([ChatMessage].self,name:key)) ?? [])
        guard let client,!offline,online else{return cached}
        let token=epoch
        let page=try await client.chat(peer:peer,expectedUID:uid)
        guard epoch==token else{throw NoiseError.changedAccount};let merged=ChatMessage.merge(cached,page.messages);chatCache[peer]=merged;try? store.write(merged,name:key);return merged
    }
    func send(_ peer:String,text:String,ref:String="")async throws->ChatMessage{guard let client,let uid=member?.id,!offline,online else{throw NoiseError.changedAccount};let token=epoch;let message=try await client.sendChat(peer:peer,pending:PendingChat(text:text,ref:ref),expectedUID:uid);guard epoch==token else{throw NoiseError.changedAccount};return message}
    func blend(_ peer:String,action:BlendAction,invitation:String?=nil)async throws->BlendState{
        guard let client,let uid=member?.id,!offline,online else{throw NoiseError.changedAccount}
        let token=epoch,model=PersonalDNA(catalog:catalog,stats:listening.rows.map(\.raw),favorites:library.favorites)
        let result=try await client.blend(peer:peer,action:action,candidates:action == .accept || action == .invite ? model.blendCandidates(catalog):[],invitationID:invitation,expectedUID:uid)
        guard epoch==token else{throw NoiseError.changedAccount};return result
    }
    var effectiveSpotify:Bool{storeProvider == .spotify || (storeProvider == .automatic && !spotifyClient.isEmpty)}
    func searchIntegratedStore(_ query:String,kind:StoreKind,index:Int=0)async throws->StorePageResult{
        if effectiveSpotify{
            do{return try await searchStore(query,kind:kind,useSpotify:true,index:index)}
            catch{if storeProvider != .automatic || Task.isCancelled || index>0{throw error}}
        }
        return try await searchStore(query,kind:kind,useSpotify:false,index:index)
    }
    func artistReleases(_ artist:String)async throws->[StoreItem]{
        let token=epoch
        let first=try await searchIntegratedStore(artist,kind:.artist)
        guard let exact=first.items.first(where:{ArtistReleaseCard.identity($0.title)==ArtistReleaseCard.identity(artist)})else{return []}
        var result:[StoreItem]=[],seen=Set<String>(),index=0
        // Bound requests per visit; no audio is requested, only release metadata.
        for _ in 0..<30{
            let page=try await storeCollection(exact,index:index)
            guard epoch==token,!Task.isCancelled else{throw CancellationError()}
            result += page.items.filter{seen.insert($0.id).inserted}
            guard page.hasNext,page.advance>0 else{break};index+=page.advance
        }
        return result
    }
    func searchStore(_ query:String,kind:StoreKind,useSpotify:Bool,index:Int=0)async throws->StorePageResult{
        let token=epoch
        guard let client,member != nil,!offline,online else{throw NoiseError.changedAccount}
        let page:StorePageResult
        if useSpotify,let spotify{page=try await spotify.page(kind:kind,query:query,index:index)}
        else if useSpotify{throw NoiseError.invalidResponse}
        else{let path=kind == .track ? "search":"search/"+kind.rawValue;page=try StorePageResult(raw:await client.deezerCatalog(path:path,query:query,index:index),kind:kind)}
        guard epoch==token else{throw NoiseError.changedAccount};return page
    }
    func storeCollection(_ item:StoreItem,index:Int=0)async throws->StorePageResult{
        guard let client,member != nil,!offline,online,item.kind != .track else{throw NoiseError.invalidResponse}
        let token=epoch,kind:StoreKind=item.kind == .artist ? .album:.track
        let result:StorePageResult
        if item.id.hasPrefix("s"){
            guard let spotify else{throw SpotifyFailure.login}
            result=try await spotify.page(kind:kind,index:index,context:item)
        }else{
            let path=item.kind.rawValue+"/"+item.remoteID+(item.kind == .artist ? "/albums":"/tracks")
            result=try StorePageResult(raw:await client.deezerCatalog(path:path,index:index),kind:kind,context:item)
        }
        guard epoch==token,!offline,!Task.isCancelled else{throw NoiseError.changedAccount};return result
    }
    func spotifyPersonal(kind:StoreKind,index:Int)async throws->StorePageResult{
        guard let spotify,member != nil,!offline,online else{throw SpotifyFailure.login}
        let token=epoch
        let page=try await spotify.page(kind:kind,index:index,personal:true)
        guard epoch==token,!offline,!Task.isCancelled else{throw NoiseError.changedAccount};return page
    }
    func importMatches(_ items:[StoreItem],name:String)->Int{
        let index=storeMatchIndex
        let ids=items.compactMap{index.match($0)?.id}
        let batches=ImportBatch.split(ids)
        for (i,batch) in batches.enumerated(){
            let title=batches.count>1 ? name+" "+String(i+1):name
            edit(.init(.createImport,target:UUID().uuidString.lowercased(),text:String(title.prefix(120)),trackIDs:batch))
        }
        return Set(ids).count
    }
    func spotifyLogin()throws->SpotifyLogin{try SpotifyLogin(client:spotifyClient)}
    func connectSpotify(_ login:SpotifyLogin,callback:URL)async throws{
        guard let uid=member?.id,let config else{throw NoiseError.changedAccount}
        let token=epoch,service=SpotifyCatalog(scope:config.supabaseUrl+"|"+uid,client:login.client)
        try await service.connect(login,callback:callback);guard epoch==token else{throw NoiseError.changedAccount}
        spotify=service;try store.write(spotifyClient,name:"spotify-client")
    }
}

extension MobileModel{
    func loadApprovals()async throws{
        guard let client,member != nil,!offline,online else{throw NoiseError.noSession};let token=epoch
        let directory=try await client.approvalDirectory();guard token==epoch else{throw NoiseError.changedAccount};approvals=directory
    }
    func review(_ item:ApprovalItem,decision:ReviewDecision)async throws{
        guard let client,member != nil,!offline,online else{throw NoiseError.noSession};let token=epoch
        let directory=try await client.approvalDirectory();guard token==epoch,directory.permits(decision),directory.items.contains(where:{$0.id==item.id && $0.allows(decision)}) else{throw NoiseError.unauthorized}
        try await client.reviewSubmission(item,decision:decision);guard token==epoch else{throw NoiseError.changedAccount};try await loadApprovals();refresh()
    }
    func loadUsers(next:Bool=false)async throws{
        guard let client,member != nil,!offline,online else{throw NoiseError.noSession};let token=epoch
        let page=next ? managedNext ?? 1:1
        let result=try await client.managedUsers(page:page);guard token==epoch else{throw NoiseError.changedAccount};managedUsers=next ? managedUsers+result.users:result.users;managedNext=result.nextPage
    }
    func changeUser(_ action:ManagedUserAction)async throws{
        guard let client,let uid=member?.id,!offline,online else{throw NoiseError.noSession};let token=epoch
        let permissions=try await client.approvalDirectory();guard token==epoch,action.permitted(by:permissions,me:uid)else{throw NoiseError.unauthorized}
        try await client.changeManagedUser(action);guard token==epoch else{throw NoiseError.changedAccount};try await loadUsers()
    }
    private func startSessionLoops(){
        guard member != nil,online,!offline else{return}
        let token=epoch
        if libraryPoll==nil{libraryPoll=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==token else{return}
                if self.sceneForeground,self.online,!self.offline,self.syncTask==nil,let client=self.client{
                    if !self.journal.pending.isEmpty{self.flush()}
                    else if (try? await client.libraryHasChanges())==true,self.epoch==token,!self.offline{self.flush()}
                }
                do{try await Task.sleep(for:.seconds(8),tolerance:.seconds(1))}catch{return}
            }
        }}
        if shareLoop==nil{shareLoop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==token,!self.offline else{return}
                if self.online{await self.tickShare()}
                do{try await Task.sleep(for:.seconds(self.shareSnapshot?.room == nil ? (self.lowPower ? 30:20):1))}catch{return}
            }
        }}
        if deviceLoop==nil{deviceLoop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==token,!self.offline else{return}
                if self.online,self.shareSnapshot?.room==nil{await self.tickDevice()}
                let idle=self.lowPower && !self.player.wantsPlayback && self.deviceSnapshot?.active() != true && self.shareSnapshot?.room==nil
                do{try await Task.sleep(for:.seconds(idle ? 12:5))}catch{return}
            }
        }}
        if playbackQueueLoop==nil{playbackQueueLoop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==token,!self.offline else{return}
                if self.online{await self.syncPlaybackQueue()}
                let idle=self.lowPower && !self.player.wantsPlayback && self.deviceSnapshot?.active() != true && self.shareSnapshot?.room==nil
                do{try await Task.sleep(for:.seconds(idle ? 6:2))}catch{return}
            }
        }}
    }
    @discardableResult func shareRequest(_ action:ShareAction,args:[String:JSONValue]=[:])async throws->ShareSnapshot{
        guard let client,let uid=member?.id,!offline,online,!shareBusy else{throw NoiseError.noSession}
        let token=epoch;shareBusy=true;defer{if epoch==token{shareBusy=false}}
        let answer=try await client.noiseShare(.init(action,args),previous:shareSnapshot,expectedUID:uid)
        guard epoch==token,!Task.isCancelled else{throw NoiseError.changedAccount};shareSnapshot=answer;return answer
    }
    private func tickShare()async{
        guard !shareBusy,let uid=member?.id else{return}
        do{
            let old=shareSnapshot?.room
            let snapshot=try await shareRequest(old == nil ? .snapshot:.heartbeat,args:old.map{["p_room":.string($0.id)]} ?? [:])
            guard let room=snapshot.room else{if old?.mode == .both{player.pause()};sharedPrepared=nil;sharedStarted=nil;sharedReadyKey=nil;sharedStartAttempt=nil;sharePublished=nil;return}
            let host=room.host==uid
            let roomArg:[String:JSONValue]=["p_room":.string(room.id)]
            if host,let command=room.command,sharedCommands.insert(command.id).inserted{
                if snapshot.serverNow()-command.at<=30000{
                    switch command.type{
                    case "select":if let song=command.track.flatMap({rows([$0]).first}),playable(song){play(song,in:[song])}
                    case "play":player.resume()
                    case "pause":player.pause()
                    case "toggle":player.toggle()
                    case "next":player.next()
                    case "prev":player.previous()
                    case "seek":player.seek(command.position)
                    default:break
                    }
                }
                _ = try await shareRequest(.ack,args:["p_room":.string(room.id),"p_command":.string(command.id),"p_playing":.bool(player.error==nil)])
            }
            if room.mode == .both{
                if host,room.phase != "preparing",room.phase != "scheduled",let song=player.track,!song.isLocal,(room.trackID != song.id || room.phase=="paused"),player.wantsPlayback{
                    let transport=player.transport;player.pause()
                    _ = try await shareRequest(.prepare,args:["p_room":.string(room.id),"p_track":.string(song.id),"p_entry":transport.entry.map{.string($0)} ?? .null,"p_position":.number(transport.position),"p_duration":.number(transport.duration),"p_playing":.bool(true)]);return
                }
                if let id=room.trackID,let song=rows([id]).first,playable(song){
                    if room.phase=="preparing",sharedPrepared != room.key{
                        player.prepareShared(song,at:room.position)
                        sharedPrepared=room.key;sharedStarted=nil;sharedReadyKey=nil;sharedStartAttempt=nil;return
                    }
                    if room.phase=="preparing",sharedPrepared==room.key,sharedReadyKey != room.key,player.sharedReady{
                        _ = try await shareRequest(.ready,args:["p_room":.string(room.id),"p_generation":.number(room.generation)]);sharedReadyKey=room.key;return
                    }
                    if room.phase=="scheduled",sharedStarted != room.key,(snapshot.secondsToStart() ?? 0)<=0,player.sharedReady{
                        if sharedStartAttempt != room.key{sharedStartAttempt=room.key;player.resume();return}
                        if player.playing{_ = try await shareRequest(.started,args:["p_room":.string(room.id),"p_generation":.number(room.generation)]);sharedStarted=room.key;return}
                    }
                    if room.phase=="scheduled",sharedStarted==room.key{
                        if host,!player.wantsPlayback{let packet=ShareRequest.transport(.publish,room:room.id,transport:player.transport);_ = try await shareRequest(packet.action,args:packet.args);return}
                        if !host,player.playing,abs(player.position-snapshot.position())>2.5{player.seek(snapshot.position())}
                    }
                    if !host,room.phase=="paused",player.wantsPlayback{player.pause()}
                }
            }else if host{
                let state=player.transport,elapsed=Date().timeIntervalSince(sharePublishedAt)
                if !player.loading,state.changed(from:sharePublished,elapsed:elapsed){
                    sharePublished=state;sharePublishedAt=Date()
                    let packet=ShareRequest.transport(.publish,room:room.id,transport:state)
                    _ = try await shareRequest(packet.action,args:packet.args)
                }
            }
            if room.mode == .single,!host,player.wantsPlayback{player.pause()}
            if host,let party=room.party{
                if party.closed,let winner=party.winner,partyRounds.insert(party.round).inserted,let song=rows([winner]).first,playable(song){player.insertNext(song)}
                else if !party.closed,party.remaining(position:snapshot.position())<=0{_ = try await shareRequest(.partyClose,args:roomArg.merging(["p_entry":.string(party.round)]){$1})}
            }
        }catch{}
    }
    func deviceRequest(_ action:String,args:[String:JSONValue]=[:])async throws->DeviceSnapshot{
        guard let client,let uid=member?.id,!offline,online,!deviceBusy else{throw NoiseError.noSession}
        let token=epoch;deviceBusy=true;defer{if epoch==token{deviceBusy=false}}
        var requestArgs=args;requestArgs["p_label"] = .string(UIDevice.current.name+" · iOS")
        let result=try await client.deviceControl(action:action,device:deviceID,args:requestArgs,expectedUID:uid)
        guard epoch==token else{throw NoiseError.changedAccount};deviceSnapshot=result;return result
    }
    var ownsDevice:Bool{deviceSnapshot?.session?.device==deviceID && deviceSnapshot?.active()==true}
    private func tickDevice()async{
        guard !deviceBusy else{return}
        do{
            let snapshot=try await deviceRequest("snapshot")
            if snapshot.active(),!ownsDevice,player.wantsPlayback{player.pause()}
            if ownsDevice,let pending=snapshot.session?.commands.first{
                if pending.type=="transfer_out",snapshot.serverMS-pending.at<30000{
                    if outgoingHandoff?.0 != pending.id{outgoingHandoff=(pending.id,player.transport);player.pause()}
                    guard let sent=outgoingHandoff else{return}
                    let next=try await deviceRequest("complete_transfer",args:["p_ack":.string(pending.id),"p_state":sent.1.raw])
                    outgoingHandoff=nil
                    if next.session?.device==deviceID{if sent.1.playing{player.resume()};notice="El otro dispositivo ya no está conectado."}
                    return
                }
                if pending.type=="handoff",snapshot.serverMS-pending.at<30000{
                    if !deviceCommands.contains(pending.id){
                        guard let id=pending.track,let song=rows([id]).first else{return}
                        let token=epoch
                        let state:QueueState?
                        if let client,let uid=member?.id{state=(try? await client.queueSync(device:deviceID,room:nil,expectedUID:uid))?.state}else{state=nil}
                        guard epoch==token,ownsDevice else{return}
                        if let queue=state?.aligned(to:id,position:pending.position){player.restore(queue.snapshot(),rows:catalog);if pending.playing{player.resume()}}
                        else{player.selectShared(song,at:pending.position,play:pending.playing)}
                        deviceCommands.insert(pending.id)
                    }
                    _ = try await deviceRequest("ack",args:["p_ack":.string(pending.id)])
                    return
                }
                if deviceCommands.insert(pending.id).inserted,snapshot.serverMS-pending.at<30000{
                    if deviceCommands.count>128{deviceCommands=[pending.id]}
                    switch pending.type{
                    case "select":if let id=pending.track,let song=rows([id]).first{play(song,in:[song])}
                    case "enqueue":if let id=pending.track,let song=rows([id]).first{player.insertNext(song)}
                    case "toggle":player.toggle()
                    case "play":player.resume()
                    case "pause":player.pause()
                    case "next":player.next()
                    case "prev":player.previous()
                    case "seek":player.seek(pending.position)
                    case "shuffle":player.shuffle.toggle()
                    case "repeat":player.cycleRepeat()
                    default:break
                    }
                }
                _ = try await deviceRequest("ack",args:["p_ack":.string(pending.id)])
            }else if ownsDevice{
                let state=player.transport,elapsed=Date().timeIntervalSince(devicePublishedAt)
                if state.changed(from:devicePublished,elapsed:elapsed) || elapsed>25{_ = try await deviceRequest("publish",args:["p_state":state.raw]);devicePublished=state;devicePublishedAt=Date()}
            }else if !snapshot.active(),player.wantsPlayback{_ = try await deviceRequest("claim",args:["p_label":.string(UIDevice.current.name)])}
        }catch{}
    }
    func sendDeviceCommand(_ type:String)async throws{
        guard deviceSnapshot?.session?.device != nil,!ownsDevice else{return}
        _ = try await deviceRequest("command",args:["p_command":.object(["type":.string(type),"position":.number(0),"track":.null])])
    }
    func takeDevice()async throws{
        if let snap=deviceSnapshot,snap.supportsTransfer,let owner=snap.session?.device,snap.connected().contains(where:{$0.id==owner}){try await transferDevice(to:deviceID);return}
        guard let owner=deviceSnapshot?.session?.device else{return}
        let next=try await deviceRequest("takeover",args:["p_label":.string(UIDevice.current.name),"p_command":.object(["device":.string(owner)])])
        if ownsDevice,let id=next.session?.transport.track,let song=rows([id]).first{
            let state:QueueState?
            if let client,let uid=member?.id{state=(try? await client.queueSync(device:deviceID,room:nil,expectedUID:uid))?.state}else{state=nil}
            if let queue=state?.aligned(to:id,position:next.position()){player.restore(queue.snapshot(),rows:catalog);player.resume()}
            else{player.selectShared(song,at:next.position(),play:true)}
        }
    }
}
