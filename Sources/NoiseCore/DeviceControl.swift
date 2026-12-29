import Foundation
public struct DeviceTransport:Sendable,Equatable{
    public var track:String?,entry:String?,position:Double,duration:Double,playing:Bool
    public init(track:String?,entry:String?,position:Double,duration:Double,playing:Bool){
        self.track=track;self.entry=entry;self.position=MixPlan.clamp(position,0,86400);self.duration=MixPlan.clamp(duration,0,86400);self.playing=playing
    }
    public init(_ raw:JSONValue){
        self.init(track:raw["track"].string,entry:raw["entry"].string,position:raw["position"].number ?? 0,duration:raw["duration"].number ?? 0,playing:raw["playing"].bool ?? false)
    }
    public var raw:JSONValue{.object(["track":track.map(JSONValue.string) ?? .null,"entry":entry.map(JSONValue.string) ?? .null,"position":.number(position),"duration":.number(duration),"playing":.bool(playing)])}
    public func changed(from previous:DeviceTransport?,elapsed:Double)->Bool{
        guard let previous else{return true}
        if track != previous.track || entry != previous.entry || playing != previous.playing || abs(duration-previous.duration)>1{return true}
        let expected=previous.position+(previous.playing ? max(0,elapsed):0)
        return abs(position-min(previous.duration>0 ? previous.duration:86400,expected))>1.8
    }
}
public struct DeviceSessionState:Sendable{
    public struct Command:Sendable{
        public var id:String,type:String,track:String?,position:Double,at:Double,playing:Bool
        public init?(_ raw:JSONValue){
            guard let id=raw["id"].string,let type=raw["type"].string,let at=raw["at"].number,at.isFinite else{return nil}
            self.id=id;self.type=type;self.at=at;playing=raw["playing"].bool ?? false;track=raw["track"].string;position=MixPlan.clamp(raw["position"].number ?? 0,0,86400)
        }
    }
    public let device:String,label:String,updatedMS:Double,expiresMS:Double,transport:DeviceTransport,commands:[Command]
    public init(_ value:JSONValue)throws{
        guard let device=value["device"].string,UUID(uuidString:device) != nil,let updated=value["updated_ms"].number,let expires=value["expires_ms"].number,updated.isFinite,expires.isFinite else{throw NoiseError.invalidResponse}
        self.device=device.lowercased();label=String((value["label"].string ?? "Otro dispositivo").prefix(100));updatedMS=updated;expiresMS=expires
        transport=DeviceTransport(value["state"]);commands=(value["commands"].array ?? []).prefix(128).compactMap(Command.init)
    }
}
public struct ConnectedDevice:Identifiable,Sendable,Equatable{
    public let id:String,label:String,expiresMS:Double
    public init?(_ raw:JSONValue){
        guard let id=raw["device"].string,UUID(uuidString:id) != nil,let expires=raw["expires_ms"].number,expires.isFinite else{return nil}
        self.id=id.lowercased();label=String((raw["label"].string ?? "Dispositivo").prefix(100));expiresMS=expires
    }
}
public struct DeviceSnapshot:Sendable{
    public var session:DeviceSessionState?,serverMS:Double,receivedAt:Date,devices:[ConnectedDevice],supportsTransfer:Bool
    public init(_ raw:JSONValue,receivedAt:Date=Date())throws{
        guard raw.object != nil,let serverMS=raw["server_ms"].number,serverMS.isFinite else{throw NoiseError.invalidResponse}
        self.serverMS=serverMS;self.receivedAt=receivedAt
        supportsTransfer=raw["devices"].array != nil
        devices=(raw["devices"].array ?? []).compactMap(ConnectedDevice.init)
        if raw["session"] == .null{session=nil}else{session=try DeviceSessionState(raw["session"])}
    }
    public func connected(now:Date=Date())->[ConnectedDevice]{
        let serverNow=serverMS+max(0,now.timeIntervalSince(receivedAt))*1000
        return devices.filter{$0.expiresMS>serverNow}
    }
    public func active(now:Date=Date())->Bool{guard let session else{return false};return now.timeIntervalSince(receivedAt)*1000<max(0,min(90000,session.expiresMS-serverMS))}
    public func position(now:Date=Date())->Double{
        guard let s=session else{return 0}
        let elapsed=max(0,(serverMS-s.updatedMS)/1000+now.timeIntervalSince(receivedAt))
        return max(0,min(s.transport.duration>0 ? s.transport.duration:86400,s.transport.position+(s.transport.playing ? elapsed:0)))
    }
}
