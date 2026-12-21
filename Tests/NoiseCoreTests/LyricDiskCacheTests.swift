import Foundation
import XCTest
@testable import NoiseCore

final class LyricDiskCacheTests:XCTestCase {
    func testDiskCacheSurvivesReopeningAndIsScoped() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let first=OfflineStore(root:root.appendingPathComponent("first"))
        let second=OfflineStore(root:root.appendingPathComponent("second"))
        let cache=LyricDiskCache(maxBytes:10000,maxEntries:3)
        let doc=LyricsDocument(plain:"Prueba local")
        try await cache.write(doc,disk:first,trackID:"a",variant:"auto")
        XCTAssertEqual(LyricDiskCache.read(first,trackID:"a",variant:"auto"),doc)
        XCTAssertNil(LyricDiskCache.read(second,trackID:"a",variant:"auto"))
        XCTAssertFalse(FileManager.default.fileExists(atPath:first.root.appendingPathComponent("state").path))
        try await cache.remove(first,trackID:"a")
        XCTAssertNil(LyricDiskCache.read(first,trackID:"a",variant:"auto"))
    }
    func testCacheCountsAndByteLimit() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let disk=OfflineStore(root:root)
        let cache=LyricDiskCache(maxBytes:10000,maxEntries:2)
        let doc=LyricsDocument(plain:"Prueba")
        for id in ["a","b","c"] { try await cache.write(doc,disk:disk,trackID:id,variant:"v") }
        XCTAssertEqual(["a","b","c"].filter{LyricDiskCache.read(disk,trackID:$0,variant:"v") != nil}.count,2)
        let report=try await StorageReport.measure(disk)
        XCTAssertGreaterThan(report.lyricsCache,0)
        XCTAssertEqual(report.total,report.lyricsCache)
    }
}
