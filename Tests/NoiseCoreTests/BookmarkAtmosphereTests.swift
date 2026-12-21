import XCTest
@testable import NoiseCore

final class BookmarkAtmosphereTests:XCTestCase {
    func testBookmarkCASPreservesOtherLibraryFieldsAndReplaysByID() {
        let track="11111111-1111-4111-8111-111111111111"
        let bookmark=MusicBookmark(id:"b",track:track,time:32.123,label:"  Intro ",created:1234)
        var snapshot=LibrarySnapshot(raw:.object(["playlists":.array([]),"favorites":.array([.string(track)]),"history":.number(21)]))
        let operation=LibraryOperation(.addBookmark,target:"b",bookmark:bookmark)
        snapshot.apply(operation);snapshot.apply(operation)
        XCTAssertEqual(snapshot.bookmarks,[bookmark])
        XCTAssertEqual(snapshot.bookmarks.first?.time,32.12)
        XCTAssertEqual(snapshot.raw["history"],.number(21))
        XCTAssertEqual(snapshot.payload["bookmarks"],.null)
        XCTAssertEqual(snapshot.payload(includingBookmarks:true)["bookmarks"].array?.count,1)
        snapshot.apply(LibraryOperation(.renameBookmark,target:"b",text:"Coro"))
        XCTAssertEqual(snapshot.bookmarks.first?.label,"Coro")
        snapshot.apply(LibraryOperation(.removeBookmark,target:"b"))
        XCTAssertTrue(snapshot.bookmarks.isEmpty)
        XCTAssertEqual(snapshot.payload(includingBookmarks:true)["bookmarks"],.array([]))
    }
    func testBookmarkReferenceRoundTrip() throws {
        let base=try XCTUnwrap(URL(string:"https://example.com/sonora/"))
        let track="11111111-1111-4111-8111-111111111111"
        let bookmark=MusicBookmark(track:track,time:32.12)
        let url=try XCTUnwrap(bookmark.referenceURL(base:base))
        let ref=try XCTUnwrap(MusicReference(url.absoluteString,base:base))
        XCTAssertEqual(ref.reference,.song(track))
        XCTAssertEqual(ref.position,32.12)
        XCTAssertNil(MusicReference("https://example.org/sonora/?noise-link=T-"+track,base:base))
    }
    func testAtmosphereInterpolatesAndCelestialsAreOpposed() {
        let midnight=MomentAtmosphere(minute:0),end=MomentAtmosphere(minute:1440)
        XCTAssertEqual(midnight.top,end.top)
        let noon=MomentAtmosphere(minute:720)
        XCTAssertEqual(noon.sunX+noon.moonX,1,accuracy:0.00001)
        XCTAssertEqual(noon.sunOpacity,1)
        XCTAssertEqual(noon.stars,0)
        XCTAssertEqual(midnight.stars,1)
        XCTAssertNotEqual(MomentAtmosphere(minute:359).top,MomentAtmosphere(minute:360).top)
    }
}
