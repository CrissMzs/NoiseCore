import XCTest
import CoreGraphics
import ImageIO
@testable import NoiseCore

final class PersonalCoverTests:XCTestCase{
    func testReferenceValidationAndInlineLimit()throws{
        let bytes=Data([0xff,0xd8,0xff,0xd9])
        let ref=PersonalCover.reference(bytes)
        XCTAssertTrue(PersonalCover.validReference(ref))
        XCTAssertFalse(PersonalCover.validReference(ref.uppercased()))
        XCTAssertFalse(PersonalCover.validReference("r2j:../"+String(repeating:"a",count:61)))
        XCTAssertEqual(PersonalCover.bytes(try XCTUnwrap(PersonalCover.inline(bytes))),bytes)
        XCTAssertNil(PersonalCover.inline(Data(repeating:0,count:30000)))
        XCTAssertNil(PersonalCover.bytes("data:image/png;base64,"+bytes.base64EncodedString()))
    }
    func testLocalCoverEditRetainsUnknownFieldsAndRemovalIsOnlyMetadata()throws{
        let ref=PersonalCover.reference(Data([0xff,0xd8,0xff,0xd9]))
        var library=LibrarySnapshot(raw:.object(["playlists":.array([.object(["id":.string("p"),"name":.string("P"),"tracks":.array([.string("song")]),"mix":.object(["enabled":.bool(true)]),"custom":.string("keep")])])]))
        library.apply(.init(.playlistCover,target:"p",text:ref))
        XCTAssertEqual(library.playlists.first?.cover,ref)
        library.apply(.init(.playlistCover,target:"p",text:"https://invalid.example/image"))
        XCTAssertEqual(library.playlists.first?.cover,ref)
        library.apply(.init(.playlistCover,target:"p"))
        XCTAssertNil(library.playlists.first?.cover)
        XCTAssertEqual(library.playlists.first?.trackIDs,["song"])
        XCTAssertEqual(library.playlists.first?.raw["custom"].string,"keep")
        XCTAssertEqual(library.playlists.first?.raw["mix"]["enabled"].bool,true)
    }
    func testNativeCenterCropJPEGBounded()throws{
        let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
        defer{try? FileManager.default.removeItem(at:file)}
        let ctx=try XCTUnwrap(CGContext(data:nil,width:640,height:320,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.setFillColor(CGColor(red:1,green:0,blue:0,alpha:1));ctx.fill(CGRect(x:0,y:0,width:640,height:320))
        let target=try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL,"public.png" as CFString,1,nil))
        CGImageDestinationAddImage(target,try XCTUnwrap(ctx.makeImage()),nil);XCTAssertTrue(CGImageDestinationFinalize(target))
        let bytes=try PersonalCover.prepare(file)
        XCTAssertTrue(PersonalCover.validJPEG(bytes))
        let image=try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData,nil))
        let crop=try XCTUnwrap(CGImageSourceCreateImageAtIndex(image,0,nil))
        XCTAssertEqual(crop.width,crop.height);XCTAssertEqual(crop.width,480)
    }
}
