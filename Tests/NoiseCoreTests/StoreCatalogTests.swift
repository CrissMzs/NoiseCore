import XCTest
@testable import NoiseCore
final class StoreCatalogTests:XCTestCase{
    private var raw:JSONValue{.object(["id":.number(123),"title":.string("Canción"),"artist":.object(["name":.string("Beyoncé"),"id":.number(456)]),"album":.object(["title":.string("Álbum"),"id":.number(789)]),"preview":.string("https://cdn-preview.dzcdn.net/stream.mp3"),"duration":.number(200)])}
    func testPreviewDomainAndCatalogMatch()throws{
        let item=try XCTUnwrap(StoreItem(raw,kind:.track))
        XCTAssertEqual(item.id,"d123");XCTAssertNotNil(item.preview);XCTAssertEqual(item.albumID,"d789")
        XCTAssertNil(StoreItem.publicMedia("https://dzcdn.net.evil.example/a.mp3"));XCTAssertNil(StoreItem.publicMedia("http://dzcdn.net/a.mp3"));XCTAssertNil(StoreItem.publicMedia("https://user@dzcdn.net/a.mp3"))
        let a=Track(id:"a",title:"Cancion",artist:"Beyonce",album:"Otro",duration:190)
        let b=Track(id:"b",title:"Canción",artist:"Beyoncé",album:"Álbum",duration:200)
        XCTAssertEqual(StoreMatchIndex(catalog:[a,b]).match(item)?.id,"b")
    }
    func testPaginationCountsInvalidRows()throws{
        let page=try StorePageResult(raw:.object(["data":.array([raw,.object([:])]),"next":.string("next")]),kind:.track)
        XCTAssertEqual(page.items.count,1);XCTAssertEqual(page.advance,2);XCTAssertTrue(page.hasNext)
        XCTAssertThrowsError(try StorePageResult(raw:.object(["data":.array([]),"next":.string("next")]),kind:.track))
    }
}
