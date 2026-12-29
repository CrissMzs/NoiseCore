import AVFoundation
import Foundation
import NoiseMP3

public struct ImportJob: Codable, Identifiable, Sendable, Equatable {
    public let id:String
    public var title:String
    public var artist:String
    public var album:String
    public var artists:[String]?
    public var albumArtist:String?
    public var trackNumber:Int?
    public var discNumber:Int?
    public var duplicateOf:String?
    public var artistReviewed:Bool?
    public var duration:Double
    public var sourceExtension:String?
    public var phase:Phase = .pending
    public var error:String?
    public var attempts:Int?
    public var retryAt:Date?
    public enum Phase:String,Codable,Sendable { case pending, active, failed, review, published }
    public init(title:String,artist:String,album:String,duration:Double,sourceExtension:String?=nil) {
        id=UUID().uuidString.lowercased()
        self.title=String(title.prefix(120))
        self.artist=String(artist.prefix(120))
        self.album=String(album.prefix(120))
        self.duration=duration
        self.sourceExtension=sourceExtension
    }
    public static func nameKey(_ value:String)->String {
        value.folded.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ")
    }
    public var artistNames:[String] {
        var seen=Set<String>()
        return ((artists?.isEmpty == false ? artists! : [artist])).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty && seen.insert(Self.nameKey($0)).inserted}
    }
    public var resolvedAlbumArtist:String {
        let value=albumArtist?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return value.isEmpty ? (artistNames.first ?? artist):value
    }
    public var resolvedAlbum:String {
        let value=album.trimmingCharacters(in:.whitespacesAndNewlines)
        return value.isEmpty ? "Sencillos":value
    }
    public var suggestedCollaborators:[String] {
        artist.replacingOccurrences(of:"(?i)\\s*(?:[/;&,])\\s*|\\s+(?:feat\\.?|ft\\.?|featuring|with|x|×)\\s+",with:";",options:.regularExpression)
            .split(separator:";").map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
    }
    public var needsArtistReview:Bool { artistReviewed != true && artists?.isEmpty != false && suggestedCollaborators.count>1 }
    public var collaboratorsText:String {
        get {artists?.joined(separator:"; ") ?? ""}
        set {artists=newValue.split(separator:";").map{String($0).trimmingCharacters(in:.whitespacesAndNewlines)}}
    }
    public var albumArtistText:String {
        get {albumArtist ?? ""}
        set {albumArtist=newValue}
    }
    public var trackText:String {
        get {trackNumber.map{String($0)} ?? ""}
        set {trackNumber=Self.numberTag(newValue)}
    }
    public var discText:String {
        get {discNumber.map{String($0)} ?? ""}
        set {discNumber=Self.numberTag(newValue)}
    }
    public static func numberTag(_ value:String)->Int? {
        guard let part=value.split(separator:"/").first,let number=Int(part.trimmingCharacters(in:.whitespacesAndNewlines)),(1...999).contains(number) else{return nil}
        return number
    }
    public var resolvedTrackNumber:Int {trackNumber ?? (Self.nameKey(resolvedAlbum)=="sencillos" ? 1:0)}
    public var track:Track {
        var row=Track(id:id,title:title.trimmingCharacters(in:.whitespacesAndNewlines),artist:artist.trimmingCharacters(in:.whitespacesAndNewlines),album:resolvedAlbum,duration:duration)
        row.artists=artistNames;row.albumArtist=resolvedAlbumArtist;row.trackNumber=resolvedTrackNumber;row.discNumber=discNumber ?? 1
        return row
    }
    private static func albumKey(_ value:String)->String {
        let key=nameKey(value)
        return ["","sencillo","sencillos","single","singles","unknown","desconocido"].contains(key) ? "":key
    }
    public func duplicate(in catalog:[Track])->Track? {
        let names=artistNames.map(Self.nameKey).sorted(),titleKey=Self.nameKey(title),albumKey=Self.albumKey(album)
        guard !titleKey.isEmpty,!names.isEmpty,!names.contains(where:{["","unknown","desconocido"].contains($0)}) else{return nil}
        return catalog.filter { row in
            let other=(row.artists?.isEmpty == false ? row.artists! : [row.artist]).map(Self.nameKey)
            let otherAlbum=Self.albumKey(row.album ?? "")
            return row.id != id && !row.isLocal && Self.nameKey(row.title)==titleKey &&
                Array(Set(other)).sorted()==names && row.duration>0 && abs(row.duration-duration)<=2 &&
                (albumKey.isEmpty || otherAlbum.isEmpty || albumKey==otherAlbum)
        }.sorted { a,b in
            let exactA=Self.albumKey(a.album ?? "")==albumKey,exactB=Self.albumKey(b.album ?? "")==albumKey
            return exactA != exactB ? exactA:abs(a.duration-duration)<abs(b.duration-duration)
        }.first
    }
    public func fallbackCover(in catalog:[Track])->String? {
        let key=Self.albumKey(album),owner=Self.nameKey(resolvedAlbumArtist)
        guard !key.isEmpty else{return nil}
        let covers=Set(catalog.filter{Self.albumKey($0.album ?? "")==key && Self.nameKey($0.albumArtist ?? $0.artists?.first ?? $0.artist)==owner}.compactMap(\.coverKey))
        guard covers.count==1,let cover=covers.first,cover.range(of:"^music/covers/(shared/[a-f0-9]{64}|[a-f0-9-]{36})\\.jpg$",options:.regularExpression) != nil else{return nil}
        return cover
    }
    public func canonicalized(in catalog:[Track])->ImportJob {
        var copy=self
        var names:[String:String]=[:]
        for row in catalog {
            for name in (row.artists ?? [row.artist])+[row.albumArtist ?? ""] where !name.isEmpty {
                let key=Self.nameKey(name)
                if names[key]==nil {names[key]=name}
            }
        }
        copy.artists=artistNames.map{names[Self.nameKey($0)] ?? $0}
        var owner=resolvedAlbumArtist
        if (albumArtist ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && Self.nameKey(resolvedAlbum) != "sencillos" {
            let group=catalog.filter{Self.nameKey($0.album ?? "")==Self.nameKey(resolvedAlbum)}
            let owners=Set(group.compactMap(\.albumArtist).filter{!$0.isEmpty}.map(Self.nameKey))
            if owners.count==1,let candidate=owners.first,artistNames.map(Self.nameKey).contains(candidate) {
                owner=names[candidate] ?? owner
            }
        }
        copy.albumArtist=names[Self.nameKey(owner)] ?? owner
        copy.album=resolvedAlbum
        copy.trackNumber=resolvedTrackNumber
        copy.discNumber=discNumber ?? 1
        return copy
    }
    public func matchesReceipt(_ result:JSONValue)->Bool {
        guard result["id"].string==id,result["sources"]["128"].string?.hasPrefix("r2:")==true,
              result["visible"].bool != nil,result["title"].string==track.title,result["artist"].string==track.artist,
              result["album"].string==resolvedAlbum,let seconds=result["duration"].number,abs(seconds-duration)<=1,
              result["metadataVersion"].number==1,result["artists"].array?.compactMap(\.string)==artistNames,
              result["albumArtist"].string==resolvedAlbumArtist,result["trackNumber"].number==Double(resolvedTrackNumber),
              result["discNumber"].number==Double(discNumber ?? 1) else{return false}
        return true
    }
    public var valid:Bool {
        guard UUID(uuidString:id) != nil,duration.isFinite,(0.5...86400).contains(duration),
              !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !artistNames.isEmpty,artistNames.count<=12,(0...999).contains(trackNumber ?? 0),(1...999).contains(discNumber ?? 1) else{return false}
        guard ([title,artist,album,resolvedAlbumArtist]+artistNames).allSatisfy({$0.utf8.count<=360 && $0.utf16.count<=120}),
              let bytes=try? JSONEncoder().encode(trackMetadata) else{return false}
        return bytes.count<=1250
    }
    public var inputName:String {
        guard let ext=sourceExtension, !ext.isEmpty,ext.utf8.count<=12,
              ext.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) }) else { return "input" }
        return "input."+ext
    }
    public mutating func postpone(_ failure:String,now:Date=Date())->Bool {
        let attempt=(attempts ?? 0)+1
        attempts=attempt
        error=failure
        guard attempt<=3 else { retryAt=nil;phase = .failed;return false }
        retryAt=now.addingTimeInterval(Double([15,60,180][attempt-1]))
        phase = .pending
        return true
    }
    private var trackMetadata:[String:JSONValue] {
        ["title":.string(track.title),"artist":.string(track.artist),"album":.string(resolvedAlbum),
         "artists":.array(artistNames.map(JSONValue.string)),"albumArtist":.string(resolvedAlbumArtist),
         "trackNumber":.number(Double(resolvedTrackNumber)),"discNumber":.number(Double(discNumber ?? 1))]
    }
    public var parameters:[URLQueryItem] {
        let encoded=(try? JSONEncoder().encode(artistNames)).flatMap{String(data:$0,encoding:.utf8)} ?? "[]"
        return [("id",id),("title",track.title),("artist",track.artist),("album",resolvedAlbum),
         ("artists",encoded),("albumArtist",resolvedAlbumArtist),("trackNumber",String(resolvedTrackNumber)),("discNumber",String(discNumber ?? 1)),
         ("duration",String(duration)),("ext","mp3"),("quality","128"),("stream","1")]
            .map { .init(name:$0.0,value:$0.1) }
    }

}

