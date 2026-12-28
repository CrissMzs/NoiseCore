import SwiftUI
import AppKit
import Combine
import AVFoundation
import NoiseCore

/// Only full-size, visible covers use the separate muted video player. Static
/// thumbnails and the desktop transport never instantiate video decoders.
@MainActor
struct MotionCover:View{
    let model:AppModel
    @State private var revision=0
    var track:Track?
    var radius:CGFloat
    var visible=true
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var url:URL?
    @State private var mediaIdentity:String?
    private var allowed:Bool{visualsActive && visible && !reduceMotion && !disableMotion && model.animatedArtworkEnabled && track?.isLocal==false}
    private var albumIdentity:String{"\(model.account?.id ?? "guest")|\(track?.albumKey ?? "")"}
    private var identity:String{"\(albumIdentity)|\(allowed)|\(model.isOffline)"}
    var body:some View{
        let _=revision
        ZStack{
            SongArt(model:model,track:track,radius:radius)
            if allowed,mediaIdentity==albumIdentity,let url{
                NativeMotionVideo(url:url).allowsHitTesting(false).accessibilityHidden(true)
                    .transition(.opacity)
            }
        }.clipShape(RoundedRectangle(cornerRadius:radius))
            .aspectRatio(1,contentMode:.fit)
            .onReceive(model.artworkChanges){_ in revision+=1}
            .onReceive(model.$animatedArtworkEnabled.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
            .task(id:identity){
                let key=albumIdentity
                if mediaIdentity != key {url=nil;mediaIdentity=nil}
                guard allowed,let track else{url=nil;return}
                if let cached=await model.cachedMotionCover(track),!Task.isCancelled{
                    withAnimation(.easeInOut(duration:0.25)){url=cached;mediaIdentity=key}
                }
                if let fresh=await model.refreshMotionCover(track),!Task.isCancelled,fresh != url{
                    withAnimation(.easeInOut(duration:0.30)){url=fresh;mediaIdentity=key}
                }
            }
    }
}
@MainActor
private struct NativeMotionVideo:NSViewRepresentable{
    var url:URL
    func makeNSView(context:Context)->MotionVideoView{let view=MotionVideoView(frame:.zero);view.setMedia(url);return view}
    func updateNSView(_ nsView:MotionVideoView,context:Context){nsView.setMedia(url)}
    static func dismantleNSView(_ nsView:MotionVideoView,coordinator:()){nsView.stop()}
}
@MainActor
private final class MotionVideoView:NSView{
    private let videoLayer=AVPlayerLayer()
    private var player:AVQueuePlayer?
    private var looper:AVPlayerLooper?
    private var media:URL?
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true;layer=videoLayer;videoLayer.videoGravity = .resizeAspectFill
        videoLayer.backgroundColor=NSColor.clear.cgColor
    }
    required init?(coder:NSCoder){super.init(coder:coder);wantsLayer=true;layer=videoLayer;videoLayer.videoGravity = .resizeAspectFill}
    func setMedia(_ url:URL){
        guard media != url else{return}
        stop();media=url
        let queue=AVQueuePlayer()
        queue.isMuted=true;queue.volume=0
        looper=AVPlayerLooper(player:queue,templateItem:AVPlayerItem(url:url))
        player=queue;videoLayer.player=queue
        if window != nil{queue.play()}
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{player?.pause()}else{player?.play()}
    }
    func stop(){
        player?.pause();looper?.disableLooping();looper=nil
        player?.removeAllItems();videoLayer.player=nil;player=nil;media=nil
    }
}
