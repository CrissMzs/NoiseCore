import Foundation
import CoreGraphics
import MediaPlayer
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Native Apple media metadata, independent of window/view lifetime. There is
/// exactly one current cover, with no web server, URL exposure or extra player.
@MainActor
public final class SystemNowPlaying {
    private struct CoverIdentity:Equatable {
        let id:String,key:String?,inline:String?
        init(_ track:Track){
            id=track.id;key=track.coverKey
            inline=track.cover.flatMap{$0.hasPrefix("data:") ? $0:nil}
        }
        var available:Bool{key != nil || inline != nil}
    }
    private struct Stamp:Equatable {
        let id:String,title:String,artist:String,album:String
        let duration:Double,playing:Bool,artworkRevision:UInt64
    }
    private var identity:CoverIdentity?
    private var current:Stamp?
    private var last:Stamp?
    private var position=0.0,lastPublishedAt=0.0
    private var artwork:MPMediaItemArtwork?
    private var artworkRevision:UInt64=0
    private var artworkTask:Task<Void,Never>?
    private var token=UUID(),retryAt=0.0
    private let sink:([String:Any]?,Bool?)->Void
    public var loadArtwork:((Track)async->CGImage?)?

    /// The injected sink makes tests independent of the computer's currently
    /// playing music; production always uses MediaPlayer's public API.
    public init(publish:(([String:Any]?,Bool?)->Void)?=nil){
        sink=publish ?? {info,playing in
            let center=MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo=info
            #if os(macOS)
            let state:MPNowPlayingPlaybackState=playing.map{$0 ? .playing:.paused} ?? .stopped
            if center.playbackState != state{center.playbackState=state}
            #endif
        }
    }
    public func update(track:Track?,position:Double,duration:Double,playing:Bool,requestArtwork:Bool,interval:Double=2,force:Bool=false){
        guard let track else{stop();return}
        let key=CoverIdentity(track)
        if identity != key{
            // Cancel outstanding work and remove the last song's cover before
            // sending this title. The async result must match this generation.
            artworkTask?.cancel();artworkTask=nil;token=UUID();identity=key
            artwork=nil;artworkRevision &+= 1;retryAt=0
        }
        let safeDuration=duration.isFinite ? max(0,duration):0
        self.position=position.isFinite ? max(0,safeDuration>0 ? min(position,safeDuration):position):0
        current=Stamp(id:track.id,title:track.title,artist:track.artistLabel,album:track.albumLabel,duration:safeDuration,playing:playing,artworkRevision:artworkRevision)
        publish(interval:interval,force:force)
        guard requestArtwork,key.available,artwork==nil,artworkTask==nil,
              ProcessInfo.processInfo.systemUptime>=retryAt,let loadArtwork else{return}
        let request=token
        artworkTask=Task(priority:.utility){[weak self] in
            guard !Task.isCancelled else{return}
            let source=await loadArtwork(track)
            guard let self else{return}
            defer{if self.token==request{self.artworkTask=nil}}
            guard let image=source,!Task.isCancelled,self.token==request else{
                if self.token==request,!Task.isCancelled{self.retryAt=ProcessInfo.processInfo.systemUptime+30}
                return
            }
            // Bound the retained bitmap to a single 768px image. Resize away
            // from the UI actor; the artwork callback never uses disk/network.
            let work=Task.detached(priority:.utility){Self.scaled(image,to:CGSize(width:768,height:768))}
            let bounded=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard !Task.isCancelled,self.token==request,self.identity==key,let current=self.current else{return}
            guard let bounded else{self.retryAt=ProcessInfo.processInfo.systemUptime+30;return}
            self.artwork=Self.makeArtwork(bounded);self.artworkRevision &+= 1
            self.current=Stamp(id:current.id,title:current.title,artist:current.artist,album:current.album,duration:current.duration,playing:current.playing,artworkRevision:self.artworkRevision)
            self.publish(interval:0,force:true)
        }
    }
    public func stop(){
        let hadCurrent=current != nil || last != nil
        token=UUID();artworkTask?.cancel();artworkTask=nil;identity=nil;artwork=nil
        current=nil;last=nil;position=0;lastPublishedAt=0;retryAt=0
        if hadCurrent{sink(nil,nil)}
    }
    private func publish(interval:Double,force:Bool){
        guard let current else{return}
        let now=ProcessInfo.processInfo.systemUptime
        guard force || current != last || (current.playing && now-lastPublishedAt>=interval) else{return}
        last=current;lastPublishedAt=now
        var info:[String:Any]=[
            MPMediaItemPropertyTitle:current.title,MPMediaItemPropertyArtist:current.artist,
            MPMediaItemPropertyAlbumTitle:current.album,MPMediaItemPropertyPlaybackDuration:current.duration,
            MPNowPlayingInfoPropertyMediaType:MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime:position,MPNowPlayingInfoPropertyPlaybackRate:current.playing ? 1.0:0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate:1.0
        ]
        if let artwork{info[MPMediaItemPropertyArtwork]=artwork}
        sink(info,current.playing)
    }
    nonisolated private static func scaled(_ image:CGImage,to size:CGSize)->CGImage?{
        guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0,image.width>0,image.height>0 else{return nil}
        let factor=min(1,min(size.width/CGFloat(image.width),size.height/CGFloat(image.height)))
        let width=max(1,Int((CGFloat(image.width)*factor).rounded(.down))),height=max(1,Int((CGFloat(image.height)*factor).rounded(.down)))
        if width==image.width,height==image.height{return image}
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)else{return nil}
        context.interpolationQuality = .high
        context.draw(image,in:CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
        return context.makeImage()
    }
    nonisolated private static func makeArtwork(_ image:CGImage)->MPMediaItemArtwork{
        let bounds=CGSize(width:CGFloat(image.width),height:CGFloat(image.height))
        return MPMediaItemArtwork(boundsSize:bounds){requested in
            let bitmap=Self.scaled(image,to:requested) ?? image
            #if os(macOS)
            return NSImage(cgImage:bitmap,size:NSSize(width:CGFloat(bitmap.width),height:CGFloat(bitmap.height)))
            #else
            return UIImage(cgImage:bitmap)
            #endif
        }
    }
}