/// Read the structured tags before encoding strips the original container.
public enum NativeImportMetadata {
    public static func read(_ asset:AVURLAsset,url:URL,duration:Double) async throws -> ImportJob {
        let common=try await asset.load(.commonMetadata)
        var tags:[AVMetadataItem]=[]
        if let formats=try? await asset.load(.availableMetadataFormats) {
            for format in formats {if let items=try? await asset.loadMetadata(for:format){tags.append(contentsOf:items)}}
        }
        func values(_ items:[AVMetadataItem],_ keys:Set<String>) async -> [String] {
            var result:[String]=[]
            for item in items {
                let key=item.identifier?.rawValue.split(separator:"/").last.map{String($0).lowercased()} ?? ""
                guard keys.contains(key) || keys.contains((item.key as? String ?? "").lowercased()) else{continue}
                if let value=try? await item.load(.stringValue),!value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{result.append(value)}
            }
            return result
        }
        func number(_ keys:Set<String>) async -> Int? {
            for item in tags {
                let key=item.identifier?.rawValue.split(separator:"/").last.map{String($0).lowercased()} ?? ""
                guard keys.contains(key) || keys.contains((item.key as? String ?? "").lowercased()) else{continue}
                if let value=try? await item.load(.stringValue),let n=ImportJob.numberTag(value){return n}
                if let value=try? await item.load(.numberValue),(1...999).contains(value.intValue){return value.intValue}
                if let data=try? await item.load(.dataValue),(6...8).contains(data.count) {
                    let bytes=Array(data)
                    let n=Int(bytes[2])*256+Int(bytes[3])
                    if bytes[0]==0,bytes[1]==0,(1...999).contains(n){return n}
                }
            }
            return nil
        }
        let stem=url.deletingPathExtension().lastPathComponent
        let parts=stem.components(separatedBy:" - ")
        let title=await values(common,["title"]).first ?? (parts.count>1 ? parts.dropFirst().joined(separator:" - "):stem)
        let tagged=await values(common,["artist"])
        let artist=tagged.first ?? (parts.count>1 ? parts[0]:"Desconocido")
        let album=await values(common,["albumname","album"]).first ?? "Sencillos"
        var job=ImportJob(title:title,artist:artist,album:album,duration:duration,sourceExtension:url.pathExtension.lowercased())
        let structured=await values(tags,["tpe1","%a9art","©art","artist"])
        let names=structured.isEmpty ? tagged:structured
        let unique=Array(Set(names.map(ImportJob.nameKey)))
        if unique.count>1{job.artists=names}
        job.albumArtist=await values(tags,["tpe2","aart","albumartist","album artist"]).first
        job.trackNumber=await number(["trck","trkn","tracknumber","track"])
        job.discNumber=await number(["tpos","disk","discnumber","disc"])
        return job
    }
}

