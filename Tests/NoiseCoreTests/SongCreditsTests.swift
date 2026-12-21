import XCTest
@testable import NoiseCore
final class SongCreditsTests:XCTestCase {
    func testRoleMappingAndISRC() {
        var song=Track(id:"a",title:"Noche",artist:"Luz",album:"Sol",duration:180)
        var meta=TrackAudioMetadata()
        meta.merge(.object(["isrc":.string("ES100"),"composer":.string("Ana")]))
        song.audioMetadata=meta
        let row:JSONValue = .object(["title":.string("Noche"),"artist":.object(["name":.string("Luz")]),
           "album":.object(["title":.string("Sol")]),"isrc":.string("es100"),
           "credits":.array([.object(["name":.string("Max"),"roles":.array([.string("Mixing Engineer"),.string("Producer")])])])])
        XCTAssertTrue(SongCredits.matches(row,track:song))
        let credits=SongCredits(track:song,remote:row)
        XCTAssertEqual(credits[.composers],["Ana"])
        XCTAssertEqual(credits[.engineers],["Max"])
        XCTAssertEqual(credits[.producers],["Max"])
        meta.merge(.object(["isrc":.string("ES200")]))
        song.audioMetadata=meta
        XCTAssertFalse(SongCredits.matches(row,track:song))
        song.audioMetadata=nil
        song.album="Luna"
        XCTAssertFalse(SongCredits.matches(row,track:song))
    }
}
