import XCTest
import Foundation
@testable import NoiseCore

final class LocalFolderSnapshotTests: XCTestCase {
    func testSnapshotRestoresOnlyExistingLocalFilesInsideFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("music")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let valid = folder.appendingPathComponent("one.mp3")
        let missing = folder.appendingPathComponent("missing.mp3")
        let outside = root.appendingPathComponent("outside.mp3")
        try Data([1]).write(to: valid)
        try Data([2]).write(to: outside)
        let tracks = [valid, missing, outside].enumerated().map { i, url in
            Track(id: "\(i)", title: "Song", artist: "Artist", duration: 20, localPath: url.path)
        }
        let store = OfflineStore(root: root.appendingPathComponent("state-test"))
        try store.write(LocalFolderSnapshot(path: folder.path, tracks: tracks), name: "local-folder")
        let restored = try XCTUnwrap(store.read(LocalFolderSnapshot.self, name: "local-folder"))
        XCTAssertEqual(restored.availableTracks().map(\.id), ["0"])
        try store.removeState(name: "local-folder")
        XCTAssertNil(try store.read(LocalFolderSnapshot.self, name: "local-folder"))
    }
}
