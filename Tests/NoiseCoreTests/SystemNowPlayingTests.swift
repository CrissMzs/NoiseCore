import XCTest
import CoreGraphics
import MediaPlayer
@testable import NoiseCore

final class SystemNowPlayingTests:XCTestCase{
    @MainActor private func waitUntil(_ condition:()->Bool)async{
        for _ in 0..<150{
            if condition(){return}
            try? await Task.sleep(for:.milliseconds(10))
        }
    }
    private func bitmap()->CGImage{
        let context=CGContext(data:nil,width:1024,height:1024,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red:0.2,green:0.3,blue:0.4,alpha:1)
        context.fill(CGRect(x:0,y:0,width:1024,height:1024))
        return context.makeImage()!
    }
    func testArtworkOnlyLoadsForPlaybackAndRemainsAvailableWhenPaused()async{
        await verifyArtworkLifetime()
    }
    @MainActor private func verifyArtworkLifetime()async{
        let image=bitmap()
        var info:[String:Any]?,playing:Bool?,loads=0
        let media=SystemNowPlaying{value,state in info=value;playing=state}
        media.loadArtwork={_ in loads+=1;return image}
        var track=Track(id:"first",title:"Fixture A",artist:"Test",duration:100);track.coverKey="cover-a"
        media.update(track:track,position:4,duration:100,playing:false,requestArtwork:false)
        XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String,"Fixture A")
        XCTAssertNil(info?[MPMediaItemPropertyArtwork]);XCTAssertEqual(loads,0)
        media.update(track:track,position:4,duration:100,playing:true,requestArtwork:true)
        await waitUntil{info?[MPMediaItemPropertyArtwork] != nil}
        let artwork=info?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
        XCTAssertNotNil(artwork);XCTAssertEqual(artwork?.bounds.width,768)
        for i in 5..<10{media.update(track:track,position:Double(i),duration:100,playing:true,requestArtwork:true,force:true)}
        XCTAssertEqual(loads,1)
        XCTAssertNotNil(info?[MPMediaItemPropertyArtwork]);XCTAssertEqual(playing,true)
        media.update(track:track,position:9,duration:100,playing:false,requestArtwork:false)
        XCTAssertNotNil(info?[MPMediaItemPropertyArtwork]);XCTAssertEqual(playing,false)
        XCTAssertEqual(info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double,0)
        media.stop();XCTAssertNil(info);XCTAssertNil(playing)
    }
    func testLateArtworkCannotReplaceCurrentTrackOrRestoreStoppedMetadata()async{
        await verifyCancellation()
    }
    @MainActor private func verifyCancellation()async{
        let image=bitmap()
        var info:[String:Any]?,writes=0,waiting:CheckedContinuation<CGImage?,Never>?
        let media=SystemNowPlaying{value,_ in info=value;writes+=1}
        media.loadArtwork={song in
            if song.id=="first"{return await withCheckedContinuation{waiting=$0}}
            return image
        }
        var first=Track(id:"first",title:"Fixture A",artist:"Test",duration:100);first.coverKey="cover-a"
        var second=Track(id:"second",title:"Fixture B",artist:"Test",duration:80);second.coverKey="cover-b"
        media.update(track:first,position:0,duration:100,playing:true,requestArtwork:true)
        await waitUntil{waiting != nil}
        guard let pending=waiting else{XCTFail("Artwork request did not start");media.stop();return}
        media.update(track:second,position:12,duration:80,playing:true,requestArtwork:true)
        XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String,"Fixture B")
        XCTAssertNil(info?[MPMediaItemPropertyArtwork])
        await waitUntil{info?[MPMediaItemPropertyArtwork] != nil}
        XCTAssertNotNil(info?[MPMediaItemPropertyArtwork]);XCTAssertEqual(info?[MPMediaItemPropertyTitle] as? String,"Fixture B")
        let before=writes
        pending.resume(returning:image);waiting=nil
        try? await Task.sleep(for:.milliseconds(50))
        XCTAssertEqual(writes,before)
        media.update(track:first,position:0,duration:100,playing:true,requestArtwork:true)
        await waitUntil{waiting != nil}
        guard let stoppedPending=waiting else{XCTFail("Stopped request did not start");media.stop();return}
        media.stop();XCTAssertNil(info)
        let afterStop=writes
        stoppedPending.resume(returning:image);waiting=nil
        try? await Task.sleep(for:.milliseconds(50))
        XCTAssertNil(info);XCTAssertEqual(writes,afterStop)
    }
}
