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
    func testTelegramBatchCompletesAlbumsByDistinctSlotsAndPlaylistsByFinished() {
        func row(_ id:Int,_ text:String)->JSONValue {
            .object(["id":.number(Double(id)),"content":.object(["caption":.object(["text":.string(text)])])])
        }
        let rows=[row(1,"Album: Example\nTotal tracks: 3"),row(2,"Track 1/3"),row(3,"Track 1/3"),row(4,"Track 2/3 - Track not found"),row(5,"Track 3/3")]
        let evidence=TelegramBatchEvidence(rows:rows,audioIDs:[2,3,5],expected:nil,finished:false)
        XCTAssertEqual(evidence.expected,3)
        XCTAssertEqual(evidence.received,2)
        XCTAssertEqual(evidence.missing,1)
        XCTAssertTrue(evidence.complete(playlist:false))
        XCTAssertFalse(evidence.complete(playlist:true))
        let completed=TelegramBatchEvidence(rows:rows+[row(6,"Finished")],audioIDs:[2,3,5],expected:nil,finished:false)
        XCTAssertTrue(completed.complete(playlist:true))
        XCTAssertTrue(TelegramBatchEvidence.autoButton("Get All"))
        XCTAssertFalse(TelegramBatchEvidence.autoButton("Get All ZIP"))
    }
}
