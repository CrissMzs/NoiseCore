import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct OfflineStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }
    public static func scoped(root: URL, deployment: Deployment, userID: String) -> OfflineStore {
        OfflineStore(root: root.appendingPathComponent(digest(deployment.supabaseUrl + "|" + deployment.workerUrl + "|" + userID), isDirectory: true))
    }
    public static func digest(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func directory(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }
    public func read<T: Decodable>(_ type: T.Type, name: String) throws -> T? {
        let file = root.appendingPathComponent("state").appendingPathComponent(name + ".json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: file))
    }
    public func write<T: Encodable>(_ value: T, name: String) throws {
        let file = try directory("state").appendingPathComponent(name + ".json")
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
    public func audio(_ track: Track) -> URL? {
        let folder = root.appendingPathComponent("audio")
        let base = Self.digest(track.id + "|" + (track.source ?? ""))
        for ext in ["mp3", "m4a", "wav", "flac", "aiff", "aac", "caf", "ogg", "opus"] {
            let file = folder.appendingPathComponent(base).appendingPathExtension(ext)
            if let values = try? file.resourceValues(forKeys: [.fileSizeKey]), (values.fileSize ?? 0) > 0 { return file }
        }
        return nil
    }
    public func removeAudio(_ track: Track) throws { if let file = audio(track) { try FileManager.default.removeItem(at: file) } }
    public func download(_ track: Track, url: URL) async throws -> URL {
        if let cached = audio(track) { return cached }
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 90; settings.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let h = response as? HTTPURLResponse, h.statusCode == 200,
              (h.mimeType?.hasPrefix("audio/") == true || h.mimeType == "application/octet-stream"),
              (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0 > 0 else { throw NoiseError.invalidFile }
        let ext = URL(fileURLWithPath: track.source ?? "").pathExtension.lowercased()
        let sanitized = ["mp3", "m4a", "wav", "flac", "aiff", "aac", "caf", "ogg", "opus"].contains(ext) ? ext : "mp3"
        let target = try directory("audio").appendingPathComponent(Self.digest(track.id + "|" + (track.source ?? ""))).appendingPathExtension(sanitized)
        // A file appears in downloads only after a complete transfer.
        if !FileManager.default.fileExists(atPath: target.path) {
            do { try FileManager.default.moveItem(at: file, to: target) }
            catch { if !FileManager.default.fileExists(atPath: target.path) { throw error } }
        }
        return target
    }
    public func artwork(_ key: String) -> URL? {
        let file = root.appendingPathComponent("artwork").appendingPathComponent(Self.digest(key))
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
    public func cacheArtwork(_ data: Data, key: String) throws -> URL {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { throw NoiseError.invalidFile }
        let file = try directory("artwork").appendingPathComponent(Self.digest(key))
        try data.write(to: file, options: .atomic); return file
    }
}
