import XCTest
@testable import NoiseCore

final class PlaylistReorderTests:XCTestCase {
    func testMergeKeepsRemoteChanges() {
        XCTAssertEqual(PlaylistReorder.merge(current:["a","new","b","c"],desired:["c","a","b"]),["c","new","a","b"])
        XCTAssertEqual(PlaylistReorder.merge(current:["a","new","c"],desired:["c","b","a"]),["c","new","a"])
        XCTAssertEqual(PlaylistReorder.merge(current:["a","a","b"],desired:["b","a","a"]),["b","a","a"])
        XCTAssertEqual(PlaylistReorder.merge(current:["a","new","b"],desired:["b","a","b"]),["b","new","a"])
    }
    func testJournalReplaysOrderWithoutChangingMix() {
        var snapshot=LibrarySnapshot(raw:.object(["playlists":.array([.object(["id":.string("p"),"name":.string("Playlist"),"tracks":.array([.string("a"),.string("b")]),"mix":.object(["enabled":.bool(true)])])])]))
        snapshot.apply(LibraryOperation(.reorderTracks,target:"p",trackIDs:["b","a"]))
        XCTAssertEqual(snapshot.playlists.first?.trackIDs,["b","a"])
        XCTAssertEqual(snapshot.playlists.first?.raw["mix"]["enabled"].bool,true)
    }
}
