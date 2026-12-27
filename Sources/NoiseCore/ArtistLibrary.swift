import Foundation

public struct ArtistAlbumGroup:Identifiable,Sendable{
    public let id:String,title:String,year:Int,tracks:[Track]
}
/// Release classification mirrors the web catalog. Partial local albums are not
/// inferred to be singles just because only one track is available.
public enum ArtistReleaseKind:String,CaseIterable,Sendable {
    case album,ep,single,unknown
    public static func classify(type:String?,title:String,count:Int?,spotify:Bool=false)->Self{
        let raw=(type ?? "").folded.trimmingCharacters(in:.whitespacesAndNewlines)
        let name=title.folded.trimmingCharacters(in:.whitespacesAndNewlines)
        let ep=name.range(of:"(^|[\\s(–—-])ep[)\\s]*$",options:.regularExpression) != nil
        let single=name.range(of:"(^|[\\s(–—-])(single|sencillo)[)\\s]*$",options:.regularExpression) != nil
        switch raw{
        case "ep","extended play":return .ep
        case "album","compilation":return .album
        case "single":return ep || (spotify && (4...6).contains(count ?? 0)) ? .ep:.single
        default:if ep{return .ep};if single{return .single}
        }
        if count==1{return .single}
        if (count ?? 0)>=7{return .album}
        return .unknown
    }
    public static func local(_ group:ArtistAlbumGroup)->Self{
        for track in group.tracks{
            let kind=classify(type:track.releaseType,title:group.title,count:track.releaseTrackCount,spotify:track.releaseTypeFromSpotify==true)
            if kind != .unknown{return kind}
        }
        return classify(type:nil,title:group.title,count:group.tracks.count>=7 ? group.tracks.count:nil)
    }
}
public struct ArtistReleaseCard:Identifiable,Sendable {
    public let local:ArtistAlbumGroup?, remote:StoreItem?
    public var id:String{local.map{"local:"+$0.id} ?? "remote:"+(remote?.id ?? "")}
    public var title:String{remote?.title ?? local?.title ?? ""}
    public var year:Int{remote?.releaseYear ?? local?.year ?? 0}
    public var kind:ArtistReleaseKind{
        if let remote,remote.releaseKind != .unknown{return remote.releaseKind}
        return local.map(ArtistReleaseKind.local) ?? .unknown
    }
    public var completeLocal:Bool{
        guard let local,let count=remote?.trackCount,count>0 else{return remote==nil && local != nil}
        return local.tracks.count==count
    }
    /// Match only an unambiguous same-title, same-artist release. Keep local
    /// editions and remote variants separate when their years conflict.
    public static func merge(local:[ArtistAlbumGroup],remote:[StoreItem],artist:String)->[Self]{
        var used=Set<String>(),seen=Set<String>()
        let releases=remote.filter{$0.kind == .album && seen.insert($0.id).inserted}
        let byTitle=Dictionary(grouping:releases,by:{identity($0.title)})
        var cards=local.map{group -> Self in
            let candidates=(byTitle[identity(group.title)] ?? []).filter{
                !used.contains($0.id) && ($0.artist.isEmpty || identity($0.artist)==identity(artist)) &&
                ($0.releaseYear==nil || group.year==0 || $0.releaseYear==group.year)
            }
            let match=candidates.count==1 ? candidates.first:nil
            if let match{used.insert(match.id)}
            return .init(local:group,remote:match)
        }
        cards += releases.filter{!used.contains($0.id)}.map{.init(local:nil,remote:$0)}
        return cards.sorted{a,b in
            if a.year != b.year{return a.year>b.year}
            let order=a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id<b.id:order == .orderedAscending
        }
    }
    public static func identity(_ text:String)->String{
        text.precomposedStringWithCompatibilityMapping.folded
            .replacingOccurrences(of:"[\\u200B-\\u200D\\uFEFF]",with:"",options:.regularExpression)
            .replacingOccurrences(of:"[‘’]",with:"'",options:.regularExpression)
            .replacingOccurrences(of:"[–—]",with:"-",options:.regularExpression)
            .split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
    }
}
public enum ArtistLibrary{
    public static func albumYear(_ rows:[Track])->Int{
        var counts:[Int:Int]=[:]
        for track in rows{if let y=track.year,(1800...2100).contains(y){counts[y,default:0]+=1}}
        return counts.sorted{$0.value != $1.value ? $0.value>$1.value:$0.key<$1.key}.first?.key ?? 0
    }
    public static func groups(_ rows:[Track])->[ArtistAlbumGroup]{
        Dictionary(grouping:rows,by:\.albumKey).compactMap{key,tracks in
            guard let first=tracks.first else{return nil}
            let sorted=tracks.sorted{a,b in
                let da=a.discNumber ?? 1,db=b.discNumber ?? 1,ta=a.trackNumber ?? 0,tb=b.trackNumber ?? 0
                if da != db{return da<db};if ta != tb{return ta<tb}
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
            return ArtistAlbumGroup(id:key,title:first.albumLabel,year:albumYear(tracks),tracks:sorted)
        }.sorted{a,b in
            if a.year != b.year{return a.year>b.year}
            let order=a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id<b.id:order == .orderedAscending
        }
    }
    public static func split(_ rows:[Track],artist:String)->(own:[ArtistAlbumGroup],appears:[ArtistAlbumGroup]){
        let all=groups(rows)
        let own=all.filter{($0.tracks[0].albumArtist ?? $0.tracks[0].artist).folded==artist.folded}
        let ids=Set(own.map(\.id))
        return (own,all.filter{!ids.contains($0.id)})
    }
    public static func featuredArtist(_ query:String,tracks:[Track])->String?{
        let key=query.folded.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !key.isEmpty else{return nil}
        let names=Set(tracks.flatMap{$0.artists?.isEmpty==false ? $0.artists!:[$0.artist]})
        let matches=names.filter{$0.folded==key || $0.folded.hasPrefix(key+" ") || $0.folded.contains(key)}
        return matches.sorted{a,b in
            func rank(_ name:String)->Int{let n=name.folded;return n==key ? 3:n.hasPrefix(key) ? 2:1}
            if rank(a) != rank(b){return rank(a)>rank(b)}
            if a.count != b.count{return a.count<b.count};return a.localizedStandardCompare(b) == .orderedAscending
        }.first
    }
    public static func highlights(_ tracks:[Track],stats:[ListeningStat],recent:[String])->(title:String,shown:[Track]){
        var seen=Set<String>(),scores:[String:(Int,Double)]=[:],recency:[String:Int]=[:]
        let unique=tracks.filter{seen.insert($0.id).inserted}
        for row in stats where seen.contains(row.id){let old=scores[row.id] ?? (0,0);scores[row.id]=(old.0+row.plays,old.1+row.seconds)}
        for (i,id) in recent.enumerated() where recency[id]==nil{recency[id]=i}
        let ordered=unique.sorted{a,b in
            let x=scores[a.id] ?? (0,0),y=scores[b.id] ?? (0,0)
            if x.0 != y.0{return x.0>y.0};if x.1 != y.1{return x.1>y.1}
            let i=recency[a.id] ?? Int.max,j=recency[b.id] ?? Int.max
            if i != j{return i<j}
            if (a.createdAt ?? "") != (b.createdAt ?? ""){return (a.createdAt ?? "")>(b.createdAt ?? "")}
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        let shown=Array(ordered.prefix(5))
        return (scores.values.contains{$0.0>0 || $0.1>0} ? "Más escuchadas":shown.contains{recency[$0.id] != nil} ? "Escuchadas recientemente":"Añadidas recientemente",shown)
    }
}
public struct SearchHistory:Codable,Sendable{
    public private(set) var terms:[String]=[]
    public init(){}
    public mutating func remember(_ value:String){
        let term=String(value.trimmingCharacters(in:.whitespacesAndNewlines).prefix(150))
        guard !term.isEmpty else{return}
        terms.removeAll{$0.folded==term.folded};terms.insert(term,at:0);terms=Array(terms.prefix(20))
    }
    public mutating func remove(_ term:String?=nil){
        if let term{terms.removeAll{$0.folded==term.folded}}else{terms=[]}
    }
}
