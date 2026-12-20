import Foundation

public enum InboxEvent: Sendable {
    case connected
    case message(JSONValue)
    case signal(String, JSONValue)
}

enum PhoenixInbox {
    static func url(config: Deployment) throws -> URL {
        let http = try config.url("/realtime/v1/websocket",worker:false,
                                 query:[URLQueryItem(name:"apikey",value:config.supabaseKey),URLQueryItem(name:"vsn",value:"1.0.0")])
        guard var components=URLComponents(url:http,resolvingAgainstBaseURL:false) else{throw NoiseError.invalidResponse}
        components.scheme="wss"
        guard let url=components.url else{throw NoiseError.invalidResponse};return url
    }
    static func frame(topic:String,event:String,payload:JSONValue,ref:String,joinRef:String?) throws -> String {
        let value=JSONValue.object(["topic":.string(topic),"event":.string(event),"payload":payload,"ref":.string(ref),"join_ref":joinRef.map(JSONValue.string) ?? .null])
        return String(decoding:try JSONEncoder().encode(value),as:UTF8.self)
    }
    static func join(topic:String,token:String,changes:[JSONValue]=[]) throws -> String {
        try frame(topic:topic,event:"phx_join",payload:.object([
            "config":.object(["private":.bool(true),"broadcast":.object(["ack":.bool(false),"self":.bool(false)]),
                               "presence":.object(["enabled":.bool(false)]),"postgres_changes":.array(changes)]),
            "access_token":.string(token)
        ]),ref:"1",joinRef:"1")
    }
    static func shareChanges(uid:String)->[JSONValue]{
        ["noise_share_signals","noise_device_signals"].map{table in .object(["event":.string("*"),"schema":.string("public"),"table":.string(table),"filter":.string("user_id=eq."+uid)])}
    }
    static func shareSignal(_ raw:JSONValue,uid:String)->String?{
        let d=raw["payload"]["data"]
        guard let table=d["table"].string,["noise_share_signals","noise_device_signals"].contains(table),
              d["schema"].string=="public",let type=d["type"].string,["INSERT","UPDATE","DELETE"].contains(type) else{return nil}
        let row=type=="DELETE" ? d["old_record"]:d["record"]
        guard row["user_id"].string==uid else{return nil}
        return table
    }
    static var profileChanges:[JSONValue]{
        ["noise_social_friendships","noise_social_profiles"].map{table in .object(["event":.string("*"),"schema":.string("public"),"table":.string(table)])}
    }
    /// Realtime still relies on the database's RLS; accept only identifiers
    /// and verify that friendship changes include the authenticated user.
    static func profileSignal(_ raw:JSONValue,uid:String)->String?{
        let d=raw["payload"]["data"]
        guard d["schema"].string=="public",let type=d["type"].string,["INSERT","UPDATE","DELETE"].contains(type)else{return nil}
        let row=type=="DELETE" ? d["old_record"]:d["record"]
        if d["table"].string=="noise_social_profiles"{
            guard let id=row["user_id"].string,UUID(uuidString:id) != nil else{return nil}
            return id
        }
        if d["table"].string=="noise_social_friendships",
           let a=row["user_a"].string,let b=row["user_b"].string,
           UUID(uuidString:a) != nil,UUID(uuidString:b) != nil,a==uid || b==uid{return uid}
        return nil
    }
    static func activityChanges(uid:String)->[JSONValue]{
        [.object(["event":.string("*"),"schema":.string("public"),"table":.string("noise_social_activity")]),
         .object(["event":.string("*"),"schema":.string("public"),"table":.string("noise_social_notifications"),"filter":.string("recipient_id=eq."+uid)])]
    }
    static func activitySignal(_ raw:JSONValue,uid:String)->(table:String,row:JSONValue)?{
        let d=raw["payload"]["data"]
        guard d["schema"].string=="public",let type=d["type"].string,["INSERT","UPDATE"].contains(type),let table=d["table"].string else{return nil}
        let row=d["record"]
        if table=="noise_social_activity",let activity=FriendActivity(row),activity.id != uid{return (table,row)}
        if table=="noise_social_notifications",FriendNotice(row,uid:uid) != nil{return (table,row)}
        return nil
    }
    static func parse(_ message:URLSessionWebSocketTask.Message) throws -> JSONValue {
        let data:Data
        switch message {
        case .string(let string):data=Data(string.utf8)
        case .data(let bytes):data=bytes
        @unknown default:throw NoiseError.invalidResponse
        }
        guard data.count<=128*1024 else{throw NoiseError.invalidResponse}
        return try JSONDecoder().decode(JSONValue.self,from:data)
    }
}
actor InboxWatch {
    var joined=false
    var pending:String?
    var serial=1
    func setJoined(){joined=true}
    func acknowledge(_ ref:String?){if pending==ref{pending=nil}}
    func heartbeat() throws -> String {
        guard joined,pending==nil else{throw NoiseError.invalidResponse}
        serial+=1;let ref=String(serial);pending=ref;return ref
    }
    func nextRef()->String{serial+=1;return String(serial)}
}
