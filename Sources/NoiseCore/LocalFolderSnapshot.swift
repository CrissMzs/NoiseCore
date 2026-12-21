import Foundation

/// Only the user's explicitly selected folder and its metadata are retained.
/// Media remains in place; nothing is uploaded or copied into the audio cache.
public struct LocalFolderSnapshot: Codable, Sendable {
    public let path: String
    public let tracks: [Track]
    public init(path: String, tracks: [Track]) {
        self.path = path
        self.tracks = tracks
    }
    public func availableTracks() -> [Track] {
        let directory = URL(fileURLWithPath: path).standardizedFileURL.path
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        return tracks.filter { track in
            guard !Task.isCancelled, let localPath = track.localPath else { return false }
            let url = URL(fileURLWithPath: localPath).standardizedFileURL
            guard url.path.hasPrefix(prefix),
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true else { return false }
            return true
        }
    }
}