public struct ImportQueue:Codable,Sendable {
    public var paused=false
    public var jobs:[ImportJob]=[]
    public init() {}
    public func next(now:Date=Date())->Int? {
        jobs.firstIndex { $0.phase == .pending && $0.valid && !$0.needsArtistReview && ($0.retryAt ?? .distantPast)<=now }
    }
    public var nextRetry:Date? {
        jobs.filter{$0.phase == .pending && $0.valid && !$0.needsArtistReview}.compactMap(\.retryAt).min()
    }
    public mutating func restore() {
        for i in jobs.indices where jobs[i].phase == .active { jobs[i].phase = .pending }
    }
}

/// Convert bounded segments of authorized local audio without loading entire tracks into memory.
public enum NativeMP3 {
    public static func encode(_ file:URL,to output:URL,library:URL?=nil,bitrate:Int=128,progress:@Sendable(Double)->Void) async throws {
        guard [96,128].contains(bitrate),let codec=library ?? Bundle.main.privateFrameworksURL?.appendingPathComponent("libmp3lame.dylib"),
              let encoder=noise_mp3_open_bitrate(codec.path,Int32(bitrate)) else {
            throw NoiseError.invalidConfiguration("El codificador MP3 nativo no está instalado. Usa la aplicación empaquetada.")
        }
        defer { noise_mp3_close(encoder) }
        let reader=try PCMFileReader(url:file)
        let hz=44100.0
        let estimate=reader.duration*Double(bitrate*125)
        guard estimate <= 89*1024*1024 else { throw NoiseError.invalidConfiguration("El MP3 superaría 90 MiB.") }
        let tmp=output.deletingLastPathComponent().appendingPathComponent(UUID().uuidString+".mp3")
        defer { try? FileManager.default.removeItem(at:tmp) }
        guard FileManager.default.createFile(atPath:tmp.path,contents:nil) else { throw NoiseError.invalidFile }
        let handle=try FileHandle(forWritingTo:tmp)
        defer { try? handle.close() }
        var offset=0
        let total=Int((reader.duration*hz).rounded(.down))
        let maxFrames=32768
        let capacity:Int32=50000
        var bytes=[UInt8](repeating:0,count:Int(capacity))
        while offset<total {
            try Task.checkCancellation()
            let n=min(maxFrames,total-offset)
            guard let block=try await reader.read(at:Double(offset)/hz,maxFrames:n,outputRate:hz),
                  let channels=block.buffer.floatChannelData else { throw NoiseError.invalidFile }
            let count=noise_mp3_encode(encoder,channels[0],channels[1],Int32(block.frames),&bytes,capacity)
            guard count>=0,Int(count)<=bytes.count else { throw NoiseError.invalidFile }
            try handle.write(contentsOf:Data(bytes.prefix(Int(count))))
            offset+=block.frames
            progress(Double(offset)/Double(total))
        }
        let final=noise_mp3_finish(encoder,&bytes,capacity)
        guard final>=0,Int(final)<=bytes.count else { throw NoiseError.invalidFile }
        try handle.write(contentsOf:Data(bytes.prefix(Int(final))))
        try handle.synchronize()
        try handle.close()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at:tmp,to:output)
    }
}

extension CloudClient {
    public func uploadPermission() async throws -> Bool {
        let value=try await verifyMembership()
        return value["admin"].bool==true || (value["role"].string=="moderator" && (value["permissions"].array ?? []).contains(.string("manual_upload")))
    }
}
