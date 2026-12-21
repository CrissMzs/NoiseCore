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
}
