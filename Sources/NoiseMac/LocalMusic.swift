import AppKit
import AVFoundation
import UniformTypeIdentifiers
import NoiseCore

enum LocalMusic {
    @MainActor static func chooseFolder() -> URL? {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.prompt = "Elegir carpeta"
        return panel.runModal() == .OK ? panel.url : nil
    }
    private static func files(in directory: URL) -> [URL] {
        let allowed = Set(["mp3","m4a","aac","wav","flac","aif","aiff","caf","mp4"])
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            if Task.isCancelled { return [] }
            guard allowed.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            files.append(url)
        }
        return files
    }
    static func scan(_ directory: URL,store: OfflineStore) async -> [Track] {
        let files = files(in: directory)
        var tracks: [Track] = []
        for url in files {
            if Task.isCancelled { return [] }
            let asset = AVURLAsset(url: url)
            guard (try? await asset.load(.isPlayable)) == true else { continue }
            let duration = (try? await asset.load(.duration))?.seconds ?? 0
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            func string(_ identifier: AVMetadataIdentifier) async -> String? {
                guard let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first else { return nil }
                return try? await item.load(.stringValue)
            }
            let title = await string(.commonIdentifierTitle) ?? url.deletingPathExtension().lastPathComponent
            let artist = await string(.commonIdentifierArtist) ?? "Desconocido"
            let album = await string(.commonIdentifierAlbumName)
            var track = Track(id: "local-" + OfflineStore.digest(url.path), title: title, artist: artist, album: album, duration: duration, localPath: url.path)
            if let image = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first,
               let bytes = try? await image.load(.dataValue), bytes.count <= 4 * 1024 * 1024, NSImage(data: bytes) != nil {
                let key="local-cover:"+OfflineStore.digest(bytes.base64EncodedString())
                if (try? store.cacheArtwork(bytes,key:key)) != nil{track.coverKey=key}
            }
            tracks.append(track)
        }
        return tracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}
