import Foundation

public enum CollectionArtwork {
    public static func tiles(_ tracks:[Track]) -> [Track] {
        var keys=Set<String>()
        var chosen=[Track]()
        for track in tracks {
            guard track.coverKey != nil || track.cover != nil else {continue}
            guard keys.insert(track.coverKey ?? track.albumKey).inserted else {continue}
            chosen.append(track)
            if chosen.count==4 {break}
        }
        return chosen
    }
}

public struct StorageReport:Sendable {
    public let audio, artwork, animation, playback, state, imports, karaoke, lyricsCache:Int64
    public var total:Int64 {audio+artwork+animation+playback+state+imports+karaoke+lyricsCache}
    public static func measure(_ store:OfflineStore) async throws -> StorageReport {
        func bytes(_ name:String) throws -> Int64 {
            let dir=store.root.appendingPathComponent(name)
            let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
            guard let files=FileManager.default.enumerator(at:dir,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles]) else{return 0}
            var sum:Int64=0
            for case let url as URL in files {
                try Task.checkCancellation()
                guard let info=try? url.resourceValues(forKeys:keys), info.isRegularFile==true,info.isSymbolicLink != true else{continue}
                sum += Int64(info.fileSize ?? 0)
            }
            return sum
        }
        return try StorageReport(audio:bytes("audio")+bytes("partial"),artwork:bytes("artwork"),animation:bytes("motion-artwork"),playback:bytes("playback-cache"),state:bytes("state"),imports:bytes("imports")+bytes("telegram"),karaoke:bytes("karaoke")+bytes("karaoke-relay")+bytes("karaoke-source"),lyricsCache:bytes("lyric-cache"))
    }
}
