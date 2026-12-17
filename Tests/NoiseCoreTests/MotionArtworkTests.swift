import XCTest
@testable import NoiseCore

final class MotionArtworkTests:XCTestCase{
    let base=URL(string:"https://cdn.mzstatic.com/album/master.m3u8")!
    func testIdentityAndTrustedVariants()throws{
        XCTAssertEqual(MotionAlbum(artist:"Beyoncé",album:"Álbum!")?.key,MotionAlbum(artist:"Beyonce",album:"album")?.key)
        XCTAssertNil(MotionAlbum(artist:"A",album:"Sencillos"))
        XCTAssertThrowsError(try MotionManifest.safeURL("https://mzstatic.com.evil.example/file.m3u8"))
        let text="""
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=1000000,RESOLUTION=360x360,CODECS="avc1.640028"
        low.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=720x720,CODECS="avc1.640028"
        high.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=720x720,CODECS="avc1.640028,mp4a.40.2"
        audio.m3u8
        """
        XCTAssertEqual(try MotionManifest.variants(text,base:base)?.map{$0.url.lastPathComponent},["high.m3u8","low.m3u8"])
    }
    func testBoundedMediaPlaylist()throws{
        let text="""
        #EXTM3U
        #EXT-X-MAP:URI="init.mp4",BYTERANGE="100@0"
        #EXTINF:3,
        #EXT-X-BYTERANGE:200@100
        loop.mp4
        #EXTINF:3,
        #EXT-X-BYTERANGE:200
        loop.mp4
        #EXT-X-ENDLIST
        """
        let result=try MotionManifest.segments(text,base:base)
        XCTAssertEqual(result.duration,6)
        XCTAssertEqual(result.parts.map(\.range),[0..<100,100..<300,300..<500])
        XCTAssertTrue(result.fits(nil))
        XCTAssertThrowsError(try MotionManifest.segments(text.replacingOccurrences(of:"#EXTM3U",with:"#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\""),base:base))
        XCTAssertThrowsError(try MotionManifest.segments(text.replacingOccurrences(of:"#EXT-X-ENDLIST",with:""),base:base))
    }
    private func box(_ type:String,_ data:Data)->Data{
        let size=UInt32(data.count+8)
        return Data([UInt8(size>>24),UInt8((size>>16)&255),UInt8((size>>8)&255),UInt8(size&255)])+Data(type.utf8)+data
    }
    func testVideoOnlyInitialization(){
        func track(_ handler:String)->Data{box("trak",box("mdia",box("hdlr",Data(repeating:0,count:8)+Data(handler.utf8))))}
        let good=box("ftyp",Data())+box("moov",track("vide"))
        XCTAssertTrue(MotionManifest.videoOnlyInit(good))
        XCTAssertFalse(MotionManifest.videoOnlyInit(box("ftyp",Data())+box("moov",track("vide")+track("soun"))))
        XCTAssertFalse(MotionManifest.videoOnlyInit(Data(good.dropLast())))
    }
}
