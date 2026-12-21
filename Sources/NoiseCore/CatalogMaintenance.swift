import Foundation

public struct CatalogPrivileges: Equatable, Sendable {
    public let owner: Bool
    public let deleteTracks: Bool
    public init(_ value: JSONValue) {
        owner = value["admin"].bool == true
        deleteTracks = owner || (value["role"].string == "moderator" && (value["permissions"].array ?? []).contains(.string("delete_tracks")))
    }
}

/// Existing /metadata contract. It does not accept a title edit; do not
/// display an editable title that silently fails to persist.
public struct CatalogMetadataEdit: Equatable, Sendable {
    public var artist: String
    public var artists: [String]
    public var albumArtist: String
    public var album: String
    public var trackNumber: Int
    public var discNumber: Int
    public var albumSourceID:String?
    public var includeAlbum=true
    public init(_ track: Track) {
        artist=track.artist
        artists=track.artists.flatMap{ $0.isEmpty ? nil:$0 } ?? [track.artist]
        albumArtist=track.albumArtist ?? artists[0]
        album=track.albumLabel
        trackNumber=track.trackNumber ?? 0
        discNumber=track.discNumber ?? 1
    }
    public var request: JSONValue? {
        func clean(_ s:String)->String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
        let names=artists.map(clean)
        let text=[clean(artist),clean(albumArtist),clean(album)]+names
        guard (1...12).contains(names.count), text.allSatisfy({ !$0.isEmpty && $0.utf16.count<=120 }),
              (0...999).contains(trackNumber),(1...999).contains(discNumber) else { return nil }
        var fields:[String:JSONValue] = ["artist":.string(clean(artist)), "artists":.array(names.map(JSONValue.string)),
                                      "albumArtist":.string(clean(albumArtist)), "album":.string(clean(album)),
                                      "trackNumber":.number(Double(trackNumber)), "discNumber":.number(Double(discNumber))]
        if !includeAlbum{fields["album"]=nil}
        else if let albumSourceID,UUID(uuidString:albumSourceID) != nil{fields["albumSourceId"] = .string(albumSourceID)}
        let value=JSONValue.object(fields)
        // Avoid predictable 1.8 KB R2 metadata failures for unusually long artist lists.
        guard let bytes=try? JSONEncoder().encode(value),bytes.count<1300 else { return nil }
        return value
    }
}

