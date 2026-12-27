import Foundation
public enum StoreKind:String,CaseIterable,Identifiable,Sendable{case track,album,artist,playlist
    public var id:String{rawValue}
    public var label:String{switch self{case .track:return "Canciones";case .album:return "Álbumes";case .artist:return "Artistas";case .playlist:return "Playlists"}}
}
public struct StoreItem:Identifiable,Sendable,Hashable{
    public let id:String,kind:StoreKind,title:String,artist:String,album:String,albumID:String?
    public let duration:Double,cover:URL?,preview:URL?,explicit:Bool
    public let trackCount:Int?
    public let releaseYear:Int?,releaseKind:ArtistReleaseKind
    public let artistIDs:[String]
    public var remoteID:String{String(id.dropFirst())}
    public init?(_ raw:JSONValue,kind:StoreKind,context:StoreItem?=nil){
        func identifier(_ value:JSONValue)->String?{
            let raw:String
            if let text=value.string{raw=text}else if let n=value.number,n.isFinite,n>=0,n.rounded()==n,n<9e15{raw=String(format:"%.0f",n)}else{return nil}
            guard raw.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil else{return nil};return "d"+raw
        }
        guard let id=identifier(raw["id"]),let title=(raw["title"].string ?? raw["name"].string),!title.isEmpty else{return nil}
        self.id=id;self.kind=kind;self.title=String(title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(250))
        artist=String((raw["artist"]["name"].string ?? raw["user"]["name"].string ?? raw["creator"]["name"].string ?? context?.artist ?? "").prefix(200))
        album=String((raw["album"]["title"].string ?? (context?.kind == .album ? context?.title:nil) ?? "").prefix(250))
        albumID=identifier(raw["album"]["id"]) ?? (context?.kind == .album ? context?.id:nil)
        duration=MixPlan.clamp(raw["duration"].number ?? 0,0,86400)
        let candidates=[raw["album"]["cover_big"],raw["album"]["cover_medium"],raw["album"]["cover"],raw["cover_big"],raw["cover_medium"],raw["cover"],raw["picture_big"],raw["picture_medium"],raw["picture"]]
        cover=candidates.compactMap(\.string).compactMap(Self.publicMedia).first ?? context?.cover
        preview=kind == .track ? raw["preview"].string.flatMap(Self.publicMedia):nil
        explicit=raw["explicit_lyrics"].bool ?? false
        trackCount=raw["nb_tracks"].number.flatMap{$0.isFinite && (0...1_000_000).contains($0) ? Int($0):nil}
        releaseYear=raw["release_date"].string.flatMap{Int($0.prefix(4))}
        releaseKind=ArtistReleaseKind.classify(type:raw["record_type"].string,title:title,count:trackCount)
        artistIDs=[raw["artist"]["id"]].compactMap(identifier)
    }
    public static func publicMedia(_ raw:String)->URL?{
        guard let c=URLComponents(string:raw),c.scheme?.lowercased()=="https",c.user==nil,c.password==nil,c.port==nil,
              let host=c.host?.lowercased(),host=="dzcdn.net" || host.hasSuffix(".dzcdn.net"),let url=c.url else{return nil}
        return url
    }
    public func match(in catalog:[Track])->Track?{
        guard kind == .track else{return nil}
        let title=DiscoveryGraph.compact(title),artist=DiscoveryGraph.compact(artist),album=DiscoveryGraph.compact(album)
        guard !title.isEmpty,!artist.isEmpty else{return nil}
        let candidates=catalog.filter{DiscoveryGraph.compact($0.title)==title && DiscoveryGraph.creditedArtists($0).contains(artist)}
        if !album.isEmpty,let exact=candidates.first(where:{DiscoveryGraph.compact($0.album ?? "")==album}){return exact}
        return candidates.count==1 ? candidates.first:nil
    }
}
public struct StorePageResult:Sendable{
    public var items:[StoreItem],hasNext:Bool,advance:Int
    public init(raw:JSONValue,kind:StoreKind,context:StoreItem?=nil)throws{
        guard let array=raw["data"].array,array.count<=1000 else{throw NoiseError.invalidResponse}
        items=array.compactMap{StoreItem($0,kind:kind,context:context)};advance=array.count
        hasNext=raw["next"].string?.isEmpty==false
        if hasNext && items.isEmpty{throw NoiseError.invalidResponse}
    }
}


