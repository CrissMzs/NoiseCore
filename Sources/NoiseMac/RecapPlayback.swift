import AVFoundation
import SwiftUI
import NoiseCore

/// Summary audio is isolated from the queue, listening journal and Share.
@MainActor
final class RecapPlayback:ObservableObject {
    @Published private(set) var message=""
    @Published private(set) var muted=false
    private let audio=AVQueuePlayer()
    private var loop:AVPlayerLooper?
    private var resume:(()->Void)?
    private var request=UUID()
    private var paused=false
    private static var starts=[String:Double]()
    func begin(model:AppModel,summary:WrappedSummary)async{
        stop()
        guard let id=summary.topSongs.first?.trackID else{return}
        guard let track=model.track(id),let uid=model.account?.id else{message="Canción del mes no disponible.";return}
        guard !model.share.active,model.remoteDeviceLabel==nil,model.preview.item==nil else{message="Audio no disponible durante otra sesión.";return}
        let key=uid+"|"+id,token=request,main=model.player,session=main.playbackSessionID,oldID=main.track?.id
        do{
            let url=try await model.recapURL(track)
            guard !Task.isCancelled,token==request,model.account?.id==uid,main.playbackSessionID==session,
                  main.track?.id==oldID,!main.remoteDisplay,!model.share.active,model.preview.item==nil else{return}
            let offset=WrappedSummary.recapStart(duration:track.duration,previous:Self.starts[key])
            Self.starts[key]=offset
            audio.volume=Float(main.volume)
            loop=AVPlayerLooper(player:audio,templateItem:AVPlayerItem(url:url))
            if offset>0 {await audio.seek(to:CMTime(seconds:offset,preferredTimescale:600))}
            guard !Task.isCancelled,request==token,model.account?.id==uid,main.playbackSessionID==session,
                  main.track?.id==oldID,!main.remoteDisplay,!model.share.active,model.preview.item==nil else{return}
            if main.wantsLocalPlayback {
                main.pauseForPreview()
                resume={ [weak model] in
                    guard let model,model.account?.id==uid,!model.share.active,model.remoteDeviceLabel==nil,
                          model.player.playbackSessionID==session,model.player.track?.id==oldID,
                          !model.player.wantsLocalPlayback,model.preview.item==nil else{return}
                    model.player.playCommand()
                }
            }
            if !paused{audio.play()}
            var stalled=0
            while !Task.isCancelled,token==request {
                if model.account?.id != uid || main.playbackSessionID != session || main.track?.id != oldID || main.wantsLocalPlayback || model.share.active || main.remoteDisplay || model.preview.item != nil{
                    resume=nil;stop();return
                }
                stalled=paused || audio.timeControlStatus == .playing ? 0:stalled+1
                if audio.status == .failed || audio.currentItem?.status == .failed || loop?.status == .failed || stalled>60 || (model.isOffline && !url.isFileURL){
                    stop();message="No se pudo reproducir la canción del mes.";return
                }
                try await Task.sleep(for:.milliseconds(200))
            }
        }catch{
            if token==request,!Task.isCancelled{stop();message="Canción del mes no disponible."}
        }
    }
    func setPaused(_ value:Bool){
        paused=value
        if value{audio.pause()}else if loop != nil{audio.play()}
    }
    func toggleMute(){muted.toggle();audio.isMuted=muted}
    func stop(){
        request=UUID();audio.pause();loop?.disableLooping();loop=nil;audio.removeAllItems()
        let callback=resume;resume=nil;message="";callback?()
    }
}
