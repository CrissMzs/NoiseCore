import XCTest
@testable import NoiseCore
final class ArtistLibraryTests:XCTestCase{
    func testAlbumsByOwnerAndYear(){
        var first=Track(id:"first",title:"Song",artist:"Artist",album:"Old",duration:5)
        first.year=2020;first.albumArtist="Artist"
        var second=Track(id:"second",title:"Song",artist:"Artist",album:"New",duration:5)
        second.year=2024;second.albumArtist="Artist"
        var featured=Track(id:"feature",title:"Feature",artist:"Another",album:"Their Album",duration:5)
        featured.artists=["Another","Artist"];featured.albumArtist="Another";featured.year=2026
        let result=ArtistLibrary.split([first,featured,second],artist:"Artist")
        XCTAssertEqual(result.own.map(\.title),["New","Old"])
        XCTAssertEqual(result.appears.map(\.title),["Their Album"])
        XCTAssertEqual(ArtistLibrary.highlights([first,second,featured],stats:[],recent:["second"]).shown.first?.id,"second")
    }
    func testSearchTermNormalizationAndBound(){
        var history=SearchHistory()
        history.remember("  Beyoncé ");history.remember("Beyonce")
        XCTAssertEqual(history.terms,["Beyonce"])
        for index in 0..<25{history.remember("artist\(index)")}
        XCTAssertEqual(history.terms.count,20)
        history.remove();XCTAssertTrue(history.terms.isEmpty)
    }
}
