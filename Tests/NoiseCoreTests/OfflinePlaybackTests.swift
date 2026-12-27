import XCTest
@testable import NoiseCore

final class OfflinePlaybackTests: XCTestCase {
    func testRestoreRespectsOccurrenceAndPosition() {
        let saved = PlaybackSnapshot(trackIDs:["a","b","a","c"],index:2,position:19,shuffle:false,repeatMode:"off",volume:0.8)
        XCTAssertEqual(saved.available(in:["a"])?.index,1)
        XCTAssertEqual(saved.available(in:["a"])?.position,19)
        XCTAssertEqual(saved.available(in:["b","c"])?.index,1)
        XCTAssertEqual(saved.available(in:["b","c"])?.position,0)
        XCTAssertEqual(saved.available(in:["b"])?.index,0)
        XCTAssertEqual(saved.resuming(in:["b","c"])?.trackIDs,saved.trackIDs)
        XCTAssertEqual(saved.resuming(in:["b","c"])?.index,3)
        XCTAssertEqual(saved.resuming(in:["a"])?.position,19)
        XCTAssertNil(saved.available(in:[]))
    }
    func testLocalLyrics() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let audio=dir.appendingPathComponent("song.mp3")
        XCTAssertNil(LocalLyrics.read(beside:audio))
        try Data("[00:02.30]Hola".utf8).write(to:dir.appendingPathComponent("song.lrc"))
        let doc=try XCTUnwrap(LocalLyrics.read(beside:audio))
        XCTAssertEqual(doc.lines.first?.text,"Hola")
        XCTAssertEqual(doc.lines.first?.time,2.3)
    }
    func testLocalEnhancedLyricsPreserveProviderWordTimings() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        let audio=dir.appendingPathComponent("demo.mp3")
        try Data("[00:01.00]<00:01.00>Red <00:01.50>blue<00:02.00>".utf8).write(to:audio.deletingPathExtension().appendingPathExtension("lrc"))
        let doc=try XCTUnwrap(LocalLyrics.read(beside:audio))
        XCTAssertTrue(doc.hasWords)
        XCTAssertEqual(doc.lines.first?.words?.last?.start,1.5)
        XCTAssertEqual(doc.lines.first?.words?.last?.end,2)
    }
}
