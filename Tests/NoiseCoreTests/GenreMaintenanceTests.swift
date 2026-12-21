import Foundation
import XCTest
@testable import NoiseCore

final class GenreMaintenanceTests: XCTestCase {
    func testMatchingRequiresUniqueTitleArtistAndDuration() throws {
        let track=Track(id:UUID().uuidString,title:"Song",artist:"Artist",album:"Album",duration:120)
        let group=try XCTUnwrap(GenreGroup.groups([track]).first)
        let raw:JSONValue = .object(["id":.string("123"),"title":.string("Song"),"artist":.string("Artist"),"duration":.number(120)])
        var album:[String:JSONValue]=["id":.string("42"),"title":.string("Album"),"artists":.array([.string("Artist")]),"genres":.array([.string("Rock"),.string("rock")]),"tracks":.array([raw])]
        let match=try XCTUnwrap(GenreMatch.deezer(group,album:.object(album))[track.id])
        XCTAssertEqual(match["genres"].array,[.string("Rock")])
        XCTAssertTrue(GenreMatch.valid(track.id,match))
        album["tracks"] = .array([raw,raw])
        XCTAssertTrue(GenreMatch.deezer(group,album:.object(album)).isEmpty)
        album["tracks"] = .array([raw])
        album["artists"] = .array([.string("Another artist")])
        XCTAssertTrue(GenreMatch.deezer(group,album:.object(album)).isEmpty)
    }
}
