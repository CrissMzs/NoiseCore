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
    private static let hexDigits=Array("0123456789abcdef".utf8)
    public static func digest(_ text: String) -> String {
        // Preserve the on-disk key exactly without 32 Foundation formatters
        // per hash (tens of thousands during large catalog checks).
        var bytes=[UInt8]()
        bytes.reserveCapacity(64)
        for byte in SHA256.hash(data:Data(text.utf8)){
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0f)])
        }
        return String(decoding:bytes,as:UTF8.self)
    }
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
    public func removeState(name:String)throws{
        let file=root.appendingPathComponent("state").appendingPathComponent(name+".json")
        if FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
    }
    static let extensions=["mp3","m4a","wav","flac","aiff","aac","caf","ogg","opus"]
    private func files(_ track:Track,source:String)->[URL]{
        let folder=root.appendingPathComponent("audio")
        let base=Self.digest(track.id+"|"+source)
        return Self.extensions.map{folder.appendingPathComponent(base).appendingPathExtension($0)}
    }
    public func audio(_ track:Track,source:String)->URL?{
        files(track,source:source).first{file in
            guard let values=try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])else{return false}
            return values.isRegularFile==true && (values.fileSize ?? 0)>0
        }
    }
    public func audio(_ track: Track) -> URL? {
        // Prefer any completed local variant to remote playback, including
        // 96/48 kbps downloads created by the updated quality selector.
        let sources=([track.source].compactMap{$0}+track.sources.sorted{$0.key>$1.key}.map(\.value))
        var seen=Set<String>()
        for source in sources where seen.insert(source).inserted{
            if let file=audio(track,source:source){return file}
        }
        return nil
    }
    public func downloadedIDs(_ tracks:[Track])->Set<String>{
        let folder=root.appendingPathComponent("audio")
        let candidates=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey],options:[.skipsHiddenFiles])) ?? []
        let hashes=Set(candidates.compactMap{file -> String? in
            guard Self.extensions.contains(file.pathExtension),
                  let info=try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
                  info.isRegularFile==true,(info.fileSize ?? 0)>0 else{return nil}
            return file.deletingPathExtension().lastPathComponent
        })
        guard !hashes.isEmpty else{return []}
        return Set(tracks.lazy.filter{track in track.sources.values.contains{hashes.contains(Self.digest(track.id+"|"+$0))}}.map(\.id))
    }
    public func removeAudio(_ track:Track) throws {
        for source in Set(track.sources.values){for file in files(track,source:source) where FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}}
    }
    public func removeAudio(_ track:Track,source:String)throws{
        for file in files(track,source:source) where FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
    }
    public func download(_ track:Track,url:URL,source:String?=nil,progress:(@Sendable (Double?)->Void)?=nil,maxBytes:Int64?=nil,background:Bool=false) async throws -> URL {
        guard let source=source ?? track.source else{throw NoiseError.missingAudio}
        if let cached=audio(track,source:source){return cached}
        let settings=URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest=90;settings.timeoutIntervalForResource=3600
        if background{settings.networkServiceType = .background;settings.httpMaximumConnectionsPerHost=1}
        let delegate=OfflineTransferDelegate(progress:progress,maxBytes:maxBytes)
        let session=URLSession(configuration:settings,delegate:delegate,delegateQueue:nil)
        defer{session.finishTasksAndInvalidate()}
        let (file,response)=try await session.download(from:url)
        defer{try? FileManager.default.removeItem(at:file)}
        try Task.checkCancellation()
        guard let h=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
        guard h.statusCode==200 else{throw NoiseError.remote(h.statusCode)}
        let mime=h.mimeType?.lowercased() ?? ""
        guard (mime.hasPrefix("audio/") || mime=="application/octet-stream"),
            (try file.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? 0 > 0 else{throw NoiseError.invalidFile}
        if let maxBytes,Int64((try file.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? 0)>maxBytes{throw NoiseError.invalidFile}
        let ext=URL(fileURLWithPath:source).pathExtension.lowercased()
        let sanitized=Self.extensions.contains(ext) ? ext:"mp3"
        let target=try directory("audio").appendingPathComponent(Self.digest(track.id+"|"+source)).appendingPathExtension(sanitized)
        // A file appears only after a complete transfer.
        if !FileManager.default.fileExists(atPath:target.path){
            do{try FileManager.default.moveItem(at:file,to:target)}
            catch{if !FileManager.default.fileExists(atPath:target.path){throw error}}
        }
        progress?(1)
        return target
    }
    /// Only call on the separate, expendable playback cache. Never prune
    /// the permanent downloads directory. Retain the active PCM files.
    public func trimAudioCache(to maximum:Int64,protect:Set<URL>)throws->Bool{
        let folder=root.appendingPathComponent("audio")
        guard FileManager.default.fileExists(atPath:folder.path) else{return true}
        let keys:Set<URLResourceKey>=[.fileSizeKey,.isRegularFileKey,.contentModificationDateKey]
        let entries=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles]).compactMap{file -> (URL,Int64,Date)? in
            guard let values=try? file.resourceValues(forKeys:keys),values.isRegularFile==true else{return nil}
            return (file,Int64(values.fileSize ?? 0),values.contentModificationDate ?? .distantPast)
        }.sorted{$0.2<$1.2}
        var total=entries.reduce(Int64(0)){$0+$1.1}
        let protected=Set(protect.map{$0.standardizedFileURL})
        for (file,size,_) in entries where total>max(0,maximum) && !protected.contains(file.standardizedFileURL){
            try FileManager.default.removeItem(at:file);total-=size
        }
        return total<=max(0,maximum)
    }
    /// Maintain the expendable playback window by exact file identity, not by
    /// modification date. Only this separate directory can be pruned. Keep an
    /// already available local variant even if the requested quality changed.
    /// Return the track IDs actually retained, never permanent download IDs.
    public func retainPlaybackAudio(_ tracks:[Track],quality:AudioQuality,protect:Set<URL>)throws->Set<String>{
        guard root.lastPathComponent=="playback-cache" else{throw NoiseError.invalidConfiguration("La ventana solo se aplica a la caché de reproducción.")}
        try Task.checkCancellation()
        let folder=root.appendingPathComponent("audio",isDirectory:true)
        guard FileManager.default.fileExists(atPath:folder.path) else{return []}
        let entries=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles])
        let files=Set(entries.filter{file in
            guard Self.extensions.contains(file.pathExtension.lowercased()),
                  let info=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])else{return false}
            return info.isRegularFile==true && info.isSymbolicLink != true
        }.map{ $0.standardizedFileURL })
        var keep=Set(protect.map{$0.standardizedFileURL}),ids=Set<String>()
        for track in tracks{
            try Task.checkCancellation()
            let preferred=quality.source(for:track).flatMap{audio(track,source:$0)} ?? audio(track)
            if let file=preferred,files.contains(file.standardizedFileURL){keep.insert(file.standardizedFileURL);ids.insert(track.id)}
        }
        for file in files where !keep.contains(file){
            try Task.checkCancellation()
            if FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
        }
        return ids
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


// Transfer progress is based on received bytes; unknown totals stay
// indeterminate. Throttle the delegate so the main actor isn't flooded.
private final class OfflineTransferDelegate:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    private let progress:(@Sendable (Double?)->Void)?
    private var lastReport=Date.distantPast
    private let maxBytes:Int64?
    init(progress:(@Sendable (Double?)->Void)?,maxBytes:Int64?){self.progress=progress;self.maxBytes=maxBytes}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL){}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64){
        if let maxBytes,totalBytesWritten>maxBytes || totalBytesExpectedToWrite>maxBytes{downloadTask.cancel();return}
        let now=Date();guard now.timeIntervalSince(lastReport)>=0.3 else{return};lastReport=now
        progress?(totalBytesExpectedToWrite>0 ? min(1,Double(totalBytesWritten)/Double(totalBytesExpectedToWrite)):nil)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