public struct StoreMatchIndex:Sendable{
    private var tracks:[String:[Track]]=[:]
    public init(catalog:[Track]){
        for track in catalog{
            let title=DiscoveryGraph.compact(track.title)
            guard !title.isEmpty else{continue}
            for artist in DiscoveryGraph.creditedArtists(track){tracks[PlaylistMix.key(title,artist),default:[]].append(track)}
        }
    }
    public func match(_ item:StoreItem)->Track?{
        guard item.kind == .track else{return nil}
        let title=DiscoveryGraph.compact(item.title),artist=DiscoveryGraph.compact(item.artist),album=DiscoveryGraph.compact(item.album)
        let candidates=tracks[PlaylistMix.key(title,artist)] ?? []
        if !album.isEmpty,let exact=candidates.first(where:{DiscoveryGraph.compact($0.album ?? "")==album}){return exact}
        return candidates.count==1 ? candidates.first:nil
    }
}

extension StoreItem {
    public init?(spotify raw: JSONValue, kind: StoreKind, context: StoreItem? = nil) {
        func key(_ value: JSONValue) -> String? {
            guard let key = value.string, key.range(of: "^[a-zA-Z0-9]{22}$", options: .regularExpression) != nil else { return nil }
            return "s" + key
        }
        guard let keyID = key(raw["id"]), let name = raw["name"].string, !name.isEmpty,
              raw["type"].string == nil || raw["type"].string == kind.rawValue else { return nil }
        id = keyID
        self.kind = kind
        title = String(name.prefix(250))
        artist = raw["artists"].array?.first?["name"].string ?? raw["owner"]["display_name"].string ?? context?.artist ?? ""
        album = raw["album"]["name"].string ?? (context?.kind == .album ? context?.title ?? "" : "")
        albumID = key(raw["album"]["id"]) ?? (context?.kind == .album ? context?.id : nil)
        duration = MixPlan.clamp((raw["duration_ms"].number ?? 0) / 1000, 0, 86400)
        let images = raw["images"].array ?? raw["album"]["images"].array ?? []
        cover = images.compactMap { image -> URL? in
            guard let path = image["url"].string, let url = URL(string:path), url.scheme == "https",
                  url.user == nil, url.password == nil, url.port == nil, url.host?.hasSuffix(".scdn.co") == true else { return nil }
            return url
        }.first ?? context?.cover
        explicit = raw["explicit"].bool ?? false
        preview = nil
        let count = raw["total_tracks"].number ?? raw["items"]["total"].number ?? raw["tracks"]["total"].number
        trackCount = count.flatMap { (0...1_000_000).contains($0) ? Int($0) : nil }
        releaseYear=raw["release_date"].string.flatMap{Int($0.prefix(4))}
        releaseKind=ArtistReleaseKind.classify(type:raw["album_type"].string ?? raw["album_group"].string,title:title,count:trackCount,spotify:true)
        artistIDs=(raw["artists"].array ?? []).compactMap{key($0["id"])}
    }
}

extension StorePageResult {
    public init(spotify raw: JSONValue, kind: StoreKind, context: StoreItem? = nil) throws {
        guard let rows = raw["items"].array, rows.count <= 100 else { throw NoiseError.invalidResponse }
        items = rows.compactMap { row in
            let item = row["item"].object != nil ? row["item"] : (row["track"].object != nil ? row["track"] : row)
            return StoreItem(spotify:item,kind:kind,context:context)
        }
        advance = rows.count
        hasNext = !rows.isEmpty && raw["next"].string?.isEmpty == false
    }
}
