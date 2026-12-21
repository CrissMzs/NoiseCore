import XCTest
@testable import NoiseCore

final class SpotifyTests: XCTestCase {
    func testMissingStateAndWrongRedirectRejected() throws {
        let login = try SpotifyLogin(client:String(repeating:"a",count:32))
        let fields = URLComponents(url:login.url,resolvingAgainstBaseURL:false)?.queryItems
        let state = try XCTUnwrap(fields?.first { $0.name == "state" }?.value)
        XCTAssertThrowsError(try login.code(from:URL(string:SpotifyLogin.callback + "?code=x")!))
        XCTAssertThrowsError(try login.code(from:URL(string:"https://example.org/?state=" + state + "&code=x")!))
        XCTAssertEqual(try login.code(from:URL(string:SpotifyLogin.callback + "?state=" + state + "&code=x")!),"x")
    }
    func testPagesPreserveOffsetWithMissingTracks() throws {
        let row: JSONValue = .object(["id":.string("1234567890123456789012"),"name":.string("Sol"),"duration_ms":.number(31250)])
        let page = try StorePageResult(spotify:.object(["items":.array([.null,.object(["item":row]),.object(["track":row])]),"next":.string("next")]),kind:.track)
        XCTAssertEqual(page.advance,3)
        XCTAssertEqual(page.items.map(\.duration),[31.25,31.25])
        XCTAssertTrue(page.hasNext)
    }
    func testSplitAndOrder() {
        let ids = (0..<2001).map { String($0) }
        let parts = ImportBatch.split(ids + ids)
        XCTAssertEqual(parts.map(\.count),[999,999,3])
        XCTAssertEqual(parts.flatMap{$0},ids)
    }
}