public struct MetadataChange:Identifiable,Equatable,Sendable{
    public var id:String{track.id}
    public let track:Track
    public var edit:CatalogMetadataEdit
    public init(track:Track,edit:CatalogMetadataEdit){self.track=track;self.edit=edit}
}
public enum CatalogMaintenancePlan{
    /// Preserve names, including AC/DC and names containing '&'. Canonicalize
    /// only spelling variants of complete confirmed credits.
    public static func canonical(_ rows:[Track])->[MetadataChange]{
        var counts:[String:[String:Int]]=[:]
        for t in rows where !t.isLocal{
            for name in (t.artists ?? [])+[t.albumArtist].compactMap({$0}) where !name.folded.isEmpty{
                counts[name.folded,default:[:]][name,default:0]+=1
            }
        }
        let labels=counts.compactMapValues{pairs in pairs.keys.sorted{a,b in
            let x=pairs[a] ?? 0,y=pairs[b] ?? 0
            return x==y ? a<b:x>y
        }.first}
        return rows.compactMap{t in
            guard !t.isLocal,let names=t.artists,!names.isEmpty else{return nil}
            var edit=CatalogMetadataEdit(t),seen=Set<String>()
            edit.includeAlbum=false
            edit.artists=names.map{labels[$0.folded] ?? $0}.filter{seen.insert($0.folded).inserted}
            edit.albumArtist=labels[edit.albumArtist.folded] ?? edit.albumArtist
            guard edit.artists != names || edit.albumArtist != t.albumArtist,edit.request != nil else{return nil}
            return MetadataChange(track:t,edit:edit)
        }
    }
    public static func legacy(_ rows:[Track])->[MetadataChange]{
        rows.compactMap{t in
            guard !t.isLocal,(t.metadataVersion ?? 0)<1 || t.artists?.isEmpty != false else{return nil}
            var edit=CatalogMetadataEdit(t);edit.includeAlbum=false
            return edit.request == nil ? nil:MetadataChange(track:t,edit:edit)
        }
    }
    public static func matchesOriginal(_ prior:Track,_ current:Track)->Bool{
        prior.id==current.id && prior.title==current.title && prior.artist==current.artist &&
        prior.artists==current.artists && prior.albumKey==current.albumKey && prior.trackNumber==current.trackNumber &&
        prior.discNumber==current.discNumber && prior.coverKey==current.coverKey && prior.source==current.source
    }
    public static func albumPatch(_ track:Track,name:String?,coverKey:String?)->JSONValue?{
        var fields:[String:JSONValue]=["fromAlbum":.string(track.album.flatMap{$0.isEmpty ? nil:$0} ?? "Sencillos"),"fromArtist":.string(track.albumArtist ?? track.artists?.first ?? track.artist)]
        if let name{
            let text=name.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty,text.utf16.count<=120 else{return nil};fields["name"] = .string(text)
        }
        if let coverKey{
            guard coverKey.range(of:"^music/covers/shared/[a-f0-9]{64}\\.jpg$",options:.regularExpression) != nil else{return nil}
            fields["coverKey"] = .string(coverKey)
        }
        return fields.count>2 ? .object(["albumEdit":.object(fields)]):nil
    }
}
public struct AlbumRelease:Identifiable,Equatable,Sendable{
    public struct Song:Equatable,Sendable{
        public let title:String
        public let artists:[String]
        public let duration:Double
        public let disc,number:Int
    }
    public let id:String,source:String,title:String,artists:[String],date:String,rawID:String
    public let artwork:String?
    public let count:Int
    public let tracks:[Song]
    public init?(_ raw:JSONValue,source:String){
        guard ["itunes","deezer","musicbrainz"].contains(source),let key=raw["id"].string,!key.isEmpty,key.count<100,
              let title=raw["title"].string,!title.isEmpty else{return nil}
        self.source=source;rawID=key;id=source+"|"+key;self.title=title
        artists=raw["artists"].array?.compactMap(\.string) ?? []
        date=raw["date"].string ?? "";artwork=raw["artwork"].string
        count=Int(min(10000,max(0,raw["trackCount"].number.flatMap{$0.isFinite ? $0:nil} ?? 0)))
        tracks=(raw["media"].array ?? []).prefix(100).flatMap{medium->[Song] in
            let disc=medium["position"].number ?? 1
            guard disc.isFinite,(1...999).contains(disc)else{return []}
            return (medium["tracks"].array ?? []).prefix(999).compactMap{track in
                guard let title=track["title"].string,!title.isEmpty,let n=track["position"].number,n.isFinite,(1...999).contains(n),
                      let length=track["length"].number,length.isFinite,length>0,length<=86_400_000 else{return nil}
                return Song(title:title,artists:track["artists"].array?.compactMap(\.string) ?? [],duration:length/1000,disc:Int(disc),number:Int(n))
            }
        }
    }
    public func isAlbum(_ name:String,artist:String)->Bool{title.folded==name.folded && artists.contains{$0.folded==artist.folded}}
    public func match(_ rows:[Track])->[MetadataChange]{
        func key(_ title:String)->String{
            title.folded.replacingOccurrences(of:"[’‘]",with:"'",options:.regularExpression)
                .replacingOccurrences(of:"[–—]",with:"-",options:.regularExpression)
                .replacingOccurrences(of:"\\s*[\\[(]\\s*(?:feat\\.?|ft\\.?|featuring)\\s+.*?[\\])]\\s*$|\\s+(?:feat\\.?|ft\\.?|featuring)\\s+.+$|\\.+$",with:"",options:.regularExpression)
                .trimmingCharacters(in:.whitespacesAndNewlines)
        }
        var matches:[(Track,Song)]=[]
        for t in rows where !t.isLocal && t.duration>0 && t.artists?.isEmpty==false{
            let names=Set((t.artists ?? []).map(\.folded)+[t.artist.folded])
            let hits=tracks.filter{x in
                key(x.title)==key(t.title) && abs(x.duration-t.duration)<=max(5,t.duration*0.025) &&
                (x.artists.isEmpty || x.artists.contains{names.contains($0.folded)})
            }
            if hits.count==1{matches.append((t,hits[0]))}
        }
        let counts=Dictionary(grouping:matches,by:{String($0.1.disc)+":"+String($0.1.number)})
        return matches.compactMap{t,x in
            guard counts[String(x.disc)+":"+String(x.number)]?.count==1 else{return nil}
            var edit=CatalogMetadataEdit(t);edit.includeAlbum=false;edit.trackNumber=x.number;edit.discNumber=x.disc
            guard edit.request != nil else{return nil}
            return MetadataChange(track:t,edit:edit)
        }
    }
}
