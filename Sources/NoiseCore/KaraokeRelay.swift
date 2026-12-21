import Foundation

public struct KaraokeProvider:Codable,Sendable,Equatable {
    public let uid:String,device:String
    public init?(_ value:JSONValue) {
        guard let uid=value["uid"].string,let device=value["device"].string,
              UUID(uuidString:uid) != nil,UUID(uuidString:device) != nil else{return nil}
        self.uid=uid;self.device=device
    }
}
public struct KaraokeTicket:Codable,Identifiable,Equatable,Sendable {
    public let id:String,provider:KaraokeProvider,track:String
    public init(provider:KaraokeProvider,track:String) {
        self.provider=provider;self.track=track;id=UUID().uuidString.lowercased()
    }
    public var parameters:[URLQueryItem] {
        [.init(name:"uid",value:provider.uid),.init(name:"donor",value:provider.device),.init(name:"id",value:id)]
    }
    public var body:JSONValue {.object(["id":.string(id),"uid":.string(provider.uid),"device":.string(provider.device),"track":.string(track)])}
}
public struct KaraokeRequest:Identifiable,Sendable {
    public let id:String,track:String,requesterName:String,expires:Date
    public init?(_ row:JSONValue) {
        guard let id=row["id"].string,let track=row["track"].string,UUID(uuidString:id) != nil,UUID(uuidString:track) != nil,
              let millis=row["expires"].number,millis.isFinite,millis>0 else{return nil}
        self.id=id;self.track=track;requesterName=String((row["requesterName"].string ?? "Usuario").prefix(80))
        expires=Date(timeIntervalSince1970:millis/1000)
    }
}
public enum KaraokeRelayContract {
    public static let limit=5*1024*1024
    public static func manifest(_ enabled:Bool,tracks:[String])->JSONValue {
        let ids=Array(Set(tracks.filter{UUID(uuidString:$0) != nil}).sorted().prefix(5000))
        return .object(["share":.bool(enabled),"tracks":.array((enabled ? ids:[]).map(JSONValue.string))])
    }
}
