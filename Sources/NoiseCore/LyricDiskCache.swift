import Foundation

/// Opportunistic lyrics are separate from explicit downloads. Writes are
/// serialized, bounded and scoped to the active account's local store.
public actor LyricDiskCache {
    public static let shared=LyricDiskCache()
    private let maxBytes:Int
    private let maxEntries:Int
    private static let documentLimit=512*1024
    public init(maxBytes:Int=24*1024*1024,maxEntries:Int=1500) {
        self.maxBytes=max(0,maxBytes);self.maxEntries=max(0,maxEntries)
    }
    private static func folder(_ disk:OfflineStore,_ id:String)->URL {
        disk.root.appendingPathComponent("lyric-cache",isDirectory:true).appendingPathComponent(OfflineStore.digest(id),isDirectory:true)
    }
    private static func file(_ disk:OfflineStore,_ id:String,_ variant:String)->URL {
        folder(disk,id).appendingPathComponent(OfflineStore.digest(variant)+".json")
    }
    public nonisolated static func read(_ disk:OfflineStore,trackID:String,variant:String)->LyricsDocument? {
        let url=file(disk,trackID,variant)
        guard let info=try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,(1...documentLimit).contains(size),
              let bytes=try? Data(contentsOf:url),let decoded=try? JSONDecoder().decode(LyricsDocument.self,from:bytes) else { return nil }
        return decoded
    }
    public func write(_ document:LyricsDocument,disk:OfflineStore,trackID:String,variant:String) throws {
        guard document.hasText || document.instrumental else { return }
        let bytes=try JSONEncoder().encode(document)
        guard bytes.count<=Self.documentLimit,bytes.count<=maxBytes,maxEntries>0 else { return }
        let directory=Self.folder(disk,trackID),url=Self.file(disk,trackID,variant)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try bytes.write(to:url,options:.atomic)
        prune(disk)
    }
    public func remove(_ disk:OfflineStore,trackID:String) throws {
        let directory=Self.folder(disk,trackID)
        if FileManager.default.fileExists(atPath:directory.path) { try FileManager.default.removeItem(at:directory) }
    }
    private func prune(_ disk:OfflineStore) {
        let root=disk.root.appendingPathComponent("lyric-cache")
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        guard let files=FileManager.default.enumerator(at:root,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles]) else { return }
        var list:[(URL,Int,Date)]=[]
        var total=0
        for case let url as URL in files {
            guard url.pathExtension=="json",let info=try? url.resourceValues(forKeys:keys),
                  info.isRegularFile==true,info.isSymbolicLink != true else { continue }
            let count=info.fileSize ?? 0
            list.append((url,count,info.contentModificationDate ?? .distantPast));total+=count
        }
        var count=list.count
        for (url,size,_) in list.sorted(by:{$0.2<$1.2}) {
            guard count>maxEntries || total>maxBytes else { break }
            do {
                try FileManager.default.removeItem(at:url)
                total-=size;count-=1
                let parent=url.deletingLastPathComponent()
                if (try? FileManager.default.contentsOfDirectory(atPath:parent.path).isEmpty)==true { try? FileManager.default.removeItem(at:parent) }
            } catch { continue }
        }
    }
}
