import Foundation

/// Native port of the PWA's exact-first music search. Metadata identity remains
/// separate from search normalization (punctuation is a word boundary).
public struct MusicSearchQuery{
    struct Field:Sendable{let value:String,words:[String]}
    public let key:String
    private let terms:[String],limits:[Int],numeric:[Bool]
    private var memo:[[String:Int]]
    public var canFuzzy:Bool{limits.contains{$0>0}}
    public static func normalize(_ input:String)->String{
        input.decomposedStringWithCompatibilityMapping
            .replacingOccurrences(of:#"\p{M}+"#,with:"",options:.regularExpression)
            .lowercased().replacingOccurrences(of:#"[^\p{L}\p{N}]+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespaces)
    }
    public init(_ input:String){
        key=Self.normalize(String(input.prefix(150)))
        var seen=Set<String>();terms=key.split(separator:" ").map(String.init).filter{seen.insert($0).inserted}
        limits=terms.map{word in
            let length=word.utf16.count
            return length>=4 && length<=48 && word.range(of:#"^\p{L}+$"#,options:.regularExpression) != nil ? (length>=8 ? 2:1):0
        }
        numeric=terms.map{$0.range(of:#"^\p{N}+$"#,options:.regularExpression) != nil}
        memo=terms.map{_ in [:]}
    }
    static func fields(_ input:[String])->[Field]{
        var seen=Set<String>()
        return input.map(normalize).filter{!$0.isEmpty && seen.insert($0).inserted}.map{value in
            var words=Set<String>();return Field(value:value,words:value.split(separator:" ").map(String.init).filter{words.insert($0).inserted})
        }
    }
    private static func near(_ a:String,_ b:String,limit:Int)->Bool{
        let a=Array(a.utf16),b=Array(b.utf16),n=b.count,inf=limit+1
        guard abs(a.count-n)<=limit else{return false}
        var prev2=Array(repeating:inf,count:n+1),prev=prev2
        for j in 0...min(n,limit){prev[j]=j}
        for i in 1...a.count{
            var curr=Array(repeating:inf,count:n+1)
            if i<=limit{curr[0]=i}
            let lo=max(1,i-limit),hi=min(n,i+limit)
            if lo<=hi{
                for j in lo...hi{
                    var d=min(prev[j]+1,curr[j-1]+1,prev[j-1]+(a[i-1]==b[j-1] ? 0:1))
                    if i>1,j>1,a[i-1]==b[j-2],a[i-2]==b[j-1]{d=min(d,prev2[j-2]+1)}
                    curr[j]=min(inf,d)
                }
            }
            prev2=prev;prev=curr
        }
        return prev[n]<=limit
    }
    private mutating func match(_ term:String,_ word:String,index:Int,fuzzy:Bool)->Int{
        if word==term{return 12}
        if word.hasPrefix(term){return 8}
        if !numeric[index],word.contains(term){return 4}
        let limit=limits[index]
        guard fuzzy,limit>0,word.utf16.count<=50,abs(term.utf16.count-word.utf16.count)<=limit else{return 0}
        if let hit=memo[index][word]{return hit}
        let hit=Self.near(term,word,limit:limit) ? 2:0
        if memo[index].count<4096{memo[index][word]=hit};return hit
    }
    mutating func score(_ fields:[Field],fuzzy:Bool=false)->Double{
        guard !terms.isEmpty else{return 1}
        guard !fields.isEmpty else{return 0}
        var phrase=0
        for (j,field) in fields.enumerated(){
            let weight=j==0 ? 6:j==1 ? 3:0,f=field.value
            phrase=max(phrase,f==key ? 120+weight:f.hasPrefix(key) ? 85+weight:f.contains(key) ? 60+weight:0)
        }
        if phrase>0{return Double(phrase)}
        var total=0
        for (i,term) in terms.enumerated(){
            var best=0
            for (j,field) in fields.enumerated(){
                for word in field.words{let hit=match(term,word,index:i,fuzzy:fuzzy);if hit>0{best=max(best,hit+(j==0 ? 2:j==1 ? 1:0))}}
                if best==14{break}
            }
            if best==0{return 0};total+=best
        }
        return 10+Double(total)/Double(terms.count)
    }
    public mutating func rankName(_ name:String,fuzzy:Bool=false)->Double{score(Self.fields([name]),fuzzy:fuzzy)}
    public mutating func rankNames<T>(_ input:[T],label:(T)->String)->[T]{
        var ranked:[(Int,Double)]=[]
        for fuzzy in [false,true]{
            for (i,row) in input.enumerated(){let value=rankName(label(row),fuzzy:fuzzy);if value>0{ranked.append((i,value))}}
            if !ranked.isEmpty || !canFuzzy{break}
        }
        return ranked.sorted{a,b in a.1==b.1 ? a.0<b.0:a.1>b.1}.map{input[$0.0]}
    }
}
public struct MusicSearchIndex:Sendable{
    private struct Entry:Sendable{let track:Track,fields:[MusicSearchQuery.Field]}
    private let entries:[Entry]
    public init(_ tracks:[Track],previous:MusicSearchIndex?=nil){
        let old=Dictionary((previous?.entries ?? []).map{($0.track.id,$0)},uniquingKeysWith:{_,new in new})
        func values(_ t:Track)->[String]{
            var result=[t.title,t.artist,t.album ?? "",t.albumArtist ?? ""]
            result += t.artists?.isEmpty==false ? t.artists!:[t.artist]
            result += t.tags ?? []
            result += t.genres ?? []
            return result
        }
        entries=tracks.filter{$0.visible != false}.map{t in
            let fields=values(t)
            if let previous=old[t.id],values(previous.track)==fields{return Entry(track:t,fields:previous.fields)}
            return Entry(track:t,fields:MusicSearchQuery.fields(fields))
        }
    }
    public func search(_ text:String,allowed:Set<String>?=nil)->[Track]{
        var query=MusicSearchQuery(text),ranked:[(Int,Double)]=[]
        for fuzzy in [false,true]{
            for (i,entry) in entries.enumerated() where allowed?.contains(entry.track.id) != false{
                let rank=query.score(entry.fields,fuzzy:fuzzy);if rank>0{ranked.append((i,rank))}
            }
            if !ranked.isEmpty || !query.canFuzzy{break}
        }
        return ranked.sorted{a,b in a.1==b.1 ? a.0<b.0:a.1>b.1}.map{entries[$0.0].track}
    }
}
public struct SearchCollection:Identifiable,Sendable{
    public enum Kind:String,Sendable{case artist="Artista",album="Álbum",genre="Género"}
    public let key:String,label:String,kind:Kind
    public private(set) var tracks:[Track]
    public var id:String{kind.rawValue+":"+key}
    public static func groups(_ rows:[Track],kind:Kind)->[SearchCollection]{
        var result:[SearchCollection]=[],positions:[String:Int]=[:]
        for row in rows{
            let labels:[(String,String)]
            switch kind{
            case .artist:labels=(row.artists?.isEmpty==false ? row.artists!:[row.artist]).map{($0.folded,$0)}
            case .album:labels=[(row.albumKey,row.albumLabel)]
            case .genre:labels=(row.genres ?? []).filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.count<=100}.map{let t=$0.trimmingCharacters(in:.whitespacesAndNewlines);return (t.folded,t)}
            }
            var seen=Set<String>()
            for (key,label) in labels where !key.isEmpty && seen.insert(key).inserted{
                if let index=positions[key]{result[index].tracks.append(row)}
                else{positions[key]=result.count;result.append(.init(key:key,label:label,kind:kind,tracks:[row]))}
            }
        }
        return result
    }
    public static func featured(_ term:String,groups:[SearchCollection])->SearchCollection?{
        var query=MusicSearchQuery(term)
        guard !query.key.isEmpty else{return nil}
        var ranked:[(SearchCollection,Double)]=[]
        for fuzzy in [false,true]{
            for group in groups{let score=query.rankName(group.label,fuzzy:fuzzy);if score>0{ranked.append((group,score))}}
            if !ranked.isEmpty || !query.canFuzzy{break}
        }
        if let exact=ranked.first(where:{$0.0.kind == .artist && $0.0.label.folded==term.folded.trimmingCharacters(in:.whitespacesAndNewlines)}){return exact.0}
        return ranked.sorted{a,b in a.1==b.1 ? a.0.label.localizedStandardCompare(b.0.label) == .orderedAscending:a.1>b.1}.first?.0
    }
}


/// PWA search exposes an incremental 40-item window per section rather than
/// mounting an unbounded list of artwork and track controls.
public enum SearchWindow{
    public static let initial=40
    public static func next(_ current:Int)->Int{max(initial,min(100000,current)+initial)}
    public static func more(_ limit:Int,counts:[Int])->Bool{(counts.max() ?? 0)>limit}
}
