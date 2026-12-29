import SwiftUI
import AVFoundation
import MediaPlayer
import NoiseCore

@MainActor
final class NativePlayer: ObservableObject {
    enum RepeatMode: String, CaseIterable { case off, all, one }
    @Published private(set) var track: Track?
    struct CoverBlend: Equatable {
        let index:Int
        let progress:Double
    }
    @Published private(set) var coverBlend: CoverBlend?
    // Private transport sample: no ObservableObject invalidations for the
    // second lyric clock. Fullscreen reads it on its existing visible timer.
    private(set) var expandedMixClock:PCMClockSpan.Position?
    private(set) var expandedMixSampleTime:TimeInterval=0
    var expandedMixCandidate:(index:Int,track:Track)?{
        if let blend=coverBlend,queue.indices.contains(blend.index){return (blend.index,queue[blend.index])}
        guard !remoteDisplay,let mix=activeMix,queue.indices.contains(mix.next),
              let window=mixPlaybackWindow,position>=max(0,window.outStart-25) else{return nil}
        return (mix.next,queue[mix.next])
    }
    @Published private(set) var queue: [Track] = [] {
        didSet{
            let ids=queue.map(\.id)
            if ids != queueTrackIDs{queueTrackIDs=ids;queueRevision &+= 1}
        }
    }
    private var queueTrackIDs:[String]=[]
    private(set) var queueRevision:UInt=0
    struct QueueOrderKey:Equatable{
        let revision:UInt,index:Int,shuffle:Bool,repeatMode:RepeatMode
        let playlist:String?,album:String?,session:UUID
    }
    var queueOrderKey:QueueOrderKey{
        .init(revision:queueRevision,index:index,shuffle:shuffle,repeatMode:repeatMode,playlist:originPlaylist,album:originAlbum,session:playbackSessionID)
    }
    @Published private(set) var index: Int = 0
    @Published private(set) var automaticIDs:Set<String>=[]
    @Published private(set) var flowMode=false
    private(set) var autoplayAnchorID:String?
    private(set) var playbackSessionID=UUID()
    private(set) var blockedAutomaticIDs:Set<String>=[]
    private var waitingContinuation=false
    private var radioResetNeeded=false
    var waitingForRecommendations:Bool{waitingContinuation}
    var onNeedRecommendations:(()->Void)?
    var onPlaybackIntent:(()->Void)?
    var remoteGate:((String,Track?,Double)->Bool)?
    private(set) var shareSession=false,shareBarrier=false,shareGuest=false
    private var partyNext:String?
    var onShareStart:((Track,Double)->Void)?
    var shareEntry:String?{track == nil ? nil:listenEntry.uuidString.lowercased()}
    var shareHasAudio:Bool{flight != nil || (usingPCM && pcm.active) || player.currentItem != nil}
    func sharePrepared(trackID:String,position target:Double)->Bool{
        guard track?.id==trackID,!remoteDisplay,!loading,!seeking,flight==nil,error==nil,abs(position-target)<1.5 else{return false}
        if usingPCM{return pcm.isPrepared}
        guard let item=player.currentItem,item.status == .readyToPlay else{return false}
        if currentLocal || item.isPlaybackLikelyToKeepUp{return true}
        let buffered=item.loadedTimeRanges.map{$0.timeRangeValue}.filter{$0.start.seconds<=position+0.1 && CMTimeRangeGetEnd($0).seconds>=position}.map{CMTimeRangeGetEnd($0).seconds-position}.max() ?? 0
        return buffered>=min(2,max(0.15,duration-position))
    }
    func configureShare(active:Bool,both:Bool,guest:Bool){
        let changed=shareSession != active || shareBarrier != both || shareGuest != guest
        shareSession=active;shareBarrier=both;shareGuest=guest
        if changed{updateBackgroundClocks()}
        if !active{partyNext=nil}
        if changed{updateLookahead(resetCommitted:true);checkPlaybackCache(force:true)}
    }
    func leaveSpecialModesForShare(){
        let special=flowMode
        flowMode=false
        if special{clearAutomaticUpcoming()}
    }
    func prepareShare(_ song:Track,offset:Double,guest:Bool,newEntry:Bool){
        if guest && (newEntry || track?.id != song.id || remoteDisplay){
            start([song],at:song.id,play:false,offset:offset);return
        }
        if track?.id != song.id{
            selectShareHost(song,offset:offset,play:false);return
        }
        if wantsLocalPlayback{pauseCommand()}
        if shareHasAudio,abs(position-offset)<0.25{return}
        if shareHasAudio,flight==nil,!remoteDisplay,player.currentItem != nil{seek(offset)}
        else{leaveRemoteDisplay();load(song,offset:offset,play:false,continuation:true)}
    }
    func selectShareHost(_ song:Track,offset:Double=0,play:Bool){
        if let at=queue.firstIndex(where:{$0.id==song.id}){index=at;load(song,offset:offset,play:play)}
        else if track != nil{
            let at=min(index+1,queue.count);queue.insert(song,at:at);index=at;load(song,offset:offset,play:play)
        }else{start([song],at:song.id,play:play,offset:offset)}
    }
    func clearPartyWinner(){partyNext=nil}
    func insertPartyWinner(_ song:Track){
        guard !shareGuest,queue.indices.contains(index)else{return}
        if let next=queue.indices.first(where:{$0>index && queue[$0].id==song.id}){queue.remove(at:next)}
        queue.insert(song,at:min(index+1,queue.count));partyNext=song.id;automaticIDs.remove(song.id);blockedAutomaticIDs.remove(song.id)
        updateLookahead(resetCommitted:true);saveSnapshot(force:true)
    }
    @Published private(set) var remoteDisplay=false
    var wantsLocalPlayback:Bool{wantsPlay && !remoteDisplay}
    var deviceTransport:DeviceTransport{
        DeviceTransport(track:track?.id,entry:track == nil ? nil:listenEntry.uuidString.lowercased(),position:position,duration:duration,playing:playing && !loading && !remoteDisplay)
    }
    func applyRemoteDisplay(song:Track?,state:DeviceTransport,position:Double){
        let entering = !remoteDisplay
        if entering{
            onListenBoundary?(.pause);generation=UUID();flight?.cancel();flight=nil;wantsPlay=false;clearItem();activeMix=nil;remoteDisplay=true
            flowMode=false;automaticIDs=[];originPlaylist=nil;originAlbum=nil
        }
        if entering || track?.id != song?.id{track=song;queue=song.map{[$0]} ?? [];index=0}
        if entering{checkPlaybackCache(force:true)}
        let jumped=abs(self.position-position)>1
        if abs(self.position-position)>0.05 || entering{self.position=position}
        if duration != state.duration{duration=state.duration}
        if playing != state.playing{playing=state.playing}
        if loading{loading=false};if error != nil{error=nil}
        publishNowPlaying(force:jumped || entering)
    }
    func leaveRemoteDisplay(){
        guard remoteDisplay else{return}
        remoteDisplay=false;playing=false;wantsPlay=false;publishNowPlaying()
    }
    func toggleShuffle(){if remoteGate?("shuffle",nil,0)==true{return};if activeMix != nil || pcm.hasCommittedNext{return};shuffle.toggle()}
    func cycleRepeat(){if remoteGate?("repeat",nil,0)==true{return};let all=RepeatMode.allCases;if let i=all.firstIndex(of:repeatMode){repeatMode=all[(i+1)%all.count]}}
    func playCommand(){if remoteGate?("play",nil,0)==true{return};if !wantsPlay{toggle()}}
    func pauseCommand(){if remoteGate?("pause",nil,0)==true{return};if wantsPlay{toggle()}}

    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published var error: String?
    @Published var repeatMode: RepeatMode = .off {didSet{
        if repeatMode != oldValue,!restoringOrder{
            updateLookahead(resetCommitted:true);saveSnapshot(force:true)
            if repeatMode == .off{onNeedRecommendations?()}
        }
    }}
    private var restoringOrder=false
    @Published var shuffle = false {didSet{
        if shuffle != oldValue,!restoringOrder{
            if shuffle,!pcm.hasCommittedNext,queue.indices.contains(index){
                queue=Array(queue.prefix(index+1))+queue.dropFirst(index+1).shuffled()
            }
            updateLookahead(resetCommitted:true);saveSnapshot(force:true);onNeedRecommendations?()
        }
    }}
    @Published var volume: Double = 0.9 { didSet { player.volume = Float(max(0, min(1, volume)));pcm.setVolume(volume) } }
    @Published private(set) var usingPCM=false
    @Published private(set) var airPlayMode=false
    var airPlayPlayer:AVPlayer{player}
    func setAirPlayMode(_ enabled:Bool){
        guard airPlayMode != enabled,!remoteDisplay,!shareSession else{return}
        airPlayMode=enabled
        // Keep the original queue, position and listening entry. Changing
        // engines happens only after an explicit AirPlay mode decision.
        guard let song=track else{return}
        if enabled{
            if usingPCM || promotionTask != nil{load(song,offset:position,play:wantsPlay,preferPCM:false,continuation:true)}
            else{updateLookahead(resetCommitted:false)}
        }else if localURL?(song) != nil{
            load(song,offset:position,play:wantsPlay,continuation:true)
        }else{
            updateLookahead(resetCommitted:false)
            refreshPreparedAudio()
        }
    }
    @Published var audioPreferences=NativeAudioPreferences(){
        didSet{
            guard oldValue != audioPreferences else{return}
            // pcm.applyEQ(audioPreferences.equalizer) // EQ disabled on macOS
            if oldValue.normalization != audioPreferences.normalization {pcm.setNormalization(audioPreferences.normalization)}
            if oldValue.normalization != audioPreferences.normalization {updateStreamEffects()}
            if oldValue.crossfade != audioPreferences.crossfade || oldValue.gapless != audioPreferences.gapless {updateLookahead(resetCommitted:true)}
            onAudioPreferencesChanged?(audioPreferences.normalized)
        }
    }
    private struct ActiveMix:Equatable {
        let next:Int
        let plan:MixPlan
    }
    @Published private var activeMix:ActiveMix?
    private var mixForCurrent:ActiveMix? {
        guard !airPlayMode,!remoteDisplay,!shareSession,!shareBarrier,repeatMode != .one,!shuffle,
              let originPlaylist,let next=sequentialNext(),next != index,
              queue.indices.contains(index),queue.indices.contains(next),
              let plan=mixPlanProvider?(originPlaylist,queue,index,next) else{return nil}
        if let url=resolvedLocal,vocals?(url) != nil{return nil}
        return ActiveMix(next:next,plan:plan)
    }
    var mixPlaybackWindow:MixPlan.Window? {
        guard let mix=activeMix,queue.indices.contains(mix.next),duration>0 else{return nil}
        return mix.plan.window(outDuration:duration,inDuration:queue[mix.next].duration)
    }
    var coverTransitionDuration:Double{mixPlaybackWindow?.duration ?? max(0.1,audioPreferences.crossfade)}
    var timelineDuration:Double{
        guard let window=mixPlaybackWindow else{return duration}
        if coverBlend==nil,position>window.outStart+0.25{return duration}
        return window.outStart
    }
    var timelinePosition:Double{min(max(0,position),timelineDuration)}
    func seekTimeline(_ seconds:Double){
        guard seconds.isFinite else{return}
        let target=min(timelineDuration,max(0,seconds))
        let boundary=mixPlaybackWindow.map{timelineDuration==$0.outStart && target >= $0.outStart-0.001} ?? false
        if !remoteDisplay,let track,let mix=activeMix,queue.indices.contains(mix.next),
           localURL?(track) != nil,localURL?(queue[mix.next]) != nil,(!usingPCM || boundary) {
            if remoteGate?("seek",nil,target)==true{return}
            load(track,offset:target,play:wantsPlay,continuation:true,mixBoundary:boundary)
        }else{seek(target)}
    }
    var originPlaylist:String?
    var originAlbum:String?
    var localURL:((Track)->URL?)?
    var mixPlanProvider:((String,[Track],Int,Int)->MixPlan?)?
    var onAudioPreferencesChanged:((NativeAudioPreferences)->Void)?
    var resolve: ((Track) async throws -> URL)?
    var onStarted: ((Track) -> Void)?
    var onListenSample:((Track,UUID,Double,Double,Double,Bool)->Void)?
    var onListenBoundary:((ListenBoundary)->Void)?
    private var listenEntry=UUID()
    private var seeking=false
    private var currentLocal=false
    var onSnapshot: ((PlaybackSnapshot) -> Void)?
    private var lastSnapshot = Date.distantPast
    private var savedQueueKey:QueueOrderKey?
    private var queueUpdatedMS:Double?
    private let player = AVPlayer()
    private let pcm=LocalPCMTransport()
    let systemNowPlaying=SystemNowPlaying()
    private var visualsActive=true
    func setVisualsActive(_ active:Bool){
        // Visual presentation is independent from the audio graph.
        guard visualsActive != active else{return}
        visualsActive=active
        updateBackgroundClocks()
    }
    private func updateBackgroundClocks(){
        let background = !visualsActive && !shareSession
        pcm.setBackgroundMode(background)
        installTimeObserver(interval:background ? 0.5:0.25)
    }
    var visualAmplitude:Double { playing ? (usingPCM ? pcm.visualAmplitude:streamEffects?.amplitude ?? 0) : 0 }
    private var streamEffects:StreamAudioEffects?
    private var streamEffectTask:Task<Void,Never>?
    var vocals: ((URL)->(URL,Double)?)? { didSet { pcm.vocals = vocals } }
    private var audibleSegment:UUID?
    private var resolvedLocal:URL?
    private var timer: Any?
    private var timeObserverInterval:Double=0
    private var timeObserverEpoch=UUID()
    private var finished: NSObjectProtocol?
    private var itemObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var flight: Task<Void, Never>?
    private var promotionTask:Task<Void,Never>?
    private var promotionAttempt:UUID?
    private var generation = UUID()
    private var wantsPlay = false
    private var idleReleased=false
    private var started = false
    private var recoveryTask:Task<Void,Never>?
    private var recoveryAttempts=0
    private var streamOpenedAt=Date.distantPast
    private var lastProgressAt=Date.distantPast
    private var lastProgressPosition=0.0
    private var remoteCommands: [(MPRemoteCommand, Any)] = []
    init() {
        player.volume = Float(volume)
        player.automaticallyWaitsToMinimizeStalling = true
        installTimeObserver(interval:0.25)
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self,!self.usingPCM,!self.remoteDisplay else { return }
                let wasPlaying=self.playing
                let playing=self.player.timeControlStatus == .playing
                if self.playing != playing{self.playing=playing}
                if wasPlaying && !self.playing {self.onListenBoundary?(.pause)}
                if self.player.currentItem != nil {
                    let loading=self.wantsPlay && self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    if self.loading != loading{self.loading=loading}
                }
                if self.playing, !self.started, let track = self.track {
                    // Request a useful forward buffer only after playback starts;
                    // the first audible frame must never wait for preloading.
                    if !self.currentLocal{self.player.currentItem?.preferredForwardBufferDuration=20}
                    self.started = true; self.onStarted?(track)
                }
                self.publishNowPlaying()
                if wasPlaying != self.playing{self.checkPlaybackCache(force:true)}
            }
        }
        pcm.setVolume(volume)
        pcm.onPosition = {[weak self] value,playing,loading in self?.pcmPosition(value,playing:playing,loading:loading)}
        pcm.onEnd = {[weak self] in if let self,self.usingPCM{self.advance(automatic:true)}}
        pcm.onError = {[weak self] _ in
            guard let self,self.usingPCM,let song=self.track else{return}
            self.load(song,offset:self.position,play:self.wantsPlay,preferPCM:false,continuation:true)
        }
        setupRemoteCommands()
    }
    private func installTimeObserver(interval:Double){
        guard timer==nil || interval != timeObserverInterval else{return}
        if let timer{player.removeTimeObserver(timer)}
        timeObserverInterval=interval
        let epoch=UUID();timeObserverEpoch=epoch
        timer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: interval, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self,self.timeObserverEpoch==epoch,!self.usingPCM,self.player.currentItem != nil else { return }
                if time.seconds.isFinite,abs(self.position-max(0,time.seconds))>=0.01 { self.position = max(0, time.seconds) }
                if abs(self.position-self.lastProgressPosition)>0.45{self.lastProgressAt=Date();self.lastProgressPosition=self.position;self.recoveryAttempts=0}
                if let d = self.player.currentItem?.duration.seconds, d.isFinite, d > 0, self.duration != d { self.duration = d }
                if self.playing,!self.seeking,let song=self.track{
                    self.onListenSample?(song,self.listenEntry,self.position,self.duration,1,self.currentLocal)
                }
                self.publishNowPlaying()
                self.saveSnapshot()
            }
        }
    }
    func restore(_ saved: PlaybackSnapshot, tracks: [String: Track]) {
        guard saved.trackIDs.indices.contains(saved.index), let song = tracks[saved.trackIDs[saved.index]] else { return }
        generation = UUID(); clearItem()
        let prefix = saved.trackIDs.prefix(saved.index).compactMap { tracks[$0] }
        let suffix = saved.trackIDs.dropFirst(saved.index + 1).compactMap { tracks[$0] }
        playbackSessionID=UUID();waitingContinuation=false;radioResetNeeded=false;blockedAutomaticIDs=[]
        queue = prefix + [song] + suffix; index = prefix.count; track = song; originPlaylist=saved.originPlaylist;originAlbum=saved.originAlbum
        automaticIDs=(saved.automaticIDs ?? []).intersection(queue.map(\.id));flowMode=saved.flowMode ?? false
        autoplayAnchorID=saved.autoplayAnchorID ?? song.id
        queueUpdatedMS=saved.queueUpdatedMS
        position = max(0, min(song.duration, saved.position.isFinite ? saved.position : 0))
        duration = song.duration; volume = saved.volume.isFinite ? max(0,min(1,saved.volume)) : 0.9
        restoringOrder=true;shuffle = saved.shuffle; repeatMode = RepeatMode(rawValue: saved.repeatMode) ?? .off;restoringOrder=false
        savedQueueKey=queueOrderKey
        loading = false; wantsPlay = false; started = false; error = nil
        updateLookahead(resetCommitted:false)
        publishNowPlaying(force:true)
        checkPlaybackCache(force:true)
    }
    var playbackSnapshot:PlaybackSnapshot?{
        guard track != nil,queue.indices.contains(index),position.isFinite else{return nil}
        return PlaybackSnapshot(trackIDs:queueTrackIDs,index:index,position:position,shuffle:shuffle,repeatMode:repeatMode.rawValue,volume:volume,originPlaylist:originPlaylist,automaticIDs:automaticIDs,autoplayAnchorID:autoplayAnchorID,flowMode:flowMode,djMode:false,momentsMode:false,originAlbum:originAlbum,queueUpdatedMS:queueUpdatedMS)
    }
    func saveSnapshot(force: Bool = false) {
        checkPlaybackCache(force:force)
        guard !remoteDisplay,!shareGuest,var snapshot=playbackSnapshot, force || Date().timeIntervalSince(lastSnapshot) >= 10 else { return }
        let key=queueOrderKey
        if key != savedQueueKey{queueUpdatedMS=Date().timeIntervalSince1970*1000;savedQueueKey=key}
        snapshot.queueUpdatedMS=queueUpdatedMS
        lastSnapshot = Date()
        onSnapshot?(snapshot)
    }
    func start(_ tracks: [Track], at id: String, play: Bool = true, offset: Double = 0, originPlaylist:String?=nil,flowMode:Bool=false,originAlbum:String?=nil) {
        guard let initial = tracks.firstIndex(where: { $0.id == id }) else { return }
        if remoteGate?("select",tracks[initial],0)==true{return}
        leaveRemoteDisplay()
        if flowMode{
            onListenBoundary?(.switchTrack);flight?.cancel();clearItem()
            restoringOrder=true;shuffle=false;repeatMode = .off;restoringOrder=false
        }
        playbackSessionID=UUID();blockedAutomaticIDs=[];waitingContinuation=false;radioResetNeeded=false
        queue=shuffle && tracks.count>1 ? [tracks[initial]]+tracks.indices.filter{$0 != initial}.map{tracks[$0]}.shuffled():tracks;index=shuffle ? 0:initial;self.originPlaylist=originPlaylist;self.originAlbum=originAlbum;self.flowMode=flowMode
        automaticIDs=flowMode ? Set(tracks.map(\.id)):[];autoplayAnchorID=flowMode ? nil:id
        load(tracks[initial],offset:offset,play:play)
        onNeedRecommendations?()
    }
    /// Ordinary local music can use Apple's optimized AVPlayer decoder.
    /// Reserve the custom 48 kHz PCM graph for features that actually need it.
    static func requiresPCM(preferences:NativeAudioPreferences,hasMix:Bool,hasVocalBacking:Bool,mixBoundary:Bool)->Bool{
        hasMix || hasVocalBacking || mixBoundary || preferences.gapless || preferences.crossfade>0 || preferences.normalization
    }
    func load(_ song: Track, offset: Double = 0, play: Bool = true, preferPCM:Bool=true,continuation:Bool=false,recovering:Bool=false,mixBoundary:Bool=false) {
        if !recovering{recoveryAttempts=0}
        recoveryTask?.cancel();recoveryTask=nil
        lastProgressAt=Date();lastProgressPosition=offset
        if play{onPlaybackIntent?()}
        onListenBoundary?(continuation ? .seek:.switchTrack)
        if !continuation{listenEntry=UUID()}
        flight?.cancel()
        let epoch = UUID(); generation = epoch
        clearItem()
        idleReleased=false
        track = song; position = max(0, offset); duration = song.duration
        updateAutoplayAnchor(song)
        // The old PCM graph is already stopped; changing the pending tail
        // cannot invalidate scheduled absolute indexes on this load.
        if radioResetNeeded{radioResetNeeded=false;_ = discardAutomaticTail()}
        let heldForShare=shareBarrier && play && !continuation
        wantsPlay = play && !heldForShare; loading = true; error = nil; started = false
        let initialMix=mixForCurrent;if activeMix != initialMix{activeMix=initialMix}
        if heldForShare{onShareStart?(song,position)}
        publishNowPlaying(force:true)
        saveSnapshot(force: true)
        flight = Task(priority:.userInitiated) { [weak self] in
            guard let self, let resolve = self.resolve else { return }
            defer{if generation==epoch{flight=nil}}
            do {
                let url:URL
                if let local=localURL?(song){url=local}else{url=try await resolve(song)}
                try Task.checkCancellation()
                guard generation == epoch else { return }
                currentLocal=url.isFileURL;streamOpenedAt=Date()
                let needsPCM=Self.requiresPCM(preferences:audioPreferences,hasMix:activeMix != nil,
                    hasVocalBacking:url.isFileURL && vocals?(url) != nil,mixBoundary:mixBoundary)
                if preferPCM,!airPlayMode,url.isFileURL,needsPCM {
                    usingPCM=true;resolvedLocal=url
                    do {
                        let actualMix=mixForCurrent;if activeMix != actualMix{activeMix=actualMix}
                        let next=nextPreparation()
                        try await pcm.start(url:url,index:index,offset:offset,play:wantsPlay,
                                            nextURL:next?.url,nextIndex:next?.index,nextPlan:next?.plan,mixBoundary:mixBoundary)
                        guard generation==epoch else{return}
                        pcm.setPlaying(wantsPlay)
                        return
                    } catch is CancellationError {return}
                    catch {
                        guard generation==epoch else{return}
                        pcm.stop();usingPCM=false;resolvedLocal=nil
                        // If a format or output device is unsupported, retain
                        // native AVPlayer rather than making the song unusable.
                    }
                }
                let item = AVPlayerItem(url: url)
                player.replaceCurrentItem(with: item)
                itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] _, _ in
                    Task { @MainActor in
                        guard let self, let item, self.generation == epoch, self.player.currentItem === item else { return }
                        switch item.status {
                        case .readyToPlay:
                            self.loading = false
                            self.prepareStreamEffects(item,epoch:epoch)
                            let d = item.duration.seconds
                            if d.isFinite && d > 0 { self.duration = d }
                        case .failed:
                            if self.recoverStreamIfNeeded(force:true){return}
                            self.wantsPlay = false; self.loading = false; self.playing = false
                            self.error = item.error?.localizedDescription ?? "No se pudo reproducir el audio."
                            self.onListenBoundary?(.failure)
                        default: break
                        }
                    }
                }
                finished = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == epoch else { return }
                        self.advance(automatic: true)
                    }
                }
                if offset > 0 {
                    seeking=true
                    await player.seek(to: CMTime(seconds: offset, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                    guard generation == epoch else { return }
                    seeking=false
                }
                if wantsPlay { player.play();scheduleRecoveryWatch() } else { loading = false }
                publishNowPlaying()
            } catch is CancellationError {
                // A previous request must never replace the newly selected item.
            } catch {
                guard generation == epoch else { return }
                if recoverStreamIfNeeded(force:true){return}
                self.error = error.localizedDescription; loading = false; wantsPlay = false;onListenBoundary?(.failure)
            }
        }
    }
    @discardableResult private func recoverStreamIfNeeded(force:Bool=false)->Bool{
        guard wantsPlay,!remoteDisplay,!shareSession,!usingPCM,!seeking,let song=track,recoveryAttempts<2 else{return false}
        guard force || Date().timeIntervalSince(lastProgressAt)>10 else{return false}
        recoveryAttempts+=1
        let at=position,token=generation,attempt=recoveryAttempts
        recoveryTask?.cancel()
        recoveryTask=Task{[weak self] in
            if attempt>1{do{try await Task.sleep(for:.seconds(2))}catch{return}}
            guard let self,self.generation==token,self.wantsPlay,!Task.isCancelled else{return}
            self.load(song,offset:at,play:true,continuation:true,recovering:true)
        }
        return true
    }
    private func scheduleRecoveryWatch(){
        recoveryTask?.cancel()
        let token=generation
        recoveryTask=Task{[weak self] in
            while !Task.isCancelled{
                do{try await Task.sleep(for:.seconds(2))}catch{return}
                guard let self,self.generation==token,self.wantsPlay,!self.usingPCM,!self.remoteDisplay,!self.shareSession else{return}
                if self.seeking{self.lastProgressAt=Date();continue}
                if self.duration>0,self.position>=self.duration-0.5{return}
                if self.recoverStreamIfNeeded(){return}
                if self.recoveryAttempts>=2,Date().timeIntervalSince(self.lastProgressAt)>15{
                    self.loading=false;self.wantsPlay=false;self.playing=false;self.player.pause();self.error="No se pudo recuperar el audio. Pulsa reproducir para reintentar.";self.publishNowPlaying();return
                }
            }
        }
    }
    // The saved EQ configuration is preserved but is never passed to DSP.
    private var macAudioPreferences:NativeAudioPreferences{
        var prefs=audioPreferences;prefs.equalizer.enabled=false;return prefs
    }
    private func updateStreamEffects(){
        if !audioPreferences.normalization{
            streamEffectTask?.cancel();streamEffectTask=nil
            if streamEffects != nil{player.currentItem?.audioMix=nil;streamEffects=nil}
            return
        }
        if let streamEffects{streamEffects.configure(macAudioPreferences,visual:false)}
        else if !usingPCM,let item=player.currentItem,item.status == .readyToPlay{
            prepareStreamEffects(item,epoch:generation)
        }
    }
    private func prepareStreamEffects(_ item:AVPlayerItem,epoch:UUID){
        guard audioPreferences.normalization else{return}
        guard streamEffectTask==nil,streamEffects==nil else{return}
        streamEffectTask=Task{[weak self,weak item] in
            guard let self,let item else{return}
            defer{if generation==epoch{streamEffectTask=nil}}
            do{
                // The item is already ready; the audio track is loaded without
                // delaying initial playback or performing another download.
                let tracks=try await item.asset.loadTracks(withMediaType:.audio)
                guard !Task.isCancelled,generation==epoch,player.currentItem===item,!usingPCM,
                      let track=tracks.first,let effect=StreamAudioEffects() else{return}
                guard audioPreferences.normalization else{return}
                effect.configure(macAudioPreferences,visual:false)
                guard let mix=effect.mix(track:track)else{return}
                streamEffects=effect;item.audioMix=mix
            }catch{ /* keep the original AVPlayer audio, never interrupt playback */ }
        }
    }
    private func clearItem() {
        promotionTask?.cancel();promotionTask=nil;promotionAttempt=nil
        recoveryTask?.cancel();recoveryTask=nil
        streamEffectTask?.cancel();streamEffectTask=nil;streamEffects=nil
        coverBlend=nil;expandedMixClock=nil;usingPCM=false;pcm.stop();resolvedLocal=nil;audibleSegment=nil;seeking=false;currentLocal=false
        player.pause(); playing = false; itemObservation?.invalidate(); itemObservation = nil
        if let finished { NotificationCenter.default.removeObserver(finished) }; finished = nil
        player.replaceCurrentItem(with: nil)
    }
    /// A paused, hidden player needs no retained decoder or audio graph. The
    /// next explicit play/seek resolves from disk first using the saved position.
    func releaseIdleResources(){
        guard !visualsActive,!wantsPlay,!playing,!loading,!seeking,!remoteDisplay,!shareSession,
              !waitingContinuation,flight==nil,promotionTask==nil,track != nil,
              usingPCM || player.currentItem != nil else{return}
        clearItem();idleReleased=true;publishNowPlaying(force:true)
        checkPlaybackCache(force:true)
    }
    func preferAvailableFile(){
        guard !remoteDisplay,!shareSession,!usingPCM,!currentLocal,let track,
              wantsPlay,localURL?(track) != nil else{return}
        load(track,offset:position,play:true,continuation:true)
    }
    func activateLocalVoiceProcessing(){
        guard !airPlayMode,!remoteDisplay,!shareSession,let track,let local=localURL?(track) else{return}
        if usingPCM,resolvedLocal==local {refreshMix();return}
        load(track,offset:position,play:wantsPlay,continuation:true)
    }
    func pauseForPreview() { if wantsPlay { toggle() } }
    func toggle() {
        if remoteGate?("toggle",nil,0)==true{return}
        guard let track else { return }
        if waitingContinuation{waitingContinuation=false;if position>=max(0,duration-0.2){load(track);return}}
        if wantsPlay {onListenBoundary?(.pause);if promotionTask != nil{promotionTask?.cancel();promotionTask=nil;pcm.stop()}}else{onPlaybackIntent?()}
        if usingPCM,pcm.active {
            wantsPlay.toggle();pcm.setPlaying(wantsPlay);playing=pcm.playing;loading=false
        } else if wantsPlay {
            wantsPlay = false; recoveryTask?.cancel();recoveryTask=nil; player.pause(); loading = false
        } else if flight != nil,player.currentItem==nil {
            wantsPlay=true;loading=true
        } else if player.currentItem == nil || player.currentItem?.status == .failed {
            load(track, offset: duration>0 && position>=duration-0.1 ? 0:position,continuation:idleReleased)
        } else if !currentLocal,(localURL?(track) != nil || Date().timeIntervalSince(streamOpenedAt)>300){
            load(track,offset:position,play:true,continuation:true)
        } else {
            wantsPlay = true;lastProgressAt=Date();lastProgressPosition=position;recoveryAttempts=0
            if duration > 0 && position >= duration - 0.1 { seek(0) }
            player.play();scheduleRecoveryWatch()
        }
        publishNowPlaying(force:true); saveSnapshot(force: true)
    }
    func seek(_ seconds: Double) {
        if remoteGate?("seek",nil,seconds)==true{return}
        guard seconds.isFinite, track != nil else { return }
        if promotionTask != nil {promotionTask?.cancel();promotionTask=nil;pcm.stop()}
        let value = max(0, min(duration > 0 ? duration : seconds, seconds))
        onListenBoundary?(.seek);position = value
        if usingPCM,let track {
            load(track,offset:value,play:wantsPlay,continuation:true);return
        }
        if player.currentItem==nil{publishNowPlaying(force:true);saveSnapshot(force:true);return}
        seeking=true
        let epoch=generation
        player.seek(to: CMTime(seconds: value, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero){[weak self] _ in
            Task{@MainActor in if let self,self.generation==epoch{self.seeking=false;self.onListenBoundary?(.seek)}}
        }
        publishNowPlaying(force:true); saveSnapshot(force: true)
    }
    var canPlayInQueue: ((Track)->Bool)?
    private func available(_ i:Int)->Bool { canPlayInQueue?(queue[i]) ?? true }
    private func sequentialNext()->Int? {
        if let next=queue.indices.dropFirst(index+1).first(where:available){return next}
        return repeatMode == .all ? queue.indices.first(where:available):nil
    }
    func previous() {
        if remoteGate?("prev",nil,0)==true{return}
        if position > 3 { seek(0); return }
        guard !queue.isEmpty else { return }
        index = queue.indices.prefix(index).reversed().first(where:available) ?? index; load(queue[index])
    }
    func next() { if remoteGate?("next",nil,0)==true{return};advance(automatic: false) }
    private func advance(automatic: Bool) {
        guard !queue.isEmpty else { return }
        if automatic{onListenBoundary?(.ended)}
        if shareGuest{
            wantsPlay=false;player.pause();if usingPCM{pcm.stop();usingPCM=false}
            loading=false;playing=false;publishNowPlaying();return
        }
        if let forced=partyNext,index+1<queue.count,queue[index+1].id==forced{
            partyNext=nil;waitingContinuation=false;index+=1;load(queue[index]);return
        }
        if repeatMode == .one, automatic {load(queue[index]);return}
        // The visible, persisted queue is the shuffle plan; advance sequentially.
        if let next=sequentialNext(){waitingContinuation=false;index=next;load(queue[index]);return}
        wantsPlay = false; player.pause(); if usingPCM {pcm.stop();usingPCM=false}
        loading=false;playing=false;waitingContinuation=true;publishNowPlaying();saveSnapshot(force:true)
        onNeedRecommendations?()
    }
    func playableUpcomingCount(upTo limit:Int=6)->Int{
        var count=0
        for i in queue.indices.dropFirst(index+1) where available(i){
            count+=1;if count>=limit{break}
        }
        return count
    }
    var hasManualUpcoming:Bool{
        queue.indices.dropFirst(index+1).contains{!automaticIDs.contains(queue[$0].id) && available($0)}
    }
    private func updateAutoplayAnchor(_ song:Track){
        guard !flowMode,!automaticIDs.contains(song.id),autoplayAnchorID != song.id else{return}
        autoplayAnchorID=song.id;radioResetNeeded=true
    }
    func reconcileRadioAnchor()->Bool{
        guard radioResetNeeded else{return true}
        // A committed PCM transition must complete under its original indices.
        guard !usingPCM || !pcm.hasCommittedNext else{return false}
        radioResetNeeded=false;clearAutomaticUpcoming();return true
    }
    func appendAutomatic(_ tracks:[Track],session:UUID,allowRecycled:Bool=false){
        guard playbackSessionID==session,repeatMode == .off,track != nil,!remoteDisplay,!shareGuest else{return}
        let existing=allowRecycled ? Array(queue.suffix(from:max(0,index-11))):queue
        var seen=Set(existing.map(\.id)).union(blockedAutomaticIDs),counts:[String:Int]=[:],added:[Track]=[]
        for row in queue.dropFirst(index+1) where automaticIDs.contains(row.id) && (canPlayInQueue?(row) ?? true){
            for artist in DiscoveryGraph.creditedArtists(row){counts[artist,default:0]+=1}
        }
        for row in tracks where canPlayInQueue?(row) ?? true{
            let credits=DiscoveryGraph.creditedArtists(row)
            guard credits.allSatisfy({counts[$0,default:0]<4}),seen.insert(row.id).inserted else{continue}
            for artist in credits{counts[artist,default:0]+=1};added.append(row)
        }
        guard !added.isEmpty else{return}
        automaticIDs.formUnion(added.map(\.id));queue.append(contentsOf:added)
        if waitingContinuation,let next=sequentialNext(){waitingContinuation=false;index=next;load(queue[index])}
        else{updateLookahead(resetCommitted:false);saveSnapshot(force:true)}
    }
    @discardableResult private func discardAutomaticTail()->Bool{
        let removed=queue.dropFirst(index+1).filter{automaticIDs.contains($0.id)}.map(\.id)
        guard !removed.isEmpty else{return false}
        let previous=Array(queue.prefix(index+1)),remaining=queue.dropFirst(index+1).filter{!automaticIDs.contains($0.id)}
        queue=previous+remaining
        // A repeated recording in history retains its radio classification.
        let stillPresent=Set(queueTrackIDs)
        automaticIDs.subtract(removed.filter{!stillPresent.contains($0)})
        return true
    }
    func clearAutomaticUpcoming(){
        if usingPCM,pcm.hasCommittedNext{radioResetNeeded=true;return}
        guard discardAutomaticTail() else{return}
        updateLookahead(resetCommitted:true);saveSnapshot(force:true)
    }
    /// Prepare PCM while AVPlayer is still audible. Switch at a future
    /// source position only if both local files and the graph are ready.
    /// A slow graph or cache never stops the stream to wait for a mix.
    func refreshPreparedAudio(){
        updateLookahead(resetCommitted:false)
        guard !airPlayMode,!usingPCM,wantsLocalPlayback,playing,!loading,!seeking,flight==nil,
              promotionTask==nil,promotionAttempt != generation,let song=track,let mix=activeMix,
              queue.indices.contains(mix.next),let current=localURL?(song),let next=localURL?(queue[mix.next]),
              let window=mixPlaybackWindow,window.outStart-position>4 else{return}
        let epoch=generation,oldIndex=index
        promotionAttempt=epoch
        promotionTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch{promotionTask=nil;if !usingPCM{pcm.stop()}}}
            do{
                for lead in [0.9,1.8]{
                    try Task.checkCancellation()
                    let now=player.currentTime().seconds
                    guard now.isFinite,let window=mixPlaybackWindow,now+lead+1<window.outStart else{return}
                    let target=now+lead
                    try await pcm.start(url:current,index:oldIndex,offset:target,play:false,nextURL:next,nextIndex:mix.next,nextPlan:mix.plan)
                    let deadline=Date().addingTimeInterval(4)
                    while !Task.isCancelled,generation==epoch,wantsPlay,activeMix==mix,!seeking,!remoteDisplay,!shareSession,Date()<deadline{
                        let at=player.currentTime().seconds
                        if !at.isFinite || at>target+0.06{break}
                        if pcm.isPrepared,at>=target-0.015{
                            // Ignore AVPlayer's queued status callbacks from
                            // here on, but keep the same listening-session ID.
                            usingPCM=true;resolvedLocal=current;currentLocal=true
                            itemObservation?.invalidate();itemObservation=nil
                            if let finished{NotificationCenter.default.removeObserver(finished)};finished=nil
                            recoveryTask?.cancel();recoveryTask=nil
                            streamEffectTask?.cancel();streamEffectTask=nil;streamEffects=nil
                            player.pause();player.replaceCurrentItem(with:nil)
                            pcm.setPlaying(true);saveSnapshot(force:true)
                            return
                        }
                        try await Task.sleep(for:.milliseconds(15))
                    }
                    guard generation==epoch,wantsPlay,activeMix==mix,!seeking,!Task.isCancelled else{return}
                }
            }catch{}
        }
    }
    /// Do not compete with a seek, a stalled stream or a synchronized start.
    /// After the current file is local, no network buffer is necessary.
    var canPrefetchAudio:Bool{
        guard !shareGuest,wantsLocalPlayback,playing,!loading,!seeking,queue.indices.contains(index) else{return false}
        if usingPCM || currentLocal{return true}
        guard let item=player.currentItem,item.status == .readyToPlay,item.isPlaybackLikelyToKeepUp else{return false}
        let ahead=item.loadedTimeRanges.map{$0.timeRangeValue}.filter{$0.start.seconds<=position+0.1 && CMTimeRangeGetEnd($0).seconds>=position}.map{CMTimeRangeGetEnd($0).seconds-position}.max() ?? 0
        // AVPlayer may not maintain 30 seconds of forward buffer on shorter
        // tracks. Allow a healthy 12-second buffer or the entire remaining song.
        return ahead>=12 || (duration>0 && ahead>=max(0,duration-position-0.5))
    }
    var playbackCacheTracks:[Track]{
        guard !remoteDisplay,!shareGuest,track != nil,queue.indices.contains(index) else{return []}
        let window=PlaybackCacheWindow(count:queue.count,index:index,repeatAll:repeatMode == .all)
        // Mix Mode requires the currently streaming source and the incoming
        // file; preserve that preparation before the ordinary lookahead.
        let first=activeMix != nil && !usingPCM || repeatMode == .one
        var seen=Set<String>()
        return window.priority(currentFirst:first).map{queue[$0]}.filter{seen.insert($0.id).inserted}
    }
    var playbackCacheProtectedURLs:Set<URL>{
        var result=pcm.cacheProtectedURLs
        if let resolvedLocal{result.insert(resolvedLocal)}
        if let url=(player.currentItem?.asset as? AVURLAsset)?.url,url.isFileURL{result.insert(url)}
        return result
    }
    var onPlaybackCacheCheck:(()->Void)?
    private var lastPlaybackCacheCheck=Date.distantPast
    private func checkPlaybackCache(force:Bool=false){
        guard force || Date().timeIntervalSince(lastPlaybackCacheCheck)>=2 else{return}
        lastPlaybackCacheCheck=Date()
        onPlaybackCacheCheck?()
    }
    func updateCatalogMetadata(_ updates:[String:Track]){
        queue=queue.map{updates[$0.id] ?? $0}
        if let old=track,let replacement=updates[old.id]{track=replacement;publishNowPlaying(force:true)}
        saveSnapshot(force:true)
    }
    func refreshMix(){
        if let id=originPlaylist,shuffle,let next=sequentialNext(),mixPlanProvider?(id,queue,index,next) != nil {shuffle=false}
        refreshPreparedAudio()
        onMixPreparationRequested?()
    }
    var onMixPreparationRequested:(()->Void)?
    private func pcmPosition(_ value:PCMClockSpan.Position,playing:Bool,loading:Bool) {
        guard usingPCM,queue.indices.contains(value.index) else{return}
        let blend = value.incomingIndex.map { CoverBlend(index:$0,progress:value.coverProgress) }
        expandedMixClock = blend == nil ? nil:value
        if blend != nil{expandedMixSampleTime=ProcessInfo.processInfo.systemUptime}
        let changed=audibleSegment != value.segment
        // The PCM engine retains its 80 ms clock and precise scheduling.
        // Only the published visual interpolation is coalesced while hidden.
        if blend != coverBlend,
           blend==nil || coverBlend==nil || changed || abs((blend?.progress ?? 0)-(coverBlend?.progress ?? 0)) >= (visualsActive ? 0.012:0.04){
            coverBlend=blend
        }
        if changed {
            if audibleSegment != nil {onListenBoundary?(.switchTrack);listenEntry=UUID()}
            if audibleSegment != nil || track?.id != queue[value.index].id{started=false}
            audibleSegment=value.segment;index=value.index
            if track?.id != queue[index].id{track=queue[index];resolvedLocal=localURL?(queue[index])}
            if let track{updateAutoplayAnchor(track)}
            if track?.id==partyNext{partyNext=nil}
        }
        // One position update, not four unconditional ObservableObject sends
        // every 80 ms. Preserve the PCM clock and transition animation.
        if self.position != value.seconds,
           changed || !playing || abs(self.position-value.seconds)>=(visualsActive ? 0.16:0.24){
            self.position=value.seconds
        }
        if self.duration != value.duration { self.duration=value.duration }
        if self.playing != playing { self.playing=playing }
        let waiting=loading && wantsPlay
        if self.loading != waiting { self.loading=waiting }
        if playing,!started,let track{started=true;onStarted?(track)}
        if playing,let track{onListenSample?(track,listenEntry,value.seconds,value.duration,value.rate,true)}
        publishNowPlaying(force:changed);saveSnapshot(force:changed)
        if changed{updateLookahead(resetCommitted:false)}
    }
    private func nextPreparation()->(url:URL?,index:Int,plan:MixPlan?)? {
        guard !shareBarrier,queue.indices.contains(index) else{return nil}
        let next:Int?
        if repeatMode == .one {next=index}
        else if shuffle{next=nil}
        else{next=sequentialNext()}
        guard let next else{return nil}
        let p=audioPreferences.normalized
        var plan=activeMix?.next == next ? activeMix?.plan:nil
        if plan==nil,p.crossfade>0,next != index,!shareSession {
            var m=MixPlan();m.duration=p.crossfade;plan=m
        }
        guard p.gapless || plan != nil else{return nil}
        return (localURL?(queue[next]),next,plan)
    }
    private func updateLookahead(resetCommitted:Bool) {
        let newMix=mixForCurrent
        if activeMix != newMix{activeMix=newMix}
        guard usingPCM,pcm.active,queue.indices.contains(index) else{return}
        if resetCommitted,pcm.hasCommittedNext,let track {
            // Already scheduled samples must finish; edits apply to subsequent
            // transitions rather than interrupting audio currently audible.
            if coverBlend == nil {load(track,offset:position,play:wantsPlay,continuation:true)}
            return
        }
        guard !pcm.hasCommittedNext else{return}
        let preparation=nextPreparation()
        pcm.setNext(url:preparation?.url,index:preparation?.index,plan:preparation?.plan)
    }
    func addNext(_ song: Track) {
        if remoteGate?("enqueue",song,0)==true{return}
        if track == nil { start([song], at: song.id); return }
        queue.insert(song, at: min(index + 1, queue.count)); updateLookahead(resetCommitted:true);saveSnapshot(force: true)
    }
    func enqueue(_ song: Track) { if remoteGate?("enqueue",song,0)==true{return};if track == nil { start([song], at: song.id) } else { queue.append(song); updateLookahead(resetCommitted:true);saveSnapshot(force: true) } }
    @discardableResult func moveUpcoming(from:Int,to:Int)->Bool {
        guard !shareSession,!remoteDisplay,queue.indices.contains(from),queue.indices.contains(to),
              from>index,to>index,from != to else { return false }
        // Never tear down a crossfade whose frames have already been scheduled.
        if usingPCM,pcm.hasCommittedNext { return false }
        let item=queue.remove(at:from);queue.insert(item,at:to)
        updateLookahead(resetCommitted:false);saveSnapshot(force:true);return true
    }
    func remove(at offset: Int) {
        guard !shareGuest,queue.indices.contains(offset), offset != index else { return }
        let removed=queue[offset];if automaticIDs.contains(removed.id){blockedAutomaticIDs.insert(removed.id);automaticIDs.remove(removed.id)}
        queue.remove(at: offset); if offset < index { index -= 1; if usingPCM,let track{load(track,offset:position,play:wantsPlay,continuation:true); return} };updateLookahead(resetCommitted:true);saveSnapshot(force:true);onNeedRecommendations?()
    }
    func jump(to offset: Int) { guard queue.indices.contains(offset) else { return };guard available(offset) else{error="Esta canción no está descargada.";return};if remoteGate?("select",queue[offset],0)==true{return};waitingContinuation=false;index=offset;load(queue[index]) }
    func stop() {
        onListenBoundary?(.reset)
        generation = UUID(); flight?.cancel(); flight = nil; wantsPlay = false; clearItem()
        idleReleased=false;activeMix=nil;remoteDisplay=false;partyNext=nil;track = nil; queue = []; originPlaylist=nil;originAlbum=nil;automaticIDs=[];flowMode=false;autoplayAnchorID=nil;playbackSessionID=UUID();blockedAutomaticIDs=[];waitingContinuation=false;radioResetNeeded=false;index = 0; duration = 0; position = 0; loading = false; error = nil
        systemNowPlaying.stop()
        checkPlaybackCache(force:true)
    }
    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func register(_ command: MPRemoteCommand, _ action: @escaping @MainActor () -> Void) {
            command.isEnabled = true
            let token = command.addTarget { _ in Task { @MainActor in action() }; return .success }
            remoteCommands.append((command, token))
        }
        register(center.playCommand) { [weak self] in self?.playCommand() }
        register(center.pauseCommand) { [weak self] in self?.pauseCommand() }
        register(center.togglePlayPauseCommand) { [weak self] in self?.toggle() }
        register(center.nextTrackCommand) { [weak self] in self?.next() }
        register(center.previousTrackCommand) { [weak self] in self?.previous() }
        center.changePlaybackPositionCommand.isEnabled = true
        let token = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in self?.seek(time) }; return .success
        }
        remoteCommands.append((center.changePlaybackPositionCommand, token))
    }
    private func publishNowPlaying(force:Bool=false) {
        systemNowPlaying.update(track:track,position:position,duration:duration,
                                playing:playing && !loading,requestArtwork:wantsPlay || playing,
                                interval:visualsActive ? 1:5,force:force)
    }
}
