import Foundation

public struct GenreGroup:Codable,Identifiable,Sendable,Equatable{
    public let id:String
    public let album:String
    public let artist:String
    public let single:Bool
    public let tracks:[Track]
    public init(id:String,album:String,artist:String,single:Bool,tracks:[Track]){
        self.id=id;self.album=album;self.artist=artist;self.single=single;self.tracks=tracks
    }
    public static func groups(_ rows:[Track])->[GenreGroup]{
        let groups=Dictionary(grouping:rows.filter{!$0.isLocal && UUID(uuidString:$0.id) != nil}){t in
            (t.album==nil || ["","sencillo","sencillos","single","singles"].contains(t.albumLabel.folded)) ? "single:"+t.id:t.albumKey
        }
        return groups.keys.sorted().compactMap{key in
            guard let tracks=groups[key],let first=tracks.first else{return nil}
            let single=key.hasPrefix("single:")
            return GenreGroup(id:key,album:single ? first.title:first.albumLabel,artist:single ? first.artists?.first ?? first.artist:first.albumArtist ?? first.artist,single:single,tracks:tracks)
        }
    }
}
public enum GenreMatch{
    public static func clean(_ values:[String])->[String]{
        var seen=Set<String>()
        return Array(values.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{
            !$0.isEmpty && $0.utf16.count<=100 && !["music","musica","unknown","desconocido"].contains($0.folded) && seen.insert($0.folded).inserted
        }.prefix(8))
    }
    public static func spotifyID(_ raw:String)->Bool{raw.range(of:"^[A-Za-z0-9]{22}$",options:.regularExpression) != nil}
    public static func deezerID(_ raw:String)->Bool{raw.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil}
    public static func title(_ raw:String)->String{
        raw.folded.replacingOccurrences(of:"[’‘]",with:"'",options:.regularExpression)
            .replacingOccurrences(of:"[–—]",with:"-",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public static func deezer(_ group:GenreGroup,album:JSONValue)->[String:JSONValue]{
        guard let id=album["id"].string,deezerID(id),let entries=album["tracks"].array else{return [:]}
        if !group.single{
            guard title(album["title"].string ?? "")==title(group.album),album["artists"].array?.contains(where:{$0.string?.folded==group.artist.folded})==true else{return [:]}
        }
        let genres=clean(album["genres"].array?.compactMap(\.string) ?? [])
        var matches:[String:JSONValue]=[:]
        for t in group.tracks{
            let primary=(t.artists?.first ?? t.artist).folded
            let candidates=entries.filter{raw in
                guard let id=raw["id"].string,deezerID(id),title(raw["title"].string ?? "")==title(t.title),raw["artist"].string?.folded==primary,
                      let duration=raw["duration"].number,duration.isFinite,duration>0,t.duration>0 else{return false}
                return abs(duration-t.duration)<=max(5,t.duration*0.025)
            }
            guard candidates.count==1,let raw=candidates.first,let tid=raw["id"].string else{continue}
            var metadata=album["metadata"].object ?? [:]
            metadata.merge(raw["metadata"].object ?? [:]){_,new in new}
            matches[t.id] = .object(["genres":.array(genres.map(JSONValue.string)),"read":.number(1),"source":.string("deezer-album"),"deezerAlbumId":.string(id),"deezerTrackId":.string(tid),"metadata":.object(metadata)])
        }
        return matches
    }
    public static func valid(_ id:String,_ row:JSONValue)->Bool{
        guard UUID(uuidString:id) != nil,let genres=row["genres"].array,genres.count<=8,
              genres.allSatisfy({$0.string.map{!$0.isEmpty && $0.utf16.count<=100}==true}),
              !genres.isEmpty || row["read"].number==1 else{return false}
        if row["source"].string=="deezer-album"{
            return deezerID(row["deezerAlbumId"].string ?? "") && deezerID(row["deezerTrackId"].string ?? "")
        }
        return ["spotify-track","spotify-artist","spotify-search"].contains(row["source"].string ?? "") && spotifyID(row["spotifyId"].string ?? "")
    }
}
public struct GenreSyncJob:Codable,Sendable{
    public var groups:[GenreGroup]
    public var cursor=0
    public var rows:[String:JSONValue]=[:]
    public var missing=0
    public var failures:[String]=[]
    public var finished:Bool{cursor>=groups.count}
    public init(groups:[GenreGroup]){self.groups=groups}
}
public struct ImportGenreJob:Codable,Sendable,Identifiable{
    public var id:String{track.id}
    public let track:Track
    public var failedAttempts=0
    public var retryAt:Date?
    public init(track:Track){self.track=track}
}
