import AVFoundation
import Foundation
import NoiseMP3

public struct ImportJob: Codable, Identifiable, Sendable, Equatable {
    public let id:String
    public var title:String
    public var artist:String
    public var album:String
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
    public var valid:Bool {
        UUID(uuidString:id) != nil && duration.isFinite && (0.5...86400).contains(duration)
            && !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && !artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
            && [title,artist,album].allSatisfy { $0.utf8.count<=360 && $0.count<=120 }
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
    public var parameters:[URLQueryItem] {
        [("id",id),("title",title),("artist",artist),("album",album),
         ("duration",String(duration)),("ext","mp3"),("quality","128"),("stream","1")]
            .map { .init(name:$0.0,value:$0.1) }
    }
}

public struct ImportQueue:Codable,Sendable {
    public var paused=false
    public var jobs:[ImportJob]=[]
    public init() {}
    public func next(now:Date=Date())->Int? {
        jobs.firstIndex { $0.phase == .pending && $0.valid && ($0.retryAt ?? .distantPast)<=now }
    }
    public var nextRetry:Date? {
        jobs.filter{$0.phase == .pending && $0.valid}.compactMap(\.retryAt).min()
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
