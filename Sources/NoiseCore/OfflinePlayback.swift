import Foundation

public extension PlaybackSnapshot {
    /// Preserve the occurrence of a repeated track, not just its identifier.
    func available(in ids: Set<String>) -> PlaybackSnapshot? {
        guard trackIDs.indices.contains(index) else { return nil }
        let retained = trackIDs.indices.filter { ids.contains(trackIDs[$0]) }
        guard let last = retained.last else { return nil }
        let chosen = retained.first(where: { $0 >= index }) ?? last
        var result = self
        result.trackIDs = retained.map { trackIDs[$0] }
        result.index = retained.firstIndex(of: chosen) ?? 0
        if chosen != index {
            result.position = 0
            result.autoplayAnchorID = trackIDs[chosen]
        }
        result.automaticIDs = automaticIDs?.intersection(ids)
        return result
    }
}

public enum LocalLyrics {
    public static func read(beside audio: URL) -> LyricsDocument? {
        guard audio.isFileURL else { return nil }
        for ext in ["lrc","LRC"] {
            let file = audio.deletingPathExtension().appendingPathExtension(ext)
            guard let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, (1...524288).contains(size),
                  let data = try? Data(contentsOf:file), let text = String(data:data,encoding:.utf8) else { continue }
            let lines = LyricsDocument.parse(text)
            if !lines.isEmpty { return LyricsDocument(lines:lines) }
            if !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return LyricsDocument(plain:text) }
        }
        return nil
    }
}
