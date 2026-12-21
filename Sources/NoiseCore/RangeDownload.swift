import Foundation

struct AudioRange:Equatable {
    let first,last,total:Int64
    init?(_ header:String?,offset:Int64,bytes:Int64) {
        guard let header,header.lowercased().hasPrefix("bytes "),bytes>0 else{return nil}
        let parts=header.dropFirst(6).split(separator:"/",omittingEmptySubsequences:false)
        guard parts.count==2,let total=Int64(parts[1]),total>0 else{return nil}
        let limits=parts[0].split(separator:"-",omittingEmptySubsequences:false)
        guard limits.count==2,let first=Int64(limits[0]),let last=Int64(limits[1]),
              first>=0,first==offset,last>=first,last<total,last-first==bytes-1 else{return nil}
        self.first=first;self.last=last;self.total=total
    }
}
private struct PartialAudio:Codable {
    let tag:String
    let total:Int64
    static func strong(_ tag:String?)->Bool {
        guard let tag,tag.utf8.count>=2,tag.utf8.count<=512,tag.hasPrefix("\""),tag.hasSuffix("\"") else{return false}
        return tag.dropFirst().dropLast().utf8.allSatisfy{$0==33 || (35...126).contains($0)}
    }
}
extension OfflineStore {
    private func partial(_ track:Track,_ source:String)->URL {
        root.appendingPathComponent("partial").appendingPathComponent(Self.digest(track.id+"|"+source))
    }
    public func discardPartial(_ track:Track,source:String) {
        let file=partial(track,source)
        try? FileManager.default.removeItem(at:file)
        try? FileManager.default.removeItem(at:file.appendingPathExtension("json"))
    }
    /// Persist only complete verified chunks. Never persist the signed URL.
    public func resumeDownload(_ track:Track,url:URL,source:String,progress:@escaping @Sendable(Double?)->Void)async throws->URL {
        if let file=audio(track,source:source){discardPartial(track,source:source);return file}
        let file=partial(track,source),meta=file.appendingPathExtension("json")
        let fm=FileManager.default
        try fm.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var checkpoint=try? JSONDecoder().decode(PartialAudio.self,from:Data(contentsOf:meta))
        var offset=Int64((try? file.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
        if let saved=checkpoint,PartialAudio.strong(saved.tag),offset>0,offset<saved.total {
            progress(Double(offset)/Double(saved.total))
        }else{discardPartial(track,source:source);checkpoint=nil;offset=0}
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=90;config.timeoutIntervalForResource=3600
        let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer{session.finishTasksAndInvalidate()}
        while true {
            try Task.checkCancellation()
            let chunk:Int64=2*1024*1024
            guard offset<=Int64.max-chunk else{throw NoiseError.invalidFile}
            var request=URLRequest(url:url)
            request.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
            request.setValue("bytes=\(offset)-\(offset+chunk-1)",forHTTPHeaderField:"Range")
            if let saved=checkpoint{request.setValue(saved.tag,forHTTPHeaderField:"If-Range")}
            let (part,response)=try await session.download(for:request)
            defer{try? fm.removeItem(at:part)}
            try Task.checkCancellation()
            guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
            if http.statusCode==416 || http.statusCode==400 || http.statusCode==405 || http.statusCode==412 {
                discardPartial(track,source:source)
                return try await download(track,url:url,source:source,progress:progress)
            }
            guard [200,206].contains(http.statusCode) else{throw NoiseError.remote(http.statusCode)}
            let mime=http.mimeType?.lowercased() ?? ""
            let count=Int64(try part.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            guard count>0,mime.hasPrefix("audio/") || mime=="application/octet-stream" else{throw NoiseError.invalidFile}
            if http.statusCode==200 {
                guard http.value(forHTTPHeaderField:"Content-Range")==nil,
                      response.expectedContentLength<0 || response.expectedContentLength==count else{throw NoiseError.invalidResponse}
                discardPartial(track,source:source)
                try fm.moveItem(at:part,to:file)
                break
            }
            let tag=http.value(forHTTPHeaderField:"ETag")
            guard let range=AudioRange(http.value(forHTTPHeaderField:"Content-Range"),offset:offset,bytes:count),
                  let tag,PartialAudio.strong(tag),count<=chunk,
                  checkpoint==nil || (checkpoint?.tag==tag && checkpoint?.total==range.total) else{
                discardPartial(track,source:source)
                return try await download(track,url:url,source:source,progress:progress)
            }
            if offset==0 {
                let saved=PartialAudio(tag:tag,total:range.total)
                try JSONEncoder().encode(saved).write(to:meta,options:.atomic)
                checkpoint=saved
                try fm.moveItem(at:part,to:file)
            }else{
                let output=try FileHandle(forWritingTo:file)
                defer{try? output.close()}
                guard try output.seekToEnd()==UInt64(offset) else{throw NoiseError.invalidFile}
                do{try output.write(contentsOf:Data(contentsOf:part))}
                catch{try? output.truncate(atOffset:UInt64(offset));throw error}
            }
            offset=range.last+1
            if offset==range.total{break}
            progress(Double(offset)/Double(range.total))
        }
        try Task.checkCancellation()
        let audioDir=root.appendingPathComponent("audio")
        try fm.createDirectory(at:audioDir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let ext=URL(fileURLWithPath:source).pathExtension.lowercased()
        let safe=Self.extensions.contains(ext) ? ext:"mp3"
        let target=audioDir.appendingPathComponent(file.lastPathComponent).appendingPathExtension(safe)
        try fm.moveItem(at:file,to:target)
        try? fm.removeItem(at:meta)
        progress(1)
        return target
    }
}
