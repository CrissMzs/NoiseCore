import Foundation

/// The same five fields and millisecond creation timestamp as the PWA.
public struct MusicBookmark:Codable,Identifiable,Equatable,Sendable {
    public let id:String
    public let track:String
    public let time:Double
    public var label:String
    public let created:Double
    public init(id:String=UUID().uuidString.lowercased(),track:String,time:Double,label:String="",created:Double=Date().timeIntervalSince1970*1000) {
        self.id=id;self.track=track;self.time=time.isFinite ? (time*100).rounded()/100:time
        self.label=String(label.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))
        self.created=created
    }
    public var valid:Bool {
        !id.isEmpty && id.count<=150 && !track.isEmpty && track.count<=150 && time.isFinite && time>=0 && time<=9_999_999 && created.isFinite && created>=0
    }
    public init?(raw:JSONValue) {
        guard let id=raw["id"].string,let track=raw["track"].string,let time=raw["time"].number,let label=raw["label"].string,let created=raw["created"].number else{return nil}
        self.init(id:id,track:track,time:time,label:label,created:created)
        guard valid else{return nil}
    }
    public var raw:JSONValue {
        .object(["id":.string(id),"track":.string(track),"time":.number(time),"label":.string(label),"created":.number(created)])
    }
    public static func normalize(_ rows:[JSONValue])->[MusicBookmark] {
        var byID:[String:MusicBookmark]=[:]
        for raw in rows {if let bookmark=MusicBookmark(raw:raw){byID[bookmark.id]=bookmark}}
        return byID.values.sorted{a,b in a.created==b.created ? a.id<b.id:a.created>b.created}
    }
    public func referenceURL(base:URL)->URL? {
        guard UUID(uuidString:track) != nil,valid,base.scheme=="https",base.host != nil,
              var parts=URLComponents(url:base,resolvingAgainstBaseURL:false),parts.user==nil,parts.password==nil else{return nil}
        parts.fragment=nil
        parts.queryItems=[URLQueryItem(name:"noise-link",value:ChatReference.song(track).code),URLQueryItem(name:"noise-at",value:String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),time))]
        return parts.url
    }
}
