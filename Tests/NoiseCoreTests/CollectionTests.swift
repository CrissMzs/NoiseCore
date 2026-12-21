import XCTest
@testable import NoiseCore
final class CollectionTests:XCTestCase {
    func testTilesPreserveFirstOccurrence() {
        let rows=["a","a","b","c","d","e"].enumerated().map { i,key -> Track in
            var track=Track(id:String(i),title:"Song",artist:"Name",duration:1)
            track.coverKey=key
            return track
        }
        XCTAssertEqual(CollectionArtwork.tiles(rows).map(\.id),["0","2","3","4"])
    }
    func testSeparateStorageCategories() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=OfflineStore(root:root)
        _=try store.cacheArtwork(Data([1,2,3]),key:"test")
        try store.write(true,name:"flag")
        let report=try await StorageReport.measure(store)
        XCTAssertEqual(report.artwork,3)
        XCTAssertEqual(report.total,report.artwork+report.state)
        XCTAssertGreaterThan(report.state,0)
    }
}
