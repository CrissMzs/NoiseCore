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
    private let engine = AVPlayer()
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
    var localURL: ((Track)->URL?)?
    var remoteURL: ((Track) async throws -> URL)?
    var canPlay: ((Track)->Bool)?
    var didChange: ((Track?)->Void)?
    var save: ((PlaybackSnapshot)->Void)?

    init() {
        clock = engine.addPeriodicTimeObserver(forInterval: CMTime(seconds:0.15,preferredTimescale:600),queue:.main){[weak self] value in
            Task { @MainActor in
                guard let self,self.track != nil,value.seconds.isFinite else{return}
                self.position=max(0,value.seconds)
                self.playing=self.engine.timeControlStatus == .playing
                if self.wantsPlay,self.engine.currentItem?.status == .readyToPlay {self.loading=self.engine.timeControlStatus == .waitingToPlayAtSpecifiedRate}
                if Date().timeIntervalSince(self.lastSave)>5{self.persist()}
            }
        }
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
        installCommands()
    }
    private func activate() throws {
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playback,mode:.default)
        try session.setActive(true)
    }
    func start(_ rows:[Track],at id:String){
        guard let i=rows.firstIndex(where:{$0.id==id})else{return}
        queue=rows;index=i;load(rows[i],offset:0,play:true)
    }
    func restore(_ snapshot:PlaybackSnapshot,rows:[Track]){
        let lookup=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let restored=snapshot.trackIDs.compactMap{lookup[$0]}
        guard snapshot.trackIDs.indices.contains(snapshot.index),let selected=lookup[snapshot.trackIDs[snapshot.index]],let i=restored.firstIndex(where:{$0.id==selected.id})else{return}
        queue=restored;index=i;load(selected,offset:snapshot.position,play:false)
    }
    private func load(_ song:Track,offset:Double,play:Bool){
        flight?.cancel();epoch=UUID();let token=epoch
        clearItem()
        track=song;position=max(0,offset);duration=song.duration;wantsPlay=play;playing=false;error=nil
        loading=play;didChange?(song);persist();publish()
        // Restoring a nonlocal track must not sign or contact the server until Play.
        if !play,localURL?(song)==nil{return}
        if let file=localURL?(song){install(file,offset:offset,token:token);return}
        flight=Task(priority:.userInitiated){[weak self] in
            guard let self,let resolve=self.remoteURL else{return}
            do{
                let url=try await resolve(song)
                guard self.epoch==token,!Task.isCancelled else{return}
                self.install(self.localURL?(song) ?? url,offset:offset,token:token)
            }catch{
                guard self.epoch==token,!Task.isCancelled else{return}
                if let file=self.localURL?(song){self.install(file,offset:offset,token:token);return}
                self.loading=false;self.wantsPlay=false;self.error=error.localizedDescription;self.publish()
            }
        }
    }
    private func install(_ url:URL,offset:Double,token:UUID){
        guard token==epoch else{return}
        let item=AVPlayerItem(url:url)
        engine.replaceCurrentItem(with:item)
        status=item.observe(\.status,options:[.initial,.new]){[weak self,weak item] _,_ in
            Task{@MainActor in
                guard let self,let item,self.epoch==token,self.engine.currentItem===item else{return}
                switch item.status{
                case .readyToPlay:
                    if item.duration.seconds.isFinite,item.duration.seconds>0{self.duration=item.duration.seconds}
                    self.loading=false;self.publish()
                case .failed:
                    self.error=item.error?.localizedDescription ?? "No se pudo reproducir.";self.wantsPlay=false;self.loading=false;self.playing=false;self.publish()
                default:break
                }
            }
        }
        ended=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:item,queue:.main){[weak self] _ in
            Task{@MainActor in guard let self,self.epoch==token else{return};self.next()}
        }
        if offset>0{
            engine.seek(to:CMTime(seconds:offset,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero){[weak self] _ in
                Task{@MainActor in guard let self,self.epoch==token,self.wantsPlay else{return};self.begin()}
            }
        }else if wantsPlay{begin()}
    }
    private func begin(){
        do{try activate();engine.play();playing=true;publish()}
        catch{self.error=error.localizedDescription;wantsPlay=false;loading=false;playing=false}
    }
    func toggle(){if wantsPlay{pause()}else{resume()}}
    func resume(){
        guard let track else{return}
        if engine.currentItem==nil || engine.currentItem?.status == .failed {load(track,offset:position,play:true);return}
        wantsPlay=true;begin();persist()
    }
    func pause(){wantsPlay=false;engine.pause();playing=false;loading=false;persist();publish()}
    func seek(_ time:Double){
        guard time.isFinite,track != nil else{return}
        position=min(max(0,time),max(0,duration))
        engine.seek(to:CMTime(seconds:position,preferredTimescale:600),toleranceBefore:.zero,toleranceAfter:.zero)
        persist();publish()
    }
    func next(){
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
        flight?.cancel();epoch=UUID();clearItem()
        wantsPlay=false;playing=false;loading=false;track=nil;queue=[];position=0;duration=0;error=nil
        didChange?(nil);MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
    }
    private func clearItem(){
        engine.pause();status=nil
        if let ended{NotificationCenter.default.removeObserver(ended);self.ended=nil}
        engine.replaceCurrentItem(with:nil)
    }
    func persist(){
        guard track != nil,queue.indices.contains(index)else{return}
        lastSave=Date()
        save?(PlaybackSnapshot(trackIDs:queue.map(\.id),index:index,position:position,shuffle:false,repeatMode:"off",volume:1))
    }
    private func publish(){
        guard let track else{return}
        MPNowPlayingInfoCenter.default().nowPlayingInfo=[
            MPMediaItemPropertyTitle:track.title,MPMediaItemPropertyArtist:track.artistLabel,
            MPMediaItemPropertyAlbumTitle:track.albumLabel,MPMediaItemPropertyPlaybackDuration:duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:position,MPNowPlayingInfoPropertyPlaybackRate:wantsPlay ? 1.0:0.0]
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
