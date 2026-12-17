import Foundation

public struct MotionAlbum:Sendable,Equatable {
    public let artist:String,album:String,key:String
    public static func normalize(_ text:String)->String{
        text.folded.replacingOccurrences(of:"[^\\p{L}\\p{N}]+",with:" ",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public init?(artist:String,album:String){
        let a=String(artist.trimmingCharacters(in:.whitespacesAndNewlines).prefix(200)),b=String(album.trimmingCharacters(in:.whitespacesAndNewlines).prefix(200))
        let x=Self.normalize(a),y=Self.normalize(b)
        guard !x.isEmpty,!y.isEmpty,!["sencillos","singles","unknown","desconocido","sin album","sencillo"].contains(y)else{return nil}
        self.artist=a;self.album=b;self.key=OfflineStore.digest(PlaylistMix.key(x,y))
    }
    public init?(track:Track){self.init(artist:track.albumArtist ?? track.artist,album:track.album ?? "")}
}
public enum MotionManifest {
    public static let maxBytes=6*1024*1024
    public static let maxManifest=128*1024
    public struct Variant:Equatable,Sendable{
        public var url:URL,bandwidth:Int,width:Int,height:Int
        public var pixels:Int{width*height}
    }
    public struct Part:Equatable,Sendable{
        public var url:URL,range:Range<Int>?
    }
    public struct Playlist:Sendable {
        public var parts:[Part],duration:Double
        public func fits(_ variant:Variant?)->Bool{
            if parts.allSatisfy({$0.range != nil}){return parts.reduce(0){$0+($1.range?.count ?? 0)}<=MotionManifest.maxBytes}
            return variant.map{Double($0.bandwidth)*duration/8*1.12<=Double(MotionManifest.maxBytes)} ?? true
        }
    }
    public static func safeURL(_ value:String,base:URL?=nil)throws->URL{
        guard let url=URL(string:value,relativeTo:base)?.absoluteURL,
              let c=URLComponents(url:url,resolvingAgainstBaseURL:true),c.scheme?.lowercased()=="https",
              c.user==nil,c.password==nil,c.port==nil,let host=c.host?.lowercased(),
              ["itunes.apple.com","mzstatic.com","apple.com"].contains(where:{host==$0 || host.hasSuffix("."+$0)})else{throw NoiseError.invalidFile}
        return url
    }
    private static func lines(_ text:String)throws->[String]{
        guard text.utf8.count<=maxManifest else{throw NoiseError.invalidFile}
        let rows=text.split(whereSeparator:\.isNewline).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
        guard rows.first=="#EXTM3U" else{throw NoiseError.invalidFile}
        return rows
    }
    private static func attributes(_ text:String)->[String:String]{
        let expression=try! NSRegularExpression(pattern:#"([A-Z0-9-]+)=("[^"]*"|[^,]*)"#)
        let ns=text as NSString
        var result:[String:String]=[:]
        for m in expression.matches(in:text,range:NSRange(location:0,length:ns.length)){
            result[ns.substring(with:m.range(at:1))]=ns.substring(with:m.range(at:2)).trimmingCharacters(in:CharacterSet(charactersIn:"\""))
        }
        return result
    }
    public static func variants(_ text:String,base:URL)throws->[Variant]?{
        let rows=try lines(text);var result:[Variant]=[]
        let indices=rows.indices.filter{rows[$0].hasPrefix("#EXT-X-STREAM-INF:")}
        if indices.isEmpty{return nil}
        for i in indices where i+1<rows.count {
            let a=attributes(String(rows[i].dropFirst("#EXT-X-STREAM-INF:".count))),raw=rows[i+1]
            let dim=(a["RESOLUTION"] ?? "").split(separator:"x").compactMap{Int($0)}
            guard !raw.hasPrefix("#"),let codecs=a["CODECS"],codecs.range(of:#"^avc[13]\.\w+$"#,options:[.regularExpression,.caseInsensitive]) != nil,
                  a["AUDIO"]==nil,dim.count==2,dim.allSatisfy({(160...720).contains($0)}),
                  let bandwidth=Int(a["BANDWIDTH"] ?? ""),(1...3_500_000).contains(bandwidth) else{continue}
            result.append(Variant(url:try safeURL(raw,base:base),bandwidth:bandwidth,width:dim[0],height:dim[1]))
        }
        guard !result.isEmpty else{throw NoiseError.invalidFile}
        return result.sorted{($0.pixels,$0.bandwidth)>($1.pixels,$1.bandwidth)}
    }
    private static func byteRange(_ raw:String?,previous:Part?,url:URL)throws->Range<Int>?{
        guard let raw else{return nil}
        let bits=raw.split(separator:"@",omittingEmptySubsequences:false)
        guard (1...2).contains(bits.count),let length=Int(bits[0]),length>0,length<=maxBytes else{throw NoiseError.invalidFile}
        let start=bits.count==2 ? Int(bits[1]):(previous?.url==url ? previous?.range?.upperBound:nil)
        guard let start,start>=0,start<=Int.max-length else{throw NoiseError.invalidFile}
        return start..<start+length
    }
    public static func segments(_ text:String,base:URL)throws->Playlist{
        let rows=try lines(text)
        guard rows.contains("#EXT-X-ENDLIST"),!rows.contains(where:{row in
            row.hasPrefix("#EXT-X-DISCONTINUITY") || row.hasPrefix("#EXT-X-GAP") ||
            (row.hasPrefix("#EXT-X-KEY:") && attributes(String(row.dropFirst(11)))["METHOD"] != "NONE")
        })else{throw NoiseError.invalidFile}
        var initialization:Part?,parts:[Part]=[],previous:Part?,range:String?,duration:Double=0,pending:Double?
        for line in rows{
            if line.hasPrefix("#EXT-X-MAP:"){
                let a=attributes(String(line.dropFirst(11)))
                guard initialization==nil,let uri=a["URI"] else{throw NoiseError.invalidFile}
                let url=try safeURL(uri,base:base)
                initialization=Part(url:url,range:try byteRange(a["BYTERANGE"],previous:nil,url:url))
            }else if line.hasPrefix("#EXTINF:"){
                guard pending==nil,let value=Double(line.dropFirst(8).split(separator:",",omittingEmptySubsequences:false).first ?? ""),value.isFinite,value>0 else{throw NoiseError.invalidFile}
                pending=value
            }else if line.hasPrefix("#EXT-X-BYTERANGE:"){
                guard range==nil else{throw NoiseError.invalidFile};range=String(line.dropFirst(17))
            }else if !line.hasPrefix("#"){
                guard initialization != nil,let seconds=pending else{throw NoiseError.invalidFile}
                let url=try safeURL(line,base:base),part=Part(url:url,range:try byteRange(range,previous:previous,url:url))
                parts.append(part);previous=part;range=nil;pending=nil;duration+=seconds
                guard parts.count<=40,duration<=45 else{throw NoiseError.invalidFile}
            }
        }
        guard let initialization,!parts.isEmpty,pending==nil,range==nil else{throw NoiseError.invalidFile}
        return Playlist(parts:[initialization]+parts,duration:duration)
    }
    /// Verify fMP4 initialization: exactly one video handler, no sound handler.
    /// Reject malformed/truncated/oversized box headers; do not decrypt media.
    public static func videoOnlyInit(_ data:Data)->Bool{
        var ftyp=false,moov=false,video=0,audio=0
        func type(_ p:Int)->String{String(decoding:data[p..<p+4],as:UTF8.self)}
        func scan(_ start:Int,_ end:Int,_ depth:Int)->Bool{
            guard depth<=5 else{return false}
            var p=start
            while p<end{
                guard p<=end-8 else{return false}
                let size=data[p..<p+4].reduce(0){($0<<8)+Int($1)}
                guard size>=8,size<=end-p else{return false}
                let name=type(p+4)
                if depth==0 && name=="ftyp"{ftyp=true}
                if depth==0 && name=="moov"{moov=true}
                if depth==3 && name=="hdlr",size>=20{let handler=type(p+16);if handler=="vide"{video+=1};if handler=="soun"{audio+=1}}
                if ["moov","trak","mdia"].contains(name),!scan(p+8,p+size,depth+1){return false}
                p+=size
            }
            return true
        }
        guard data.count>=16,data.count<=256*1024 else{return false}
        return scan(0,data.count,0)&&ftyp&&moov&&video==1&&audio==0
    }
}

public actor MotionArtworkCache {
    private struct Metadata:Codable,Sendable{
        var key:String,version:String,quality:Int,source:String,size:Int,used:Date,checkedAt:Date
    }
    private let root:URL
    private let network:URLSession
    private var items:[String:Metadata]=[:]
    private var loaded=false
    public init(root:URL){
        self.root=root.appendingPathComponent("motion-artwork",isDirectory:true)
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCache=nil
        config.timeoutIntervalForRequest=18;config.timeoutIntervalForResource=40
        network=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    }
    private func readIndex(){
        guard !loaded else{return};loaded=true
        if let bytes=try? Data(contentsOf:root.appendingPathComponent("index.json")),
           let rows=try? JSONDecoder().decode([String:Metadata].self,from:bytes){items=rows}
    }
    private func file(_ row:Metadata)->URL{root.appendingPathComponent(OfflineStore.digest(row.key+"|"+row.version)).appendingPathExtension("mp4")}
    private func writeIndex()throws{
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(items).write(to:root.appendingPathComponent("index.json"),options:.atomic)
    }
    public func cached(_ album:MotionAlbum)->URL?{
        readIndex();guard var row=items[album.key],row.size>0,
            (try? file(row).resourceValues(forKeys:[.fileSizeKey]).fileSize)==row.size else{return nil}
        row.used=Date();items[album.key]=row;try? writeIndex();return file(row)
    }
    private func request(_ url:URL,limit:Int,range:Range<Int>?=nil,api:Bool=false)async throws->Data?{
        try Task.checkCancellation()
        guard limit>0 else{throw NoiseError.invalidFile}
        var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:18)
        if let range{req.setValue("bytes=\(range.lowerBound)-\(range.upperBound-1)",forHTTPHeaderField:"Range")}
        let (bytes,response)=try await network.bytes(for:req)
        guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
        if api,http.statusCode==404{return nil}
        guard http.statusCode==(range==nil ? 200:206) else{throw NoiseError.remote(http.statusCode)}
        if let range,let header=http.value(forHTTPHeaderField:"Content-Range"),
            !header.hasPrefix("bytes \(range.lowerBound)-\(range.upperBound-1)/"){throw NoiseError.invalidFile}
        let bound=min(limit,range?.count ?? limit)
        guard response.expectedContentLength<=Int64(bound)else{throw NoiseError.invalidFile}
        var data=Data();data.reserveCapacity(min(bound,64*1024))
        for try await byte in bytes{
            guard data.count<bound else{throw NoiseError.invalidFile}
            data.append(byte)
            if data.count.isMultiple(of:32768){try Task.checkCancellation()}
        }
        guard !data.isEmpty,range.map({$0.count==data.count}) != false else{throw NoiseError.invalidFile}
        return data
    }
    private func manifest(_ url:URL)async throws->String{
        guard let data=try await request(url,limit:MotionManifest.maxManifest),
              let text=String(data:data,encoding:.utf8)else{throw NoiseError.invalidFile}
        return text
    }
    private func retain(_ row:Metadata,bytes:Data?)throws->URL?{
        try Task.checkCancellation();readIndex()
        let previous=items[row.key]
        if let bytes{
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try bytes.write(to:file(row),options:.atomic)
        }
        items[row.key]=row
        var size=row.size,count=1
        for old in items.values.filter({$0.key != row.key}).sorted(by:{$0.used>$1.used}){
            if count>=160 || size+old.size>64*1024*1024 || (old.size==0 && Date().timeIntervalSince(old.checkedAt)>172800){
                items.removeValue(forKey:old.key);try? FileManager.default.removeItem(at:file(old))
            }else{count+=1;size+=old.size}
        }
        try writeIndex()
        if let previous,previous.version != row.version{try? FileManager.default.removeItem(at:file(previous))}
        return row.size>0 ? file(row):nil
    }
    public func refresh(_ album:MotionAlbum,allowNetwork:Bool)async throws->URL?{
        let existing=cached(album)
        guard allowNetwork else{return existing}
        if let old=items[album.key],Date().timeIntervalSince(old.checkedAt)<(old.size==0 ? 172800:86400),
           old.size==0 || existing != nil{return existing}
        try await Task.sleep(for:.milliseconds(750));try Task.checkCancellation()
        var api=URLComponents(string:"https://artwork.m8tec.top/api/v1/artwork/search")!
        api.queryItems=[.init(name:"artist",value:album.artist),.init(name:"album",value:album.album)]
        guard let url=api.url else{throw NoiseError.invalidFile}
        let data=try await request(url,limit:MotionManifest.maxManifest,api:true)
        let now=Date(),previous=items[album.key]
        func notFound()throws->URL?{
            // Preserve a previously validated visual asset on lookup failure.
            if existing != nil,var old=previous{old.checkedAt=now;old.used=now;return try retain(old,bytes:nil)}
            return try retain(Metadata(key:album.key,version:"",quality:0,source:"",size:0,used:now,checkedAt:now),bytes:nil)
        }
        guard let data else{return try notFound()}
        let result=try JSONDecoder().decode(JSONValue.self,from:data)
        guard MotionAlbum.normalize(result["artist"].string ?? "")==MotionAlbum.normalize(album.artist),
              MotionAlbum.normalize(result["album"].string ?? "")==MotionAlbum.normalize(album.album),
              let raw=result["url"].string else{return try notFound()}
        let masterURL=try MotionManifest.safeURL(raw),master=try await manifest(masterURL)
        var playlistURL=masterURL,playlist=master,chosen:MotionManifest.Playlist?,quality=0
        if let variants=try MotionManifest.variants(master,base:masterURL){
            for candidate in variants.prefix(8){
                try Task.checkCancellation()
                do{
                    let text=try await manifest(candidate.url),parts=try MotionManifest.segments(text,base:candidate.url)
                    guard parts.fits(candidate)else{continue}
                    playlistURL=candidate.url;playlist=text;chosen=parts;quality=candidate.pixels;break
                }catch{try Task.checkCancellation()}
            }
        }else{chosen=try MotionManifest.segments(master,base:masterURL)}
        guard let chosen,chosen.fits(nil)else{throw NoiseError.invalidFile}
        let version=OfflineStore.digest(playlistURL.absoluteString+"\n"+playlist)
        if existing != nil,var old=previous,old.version==version || (old.source==masterURL.absoluteString && quality>0 && old.quality>quality){
            old.checkedAt=now;old.used=now;return try retain(old,bytes:nil)
        }
        var bytes=Data()
        for (index,part) in chosen.parts.enumerated(){
            try Task.checkCancellation()
            guard let block=try await request(part.url,limit:min(MotionManifest.maxBytes-bytes.count,index==0 ? 256*1024:MotionManifest.maxBytes),range:part.range),
                  index>0 || MotionManifest.videoOnlyInit(block)else{throw NoiseError.invalidFile}
            bytes.append(block)
        }
        guard !bytes.isEmpty,bytes.count<=MotionManifest.maxBytes else{throw NoiseError.invalidFile}
        let row=Metadata(key:album.key,version:version,quality:quality,source:masterURL.absoluteString,size:bytes.count,used:now,checkedAt:now)
        return try retain(row,bytes:bytes)
    }
}
