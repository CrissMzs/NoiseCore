import Foundation

public enum PlaylistShareCode{
    public static func normalize(_ input:String)->String?{
        guard input.count<=128 else{return nil}
        var clean=input.uppercased().filter{!$0.isWhitespace && $0 != "-"}
        if clean.hasPrefix("SNR"),clean.count==19{clean.removeFirst(3)}
        clean=clean.replacingOccurrences(of:"O",with:"0").replacingOccurrences(of:"I",with:"1").replacingOccurrences(of:"L",with:"1")
        guard clean.range(of:"^[0-9A-HJKMNP-TV-Z]{16}$",options:.regularExpression) != nil else{return nil}
        let chars=Array(clean)
        return "SNR-"+stride(from:0,to:16,by:4).map{String(chars[$0..<($0+4)])}.joined(separator:"-")
    }
}
public struct GuestSongLink:Equatable,Sendable{
    public let url:URL,expires:Date
    public init(raw:JSONValue,worker:URL,trackID:String,now:Date=Date())throws{
        guard UUID(uuidString:trackID) != nil,let value=raw["url"].string,
              let parts=URLComponents(string:value),let origin=URLComponents(url:worker,resolvingAgainstBaseURL:false),
              parts.scheme=="https",parts.host==origin.host,parts.port==origin.port,parts.user==nil,parts.password==nil,parts.fragment==nil,
              parts.path=="/guest-song",let url=parts.url,
              let token=parts.queryItems?.first(where:{$0.name=="token"})?.value,token.hasPrefix(trackID+"."),
              let expiration=raw["expires"].number,expiration.isFinite,expiration.rounded()==expiration,
              expiration>now.timeIntervalSince1970,expiration<=now.timeIntervalSince1970+86460 else{throw NoiseError.invalidResponse}
        self.url=url;expires=Date(timeIntervalSince1970:expiration)
    }
}
public struct SharedPlaylist:Sendable{
    public let name:String,trackIDs:[String],owner:String?
    public let ownerID:String?,playlistID:String?
    public let cover:String?
    public init(raw:JSONValue)throws{
        guard raw["unavailable"].bool != true else{throw NoiseError.unauthorized}
        let p=raw["playlist"].object != nil ? raw["playlist"]:raw
        guard let name=p["name"].string,!name.isEmpty,let tracks=p["tracks"].array else{throw NoiseError.invalidResponse}
        cover=p["cover"].string.flatMap{PersonalCover.valid($0) ? $0:nil}
        self.name=String(name.prefix(120));var seen=Set<String>()
        trackIDs=Array(tracks.compactMap(\.string).filter{UUID(uuidString:$0) != nil && seen.insert($0).inserted}.prefix(999))
        owner=raw["profile"]["display_name"].string ?? raw["owner_name"].string
        ownerID=raw["owner_id"].string.flatMap{UUID(uuidString:$0) != nil ? $0:nil}
        playlistID=raw["playlist_id"].string.flatMap{!$0.isEmpty && $0.count<=128 ? $0:nil}
    }
}

public struct PublicPlaylistSummary:Identifiable,Sendable,Equatable{
    public let ownerID:String,playlistID:String,name:String,ownerName:String
    public let count:Int
    public let cover:String?
    public var id:String{ownerID+"|"+playlistID}
    public init?(raw:JSONValue,owner:String?=nil,ownerName:String?=nil){
        guard let ownerID=owner ?? raw["owner_id"].string,UUID(uuidString:ownerID) != nil,
              let playlistID=raw["id"].string,!playlistID.isEmpty,playlistID.count<=128,
              let name=raw["name"].string,!name.isEmpty else{return nil}
        self.ownerID=ownerID;self.playlistID=playlistID;self.name=name
        cover=raw["cover"].string.flatMap{PersonalCover.valid($0) ? $0:nil}
        self.ownerName=ownerName ?? raw["owner_name"].string ?? "Perfil Nøise"
        let n=raw["count"].number ?? 0;count=n.isFinite ? Int(max(0,min(999,n))):0
    }
}
public struct PublicProfile:Sendable{
    public let person:SocialPerson
    public let playlists:[PublicPlaylistSummary]
    public let more:Bool
    public let detail:SharedPlaylist?
    public init(raw:JSONValue,owner:String,playlist:String?)throws{
        guard let person=SocialPerson(json:raw["profile"]),person.id==owner,let list=raw["playlists"].array else{throw NoiseError.invalidResponse}
        self.person=person
        playlists=list.compactMap{PublicPlaylistSummary(raw:$0,owner:owner,ownerName:person.name)}
        more=raw["more"].bool ?? false
        if let playlist{
            guard let row=list.first(where:{$0["id"].string==playlist})else{throw NoiseError.unauthorized}
            detail=try SharedPlaylist(raw:.object(["playlist":row,"owner_id":.string(owner),"playlist_id":.string(playlist),"profile":raw["profile"]]))
        }else{detail=nil}
    }
}
