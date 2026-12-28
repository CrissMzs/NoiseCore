import Foundation

private func socialDate(_ value:JSONValue)->Date?{
    guard let text=value.string,text.utf8.count<=64 else{return nil}
    let formatter=ISO8601DateFormatter()
    formatter.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
    if let date=formatter.date(from:text){return date}
    formatter.formatOptions=[.withInternetDateTime]
    return formatter.date(from:text)
}
public enum FriendPlaybackStatus:String,Sendable{case playing,paused,stopped}
public struct FriendActivity:Identifiable,Equatable,Sendable{
    public let id:String,listenID:String,trackID:String,status:FriendPlaybackStatus,updated:Date,expires:Date
    public init?(_ raw:JSONValue){
        guard let uid=raw["user_id"].string,UUID(uuidString:uid) != nil,
              let listen=raw["listen_id"].string,UUID(uuidString:listen) != nil,
              let track=raw["track_id"].string,!track.isEmpty,track.utf8.count<=150,
              let state=raw["status"].string,let status=FriendPlaybackStatus(rawValue:state),
              let updated=socialDate(raw["updated_at"]),let expires=socialDate(raw["expires_at"])else{return nil}
        id=uid;listenID=listen;trackID=track;self.status=status;self.updated=updated;self.expires=expires
    }
    public func active(at now:Date=Date())->Bool{status != .stopped && expires>now}
}
public struct FriendNotice:Identifiable,Equatable,Sendable{
    public let id:String,sender:String,trackID:String,created:Date
    public var read:Date?
    public init?(_ raw:JSONValue,uid:String){
        guard let id=raw["id"].string,UUID(uuidString:id) != nil,raw["recipient_id"].string==uid,
              let track=raw["track_id"].string,!track.isEmpty,track.utf8.count<=150,
              let created=socialDate(raw["created_at"])else{return nil}
        self.id=id;sender=String((raw["sender_name"].string ?? "Amigo").prefix(60))
        trackID=track;self.created=created;read=socialDate(raw["read_at"])
    }
}
public struct FriendActivitySnapshot:Sendable{
    public let activities:[FriendActivity],notices:[FriendNotice],liked:Set<String>
    public init(_ raw:JSONValue,uid:String)throws{
        guard raw["friendsVersion"].number==1,raw["directory"]["profile"]["user_id"].string==uid,
              let activity=raw["activity"].array,let notifications=raw["notifications"].array else{throw NoiseError.invalidResponse}
        activities=Array(activity.prefix(2048).compactMap(FriendActivity.init)).filter{$0.id != uid}
        notices=Array(notifications.prefix(100).compactMap{FriendNotice($0,uid:uid)})
        liked=Set((raw["liked"].array ?? []).compactMap(\.string).filter{UUID(uuidString:$0) != nil})
    }
}
/// Existing PWA noise_social_top_snapshot response; no new endpoint or
/// sharing permission is introduced. Only current friends are retained.
public enum FriendRecentTracks{
    public static func decode(_ raw:JSONValue,friends:Set<String>)throws->[String:[String]]{
        guard let rows=raw["friends"].array else{throw NoiseError.invalidResponse}
        var recent:[String:[String]]=[:]
        for row in rows.prefix(2048){
            guard let id=row["user_id"].string,friends.contains(id),UUID(uuidString:id) != nil,row["tracks"].array != nil else{continue}
            var seen=Set<String>()
            recent[id]=Array((row["recent_tracks"].array ?? []).prefix(100).compactMap(\.string).filter{!$0.isEmpty && $0.utf8.count<=128 && seen.insert($0).inserted}.prefix(10))
        }
        return recent
    }
}
public struct FriendPublication:Equatable,Sendable{
    public let track:String,entry:String,listen:String,status:FriendPlaybackStatus,remaining:Int
    public static func next(transport:DeviceTransport?,previous:FriendPublication?,force:Bool=false,makeID:()->String={UUID().uuidString.lowercased()})->FriendPublication?{
        let same=transport?.track==previous?.track && transport?.entry==previous?.entry
        guard let transport,let track=transport.track,let entry=transport.entry,transport.playing else{
            guard let previous,previous.status != .stopped else{return nil}
            let status:FriendPlaybackStatus=same ? .paused:.stopped
            if status == .paused,previous.status == .paused{return nil}
            return .init(track:previous.track,entry:previous.entry,listen:previous.listen,status:status,remaining:0)
        }
        let keep=same && previous?.status != .stopped
        if keep,previous?.status == .playing,!force{return nil}
        return .init(track:track,entry:entry,listen:keep ? previous?.listen ?? makeID():makeID(),status:.playing,
                     remaining:Int(ceil(max(0,transport.duration-transport.position))))
    }
    public var body:JSONValue{.object(["p_track":.string(track),"p_listen":.string(listen),"p_status":.string(status.rawValue),"p_remaining":.number(Double(remaining))])}
    public var valid:Bool{UUID(uuidString:track) != nil && UUID(uuidString:listen) != nil && !entry.isEmpty && (0...86400).contains(remaining)}
}
