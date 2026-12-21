import Foundation
import XCTest
@testable import NoiseCore

final class CatalogMaintenanceTests:XCTestCase {
    func testOnlyOwnerOrScopedModeratorCanDelete() {
        XCTAssertFalse(CatalogPrivileges(.object(["role":.string("collaborator"),"permissions":.array([.string("delete_tracks")])])).deleteTracks)
        XCTAssertTrue(CatalogPrivileges(.object(["role":.string("moderator"),"permissions":.array([.string("delete_tracks")])])).deleteTracks)
        XCTAssertTrue(CatalogPrivileges(.object(["admin":.bool(true)])).deleteTracks)
    }
    func testMetadataBodyUsesExistingContract() {
        let song=Track(id:UUID().uuidString,title:"Song",artist:"Artist",album:"Album",duration:120)
        var edit=CatalogMetadataEdit(song)
        XCTAssertEqual(edit.request?["artists"].array,[.string("Artist")])
        XCTAssertEqual(edit.request?["discNumber"].number,1)
        XCTAssertNil(edit.request?["title"].string)
        edit.artists=[]
        XCTAssertNil(edit.request)
        edit.artists=["Artist"]
        edit.discNumber=0
        XCTAssertNil(edit.request)
    }
    func testAlbumPatchAndVerifiedOrderRejectAmbiguity()throws{
        var song=Track(id:UUID().uuidString,title:"Song",artist:"AC/DC",album:"Album",duration:120)
        song.artists=["AC/DC"];song.albumArtist="AC/DC"
        let key="music/covers/shared/"+String(repeating:"a",count:64)+".jpg"
        XCTAssertEqual(CatalogMaintenancePlan.albumPatch(song,name:"New",coverKey:key)?["albumEdit"]["fromAlbum"].string,"Album")
        XCTAssertNil(CatalogMaintenancePlan.albumPatch(song,name:nil,coverKey:"music/covers/unknown.jpg"))
        let track:JSONValue = .object(["title":.string("Song"),"artists":.array([.string("AC/DC")]),"length":.number(120000),"position":.number(4)])
        let raw:JSONValue = .object(["id":.string("1"),"title":.string("Album"),"artists":.array([.string("AC/DC")]),"media":.array([.object(["position":.number(2),"tracks":.array([track])])])])
        let release=try XCTUnwrap(AlbumRelease(raw,source:"deezer"))
        XCTAssertEqual(release.match([song]).first?.edit.trackNumber,4)
        XCTAssertEqual(release.match([song]).first?.edit.discNumber,2)
        XCTAssertNil(release.match([song]).first?.edit.request?["album"].string)
        var unrelated=song;unrelated.duration=180
        XCTAssertTrue(release.match([unrelated]).isEmpty)
        let duplicate=Track(id:UUID().uuidString,title:song.title,artist:song.artist,album:song.album,duration:song.duration)
        var second=duplicate;second.artists=["AC/DC"]
        XCTAssertTrue(release.match([song,second]).isEmpty)
    }
}
