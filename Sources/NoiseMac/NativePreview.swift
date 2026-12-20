import SwiftUI
import AVFoundation
import NoiseCore

/// Transient public preview player. It never changes the user's queue, playback
/// snapshot, listening history, media session, or download registry.
@MainActor
final class NativePreview:ObservableObject{
    @Published private(set) var item:StoreItem?
    @Published private(set) var progress=0.0
    @Published private(set) var playing=false
    private let audio=AVPlayer()
    private var observation:NSKeyValueObservation?
    private var end:NSObjectProtocol?
    private var tick:Task<Void,Never>?
    private var resume:(()->Void)?
    private var epoch=UUID()
    func start(_ track:StoreItem,main:NativePlayer,canResume:@escaping()->Bool){
        guard let url=track.preview,StoreItem.publicMedia(url.absoluteString) != nil else{return}
        if item?.id==track.id{stop(resume:true);return}
        let prior=resume
        stop(resume:false)
        if let prior{resume=prior}
        else if main.wantsLocalPlayback{
            let session=main.playbackSessionID,id=main.track?.id
            main.pauseForPreview()
            resume={[weak main] in
                if let main,canResume(),main.playbackSessionID==session,main.track?.id==id,!main.wantsLocalPlayback{main.playCommand()}
            }
        }
        item=track;let request=UUID();epoch=request
        let av=AVPlayerItem(url:url);audio.replaceCurrentItem(with:av)
        observation=av.observe(\.status,options:[.initial,.new]){[weak self,weak av] _,_ in
            Task{@MainActor in guard let self,self.epoch==request,let av else{return};if av.status == .failed{self.stop(resume:true)}}
        }
        end=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:av,queue:.main){[weak self] _ in
            Task{@MainActor in if let self,self.epoch==request{self.stop(resume:true)}}
        }
        audio.play()
        tick=Task{[weak self,weak main] in
            var stall=Date()
            while !Task.isCancelled{
                guard let self,epoch==request else{return}
                if main?.wantsLocalPlayback==true || !canResume(){stop(resume:false);return}
                playing=audio.timeControlStatus == .playing
                if playing{stall=Date()}
                else if Date().timeIntervalSince(stall)>15{stop(resume:true);return}
                let position=audio.currentTime().seconds,duration=av.duration.seconds
                if position.isFinite,duration.isFinite,duration>0{progress=min(1,max(0,position/duration))}
                do{try await Task.sleep(for:.milliseconds(150))}catch{return}
            }
        }
    }
    func stop(resume shouldResume:Bool){
        guard item != nil || resume != nil else{return}
        epoch=UUID();tick?.cancel();tick=nil;audio.pause();observation?.invalidate();observation=nil
        if let end{NotificationCenter.default.removeObserver(end)};end=nil;audio.replaceCurrentItem(with:nil)
        item=nil;progress=0;playing=false
        let callback=resume;resume=nil;if shouldResume{callback?()}
    }
}
