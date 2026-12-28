import Foundation

public struct AutoplayTuning:Codable,Equatable,Sendable{
    public var artistSimilarity:Double=60,genreSimilarity:Double=65,continuity:Double=70,variety:Double=65,discovery:Double=40
    public var enabled=true
    public init(){}
    public var normalized:AutoplayTuning{
        var t=self;t.artistSimilarity=MixPlan.clamp(t.artistSimilarity,0,100);t.genreSimilarity=MixPlan.clamp(t.genreSimilarity,0,100)
        t.continuity=MixPlan.clamp(t.continuity,0,100);t.variety=MixPlan.clamp(t.variety,0,100);t.discovery=MixPlan.clamp(t.discovery,0,100);return t
    }
}
/// Shared sparse musical graph. Flow uses taste and continuity; radio admits
/// candidates independently of personal taste and never moves its root merely
/// because an automatic selection has started.
public struct DiscoveryGraph:Sendable{
    struct Profile:Sendable{
        var track:Track,names:[String],main:String,album:String,raw:[String],styles:[String]
        var id:String{track.id}
    }
    struct Artist:Sendable{
        var tracks:[String]=[],albums:Set<String>=[],styles:[String:Double]=[:],links:[String:Double]=[:],label=""
    }
    struct Album:Sendable{var styles:[String:Double]=[:]}
    struct Style:Sendable{var score:Double,raw:Double,best:Double,confidence:Double}
    struct Audio:Sendable{
        var score:Double?
        var strong:Int
        var year:Double?
        init(score:Double?,strong:Int,year:Double?){self.score=score;self.strong=strong;self.year=year}
    }
    struct Candidate:Sendable{var p:Profile,score:Double,musical:Double,affinity:Double,quality:Double}
    public struct Connection:Identifiable,Sendable{
        public var id:String,label:String,track:Track,shared:Int,affinity:Double,genres:[String]
    }
    private var rows:[String:Profile]=[:],artists:[String:Artist]=[:],albums:[String:Album]=[:],genreCounts:[String:Double]=[:]
    private var learned:[String:Double]=[:],peak:Double=0
    private var cueMemo:[String:String?]=[:],sceneMemo:[String:String?]=[:],subtypeMemo:[String:Set<String>]=[:]
    private var artistScenes:[String:[String:Double]]=[:],albumScenes:[String:[String:Double]]=[:],artistCues:[String:[String:Double]]=[:],labelCues:[String:[String:Double]]=[:]
    private static let broad=Set("latin|music|musica|world|world music|popular music|pop|latin pop|pop latin|pop latino|pop latina|mexican pop|pop mexicano|spanish pop|pop espanol|pop en espanol|pop en castellano|regional mexican|urbano latino|latin urban|latin music|musica popular|urban|urbano|latino|latin american music|musica urbana|mainstream pop|popular|mexican music".components(separatedBy:"|"))
    private static let romantic=Set("bolero|boleros|balada|baladas|balada romantica|baladas romanticas|balada latina|balada pop|balada en espanol|latin ballad|latin ballads|romantic ballad|romantic ballads|pop romantico|musica romantica|cancion romantica|cancion melodica|latin romantic|romantica|romantico".components(separatedBy:"|"))
    private static let aliases=["hip hop rap":"hip hop","rap hip hop":"hip hop","hiphop":"hip hop","rap":"hip hop","regueton":"reggaeton","r b":"rnb","r and b":"rnb","rhythm and blues":"rnb","latin music":"latin","musica latina":"latin","electronica":"electronic","musica electronica":"electronic","electronic music":"electronic","regional mexicano":"regional mexican","regional mexicana":"regional mexican","reggaeton mexa":"reggaeton mexicano","regueton mexicano":"reggaeton mexicano","banda sinaloense":"banda","corrido":"corridos","corrido tumbado":"corridos tumbados"]
    private static let families:[[String]]=[
        ["latin romantic ballad","trova","cancion melodica"],
        ["reggaeton","reggaeton mexicano","dembow","perreo","latin trap","trap latino","reggaeton chileno","reggaeton colombiano"],
        ["banda","norteno","corridos","corridos tumbados","regional mexican","mariachi","sierreno","grupera","duranguense","tejano"],
        ["rock","alternative rock","indie rock","rock en espanol","rock latino","pop rock","punk","emo","grunge","pop punk","punk rock"],
        ["metal","heavy metal","hard rock","metalcore","nu metal","thrash metal","death metal"],
        ["hip hop","trap","drill","boom bap","rap mexicano","hip hop latino"],
        ["rnb","soul","neo soul","funk"],
        ["house","techno","electronic","dance","trance","edm","drum and bass","dubstep","hardstyle"],
        ["salsa","merengue","bachata","cumbia","tropical","cumbia mexicana","cumbia sonidera"],
        ["jazz","swing","bebop","blues","bossa nova"],["classical","piano","orchestral","opera","baroque"],
        ["indie pop","dream pop","synthpop","electropop","k pop","dance pop","art pop"],["folk","country","bluegrass","americana","acoustic"]
    ]
    private static let familyMap:[String:Set<Int>]={
        var result:[String:Set<Int>]=[:]
        for (i,family) in DiscoveryGraph.families.enumerated(){for tag in family{result[tag,default:[]].insert(i)}}
        return result
    }()
    private static let generic=Set(["hip hop","reggaeton","trap","latin urban","urbano latino","latin trap","trap latino"])
    static func words(_ value:String)->[String]{value.folded.components(separatedBy:CharacterSet.alphanumerics.inverted).filter{!$0.isEmpty}}
    static func compact(_ value:String)->String{words(value).joined()}
    static func genre(_ value:String)->String{let key=words(value).joined(separator:" ");return aliases[key] ?? key}
    static func canonical(_ value:String)->String{romantic.contains(value) ? "latin romantic ballad":value}
    static func unique(_ values:[String])->[String]{var seen=Set<String>();return values.filter{!$0.isEmpty && seen.insert($0).inserted}}
    public static func creditedArtists(_ t:Track)->[String]{
        unique((t.artists?.isEmpty==false ? t.artists!:[t.artist]).map(compact).filter{$0 != "desconocido"})
    }
    private static func info(_ t:Track)->Profile{
        let names=creditedArtists(t),main=names.first ?? "",album=compact(t.album ?? "")
        let valid = !album.isEmpty && !["sencillos","sencillo","singles","unknown","desconocido","album","disco"].contains(album)
        let raw=unique((t.genres ?? []).map(genre)),styles=unique(raw.map(canonical).filter{!broad.contains($0)})
        return Profile(track:t,names:names,main:main,album:PlaylistMix.key(main,valid ? album:t.id),raw:raw,styles:styles)
    }
    private static func key(_ a:String,_ b:String)->String{a<b ? PlaylistMix.key(a,b):PlaylistMix.key(b,a)}
    private static func related(_ a:String,_ b:String)->Bool{a==b || (" "+a+" ").contains(" "+b+" ") || (" "+b+" ").contains(" "+a+" ")}
    private static func tax(_ a:String,_ b:String)->Double{
        if a==b{return 1};if broad.contains(a) || broad.contains(b){return 0}
        let x=familyMap[a] ?? [],y=familyMap[b] ?? []
        if !x.isDisjoint(with:y){return related(a,b) ? 0.82:0.68}
        return (x.isEmpty || y.isEmpty) && related(a,b) ? 0.76:0
    }
    private func pair(_ a:String,_ b:String)->Double{max(Self.tax(a,b),learned[Self.key(a,b)] ?? 0)}
    public init(catalog:[Track]){
        var pairs:[String:Double]=[:]
        for track in catalog where !track.id.isEmpty && track.visible != false && rows[track.id]==nil{
            guard !Task.isCancelled else{return}
            let p=Self.info(track);rows[p.id]=p
            peak=max(peak,track.audioMetadata?.rank ?? 0)
            let names=track.artists?.isEmpty==false ? track.artists!:[track.artist]
            for (i,key) in p.names.enumerated(){
                var a=artists[key] ?? Artist();a.tracks.append(p.id)
                if i==0{a.albums.insert(p.album)}
                if a.label.isEmpty{a.label=names.indices.contains(i) ? names[i]:key}
                for other in p.names where other != key{a.links[other,default:0]+=1}
                artists[key]=a
            }
            var album=albums[p.album] ?? Album()
            for genre in p.styles{album.styles[genre,default:0]+=1;genreCounts[genre,default:0]+=1}
            albums[p.album]=album
            for i in p.styles.indices{for j in p.styles.indices where j>i{
                let a=p.styles[i],b=p.styles[j],x=Self.familyMap[a] ?? [],y=Self.familyMap[b] ?? []
                if !x.isEmpty,!y.isEmpty,x.isDisjoint(with:y){continue};pairs[Self.key(a,b),default:0]+=1
            }}
            if let scene=Self.recordingScene(p){artistScenes[p.main,default:[:]][scene,default:0]+=1;albumScenes[p.album,default:[:]][scene,default:0]+=1}
            if let (cue,weight)=Self.directCue(p){
                let group=Self.cueGroup(cue);artistCues[p.main,default:[:]][group,default:0]+=weight
                let label=Self.label(p);if !label.isEmpty{labelCues[label,default:[:]][group,default:0]+=weight}
            }
        }
        for key in Array(artists.keys){
            guard !Task.isCancelled else{return}
            guard var a=artists[key] else{continue}
            for id in a.albums{if let styles=albums[id]?.styles{let peak=max(1,styles.values.max() ?? 1);for (g,n) in styles{a.styles[g,default:0]+=n/peak}}}
            artists[key]=a
        }
        for (key,n) in pairs where n>=2{
            guard !Task.isCancelled else{return}
            guard let pair=try? JSONDecoder().decode([String].self,from:Data(key.utf8)),pair.count==2 else{continue}
            let value=n/sqrt(max(1,(genreCounts[pair[0]] ?? 1)*(genreCounts[pair[1]] ?? 1)))
            if value>=0.18{learned[key]=min(0.65,0.38+0.28*value)}
        }
        for p in rows.values{
            guard !Task.isCancelled else{return}
            let value=cue(p);cueMemo.updateValue(value,forKey:p.id)
        }
        for p in rows.values{
            guard !Task.isCancelled else{return}
            let value=scene(p);sceneMemo.updateValue(value,forKey:p.id);subtypeMemo[p.id]=subtype(p)
        }
    }
    private func profile(_ p:Profile)->[String]{
        if !p.styles.isEmpty{return p.styles}
        if let al=albums[p.album],!al.styles.isEmpty{return al.styles.keys.sorted()}
        return artists[p.main]?.styles.keys.sorted() ?? []
    }
    private func radioProfile(_ p:Profile)->([String],Double){
        if !p.styles.isEmpty{return (p.styles,1)}
        let al=albums[p.album]?.styles
        let source=al?.isEmpty==false ? al!:artists[p.main]?.styles ?? [:]
        let tags=source.sorted{if $0.value != $1.value{return $0.value>$1.value};return $0.key<$1.key}.prefix(4).map(\.key)
        return (tags,al?.isEmpty==false ? 0.78:0.62)
    }
    private func affinity(_ x:[String],_ y:[String])->Double?{
        guard !x.isEmpty,!y.isEmpty else{return nil}
        let left=x.map{a in y.map{pair(a,$0)}.max() ?? 0},right=y.map{b in x.map{pair($0,b)}.max() ?? 0}
        let best=left.max() ?? 0;guard best>0 else{return 0}
        return 0.75*best+0.25*min(left.reduce(0,+)/Double(x.count),right.reduce(0,+)/Double(y.count))
    }
    private func radioStyle(_ a:Profile,_ b:Profile)->Style?{
        let (x,xc)=radioProfile(a),(y,yc)=radioProfile(b)
        guard !x.isEmpty,!y.isEmpty else{return nil}
        func mean(_ from:[String],_ to:[String])->Double{
            var sum=0.0,weight=0.0
            for g in from{let w=1+min(3,log1p(Double(rows.count)/max(1,genreCounts[g] ?? 1)));weight+=w;sum+=w*(to.map{pair(g,$0)}.max() ?? 0)}
            return weight>0 ? sum/weight:0
        }
        let l=mean(x,y),r=mean(y,x),best=x.flatMap{g in y.map{pair(g,$0)}}.max() ?? 0,confidence=min(xc,yc)
        return Style(score:(0.62*min(l,r)+0.23*max(l,r)+0.15*best)*confidence,raw:min(l,r),best:best,confidence:confidence)
    }
    private func relations(_ root:[String],depth:Int)->[String:Double]{
        var scores=Dictionary(uniqueKeysWithValues:root.map{($0,1.0)}),front=scores
        for hop in 0..<depth{
            var next:[String:Double]=[:]
            for (key,weight) in front{for (name,count) in artists[key]?.links ?? [:]{
                let w=weight*(0.76+0.16*min(1,log1p(count)/2))*(hop>0 ? 0.68:1)
                if w>(scores[name] ?? 0){scores[name]=w;next[name]=max(next[name] ?? 0,w)}
            }}
            front=next;if front.isEmpty{break}
        };return scores
    }
    private func audio(_ a:Profile,_ b:Profile)->Audio{
        let x=a.track.audioMetadata ?? TrackAudioMetadata(),y=b.track.audioMetadata ?? TrackAudioMetadata()
        var sum=0.0,weight=0.0,strong=0
        func add(_ a:Double?,_ b:Double?,_ w:Double,_ span:Double,_ core:Bool=true){
            if let a,let b{sum+=w*max(0,1-abs(a-b)/span);weight+=w;if core{strong+=1}}
        }
        add(x.energy,y.energy,2,0.65);add(x.danceability,y.danceability,1.2,0.65);add(x.valence,y.valence,1,0.75);add(x.acousticness,y.acousticness,1,0.75);add(x.gain,y.gain,0.35,15,false)
        if let a=x.bpm,let b=y.bpm,a>0,b>0{let log=log2(a/b),dist=min(abs(log),abs(log-1),abs(log+1));sum+=1.5*max(0,1-dist/0.45);weight+=1.5;strong+=1}
        let year:Double?
        if let a=a.track.year,let b=b.track.year{year=max(0,1-Double(abs(a-b))/25)}else{year=nil}
        return Audio(score:weight>0 ? sum/weight:nil,strong:strong,year:year)
    }
    private func same(_ a:Profile,_ b:Profile)->Bool{a.names.contains{b.names.contains($0)}}
    private func flowLink(_ a:Profile?,_ b:Profile)->Double?{
        guard let a else{return nil}
        var genre=affinity(a.styles,b.styles)
        if genre==nil{
            let inherited=affinity(profile(a),profile(b))
            genre=inherited.map{max(same(a,b) ? 0.62:0,$0*0.8)} ?? (same(a,b) ? 0.62:nil)
        }
        if genre==0{return 0}
        let related=a.names.contains{x in b.names.contains{(artists[x]?.links[$0] ?? 0)>0}}
        let x=a.track.audioMetadata?.energy,y=b.track.audioMetadata?.energy
        let delta=x.flatMap{v in y.map{abs($0-v)}}
        let evidence=max(genre ?? 0,a.album==b.album ? 0.86:0,same(a,b) ? 0.68:0,related ? 0.56:0)
        if evidence>=0.48{return min(1,evidence+(delta.map{0.12*(1-$0)} ?? 0))}
        if genre==nil,let delta,delta<=0.18{return 0.56-0.35*delta}
        return genre
    }
    private static func matches(_ text:String,_ pattern:String)->Bool{text.range(of:pattern,options:.regularExpression) != nil}
    private static func scene(_ tags:[String])->String?{
        if tags.contains(where:{matches($0,#"\b(?:regga?eton|regueton|reggaetonero|dembow|perreo|latin trap|trap latin[oa]|trap (?:argentino|mexicano|chileno|colombiano|espanol|puertorriqueno)|latin urban|urban latin|urbano latin[oa]|hip hop latin[oa]|latin hip hop|rap latin[oa]|latin rap|rap (?:mexicano|argentino|espanol|chileno|colombiano|puertorriqueno))\b"#)}){return "latin-urban"}
        if tags.contains(where:{matches($0,#"\b(?:hip hop|trap|drill|boom bap|rap|grime)\b"#)}){return "hip-hop"};return nil
    }
    private static func language(_ p:Profile)->String?{
        let key=(p.track.audioMetadata?.language ?? "").folded.split(whereSeparator:{$0=="-" || $0=="_"}).first.map(String.init) ?? ""
        let aliases=["english":"en","ingles":"en","eng":"en","spanish":"es","espanol":"es","spa":"es","portuguese":"pt","portugues":"pt","por":"pt","french":"fr","frances":"fr","fra":"fr"]
        return aliases[key] ?? (matches(key,#"^[a-z]{2}$"#) ? key:nil)
    }
    private static func label(_ p:Profile)->String{(p.track.audioMetadata?.label ?? "").folded}
    private static func latinTag(_ p:Profile)->Bool{p.raw.contains(where:{matches($0,#"^(?:latin|latino|latin american music|latin pop|pop latino|pop latin[oa]|musica latina)$"#)})}
    private static func latinLabel(_ p:Profile)->Bool{matches(label(p),#"\b(?:latin|latina|latino|latam|chile|argentina|colombia|mexico|puerto rico|brasil|brazil)\b"#)}
    private static func explicitNonLatin(_ p:Profile)->Bool{p.raw.contains{matches($0,#"\b(?:atlanta|southern|east coast|west coast|memphis|detroit|chicago|uk|british|american|us) (?:trap|hip hop|rap|drill)\b"#)}}
    private static func textCue(_ raw:String)->(String,Double)?{
        let value=raw.replacingOccurrences(of:#"\s*[\[(]\s*(?:feat\.?|ft\.?|with|remix|version|deluxe|extended|explicit|radio edit|remaster).*$"#,with:"",options:[.regularExpression,.caseInsensitive])
            .replacingOccurrences(of:#"\b(?:feat|ft)\.?\s+.*$"#,with:"",options:[.regularExpression,.caseInsensitive])
            .replacingOccurrences(of:#"\s*\([^)]*\)\s*$|\s*\|\s*.*$"#,with:"",options:.regularExpression)
        let maps=["en":DiscoveryRecordingWords.en,"es":DiscoveryRecordingWords.es,"pt":DiscoveryRecordingWords.pt]
        var counts=["en":0.0,"es":0.0,"pt":0.0]
        for word in Set(words(value)){let hits=maps.filter{$0.value.contains(word)}.keys;if hits.count==1,let key=hits.first{counts[key,default:0]+=1}}
        if matches(value,#"[ñÑ¿¡]"#){counts["es",default:0]+=2}
        if matches(value,#"[ãõçÃÕÇ]"#){counts["pt",default:0]+=2}
        let ranked=counts.sorted{$0.value>$1.value}
        guard ranked.count>=2,ranked[0].value>=1,ranked[0].value>ranked[1].value else{return nil}
        return (ranked[0].key,ranked[0].value)
    }
    private static func cueGroup(_ cue:String)->String{["es","pt","latin"].contains(cue) ? "latin":cue}
    private static func directCue(_ p:Profile)->(String,Double)?{
        if let lang=language(p){return (lang,5)}
        if latinTag(p) || latinLabel(p) || scene(p.raw)=="latin-urban"{return ("latin",4)}
        let x=textCue(p.track.title),y=textCue(p.track.album ?? "")
        if let x,let y{
            if x.0==y.0{return (x.0,min(4,x.1+y.1))}
            return x.1>y.1+1 ? x:y.1>x.1+1 ? y:nil
        };return x ?? y
    }
    private static func recordingScene(_ p:Profile)->String?{
        let direct=scene(p.raw),lang=language(p)
        if direct=="latin-urban"{return direct}
        if direct=="hip-hop"{
            if lang=="en",explicitNonLatin(p){return direct}
            if latinTag(p) || latinLabel(p) || lang=="es"{return "latin-urban"}
        };return direct
    }
    private static func dominant(_ votes:[String:Double]?,floor:Double=2,share:Double=0.67)->String?{
        guard let votes,let top=votes.max(by:{$0.value<$1.value}),top.value>=floor,top.value/max(1,votes.values.reduce(0,+))>=share else{return nil}
        return top.key
    }
    private func cue(_ p:Profile)->String?{
        if let cached=cueMemo[p.id]{return cached}
        let direct=Self.directCue(p),own=Self.dominant(artistCues[p.main]),label=Self.dominant(labelCues[Self.label(p)])
        let lang=direct.map{Self.cueGroup($0.0)}
        if Self.language(p) != nil{return lang}
        if lang=="latin",(direct?.1 ?? 0)>=2 || own=="latin" || label=="latin"{return "latin"}
        if own=="latin" || label=="latin"{return "latin"}
        if lang=="en" || own=="en" || label=="en"{return "en"};return lang ?? own ?? label
    }
    private func scene(_ p:Profile)->String?{
        if let cached=sceneMemo[p.id]{return cached}
        let direct=Self.recordingScene(p),album=Self.dominant(albumScenes[p.album]),artist=Self.dominant(artistScenes[p.main])
        if direct=="latin-urban" || (direct=="hip-hop" && Self.language(p)=="en" && Self.explicitNonLatin(p)){return direct}
        if album=="latin-urban" || artist=="latin-urban" || (direct=="hip-hop" && cue(p)=="latin"){return "latin-urban"}
        return direct ?? album ?? artist ?? Self.scene(radioProfile(p).0)
    }
    private static func urbanGroup(_ g:String)->String?{
        if matches(g,#"\b(?:perreo|dembow|reggaeton mexicano|reggaeton mexa)\b"#){return "perreo"}
        if matches(g,#"\b(?:latin trap|trap latino|trap latin[oa]|trap (?:argentino|mexicano|chileno|colombiano|espanol|puertorriqueno))\b"#){return "latin-trap"}
        if matches(g,#"\breggaeton chileno\b"#){return "chilean"}
        if matches(g,#"\breggaeton colombiano\b"#){return "colombian"}
        if matches(g,#"\b(?:drill|boom bap|grime|memphis trap|atlanta trap|southern trap)\b"#){return g}
        return nil
    }
    private func subtype(_ p:Profile)->Set<String>{
        if let cached=subtypeMemo[p.id]{return cached}
        let direct=Set(p.styles.compactMap(Self.urbanGroup));if !direct.isEmpty{return direct}
        if !p.styles.isEmpty,!p.styles.allSatisfy({Self.generic.contains($0)}){return []}
        func dominant(_ source:[String:Double]?,floor:Double)->String?{
            var votes:[String:Double]=[:],total=0.0
            for (tag,w) in source ?? [:]{if let key=Self.urbanGroup(tag){votes[key,default:0]+=w;total+=w}else if !Self.generic.contains(tag){total+=w}}
            guard let top=votes.max(by:{$0.value<$1.value}),top.value>=floor,top.value/max(1,total)>=0.75 else{return nil};return top.key
        }
        if let g=dominant(albums[p.album]?.styles,floor:1) ?? dominant(artists[p.main]?.styles,floor:2){return [g]};return []
    }
    private func radioAdmitted(_ root:Profile,_ p:Profile,style:Style?,audio:Audio,album:Bool,primary:Bool,primaryRelation:Double,rootScene:String?,scene:String?,rootCue:String?,englishEvidence:Bool)->Bool{
        let x=subtype(root),y=subtype(p),sameSubtype = !x.isDisjoint(with:y)
        if !x.isEmpty,!y.isEmpty,!sameSubtype{return false}
        let a=radioProfile(root).0,b=radioProfile(p).0
        let exact=a.contains{b.contains($0) && !Self.generic.contains($0)}
        func weighted(_ x:[String],_ y:[String])->Double{x.isEmpty ? 0:x.reduce(0){sum,g in sum+(y.map{Self.tax(g,$0)}.max() ?? 0)}/Double(x.count)}
        let tax=min(weighted(a,b),weighted(b,a)),measured=audio.strong>=2 && (audio.score ?? 0)>=0.8,connected=primary || primaryRelation>=0.76
        if audio.strong>=2,(audio.score ?? 0)<0.45{return false}
        if !x.isEmpty,!sameSubtype,!album,!(connected && measured && (style?.raw ?? 0)>=0.65){return false}
        let generic=(rootScene != nil || scene != nil) && !exact && !sameSubtype && (a+b).contains{Self.generic.contains($0)}
        let english=rootScene=="hip-hop" && scene=="hip-hop" && rootCue=="en" && englishEvidence && (style?.raw ?? 0)>=0.68 && (style?.score ?? 0)>=0.60
        if generic && !album && !connected && !measured && !english{return false}
        return exact || sameSubtype || tax>=0.76 || album || connected || measured || english
    }
    private struct Taste:Sendable{
        var tracks:[String:Double],artists:[String:Double],genres:[String:Double],heard:Set<String>,rank:[String:Int],favorites:Set<String>,dna:PersonalDNA
        var pt:Double,pa:Double,pg:Double
        var has:Bool{!tracks.isEmpty || !favorites.isEmpty || !rank.isEmpty}
    }
    private func taste(stats:[ListeningStat],favorites:[String],recent:[String])->Taste{
        let fav=Set(favorites),rank=Dictionary(recent.prefix(80).enumerated().map{($0.element,$0.offset)},uniquingKeysWith:{min($0,$1)})
        var heard=fav.union(recent),tracks:[String:Double]=[:],artists:[String:Double]=[:],genres:[String:Double]=[:]
        let fmt=DateFormatter();fmt.dateFormat="yyyy-MM-dd";fmt.locale=Locale(identifier:"en_US_POSIX");fmt.timeZone=TimeZone(secondsFromGMT:0)
        let now=stats.map(\.day).max().flatMap{fmt.date(from:$0)} ?? Date()
        var dates:[String:Double]=[:]
        for row in stats where row.seconds>0 || row.plays>0{
            if Task.isCancelled{break}
            heard.insert(row.id)
            let age:Double
            if let cached=dates[row.day]{age=cached}else{age=max(0,now.timeIntervalSince(fmt.date(from:row.day) ?? now)/86400);dates[row.day]=age}
            tracks[row.id,default:0]+=(row.seconds/60+2*Double(row.plays))/(1+age/90)
        }
        for id in Set(tracks.keys).union(fav).union(rank.keys){
            if Task.isCancelled{break}
            guard let p=rows[id]else{continue}
            let listeningWeight = log1p(tracks[id] ?? 0)
            let favoriteWeight: Double = fav.contains(id) ? 2.2 : 0
            let recentWeight: Double = rank[id].map { index in 1.0 / (1.0 + Double(index) / 15.0) } ?? 0
            let w = listeningWeight + favoriteWeight + recentWeight
            for a in p.names{artists[a,default:0]+=w/Double(max(1,p.names.count))}
            let tags=profile(p);for g in tags{genres[g,default:0]+=w/Double(max(1,tags.count))}
        }
        func peak(_ m:[String:Double])->Double{log1p(max(1,m.values.max() ?? 1))}
        return Taste(tracks:tracks,artists:artists,genres:genres,heard:heard,rank:rank,favorites:fav,dna:PersonalDNA(catalog:rows.values.map(\.track),stats:stats.map(\.raw),favorites:favorites),pt:peak(tracks),pa:peak(artists),pg:peak(genres))
    }
    private func tasteScore(_ p:Profile,_ t:Taste)->Double{
        let a=p.names.map{log1p(t.artists[$0] ?? 0)/t.pa}.max() ?? 0,g=profile(p).map{log1p(t.genres[$0] ?? 0)/t.pg}.max() ?? 0
        return 0.43*a+0.34*g+0.15*log1p(t.tracks[p.id] ?? 0)/t.pt+(t.favorites.contains(p.id) ? 0.12:0)
    }
    private func popularity(_ p:Profile)->Double{peak>0 ? 0.28*min(1,(p.track.audioMetadata?.rank ?? 0)/peak):0}
    private func coPlaylist(_ lists:[Playlist],ids:Set<String>)->[String:Double]{
        var map:[String:Double]=[:]
        for list in lists{let count=list.trackIDs.filter{ids.contains($0)}.count
            if count>0{let weight=min(1,Double(count)/2)*min(1,sqrt(30/Double(list.trackIDs.count)));for id in list.trackIDs{map[id]=max(map[id] ?? 0,weight)}}
        };return map
    }
    private func radioLink(_ a:Profile?,_ b:Profile)->Double?{
        guard let a else{return nil}
        if let x=scene(a),let y=scene(b),x != y{return 0}
        if let x=Self.language(a),let y=Self.language(b),x != y{return 0}
        guard let style=radioStyle(a,b)else{return same(a,b) ? 0.65:nil}
        return min(1,style.score*0.85+(audio(a,b).score ?? style.score)*0.15)
    }
    private func sequence(_ candidates:[Candidate],limit:Int,previous initial:Profile?,taste:Taste,queue:[Track],radio:Bool,continuity:Double,variety:Double,discovery:Double,diversity:[Track])->[Track]{
        var artistQueue:[String:Int]=[:],repeats:[String:Int]=[:],albums:[String:Int]=[:],window=diversity.suffix(16).map{Self.info($0).main},out:[Track]=[],previous=initial,freshCount=0
        for t in queue{for a in Self.creditedArtists(t){artistQueue[a,default:0]+=1}}
        let sorted=candidates.sorted{if radio && $0.musical != $1.musical{return $0.musical>$1.musical};if $0.score != $1.score{return $0.score>$1.score};return $0.p.id<$1.p.id}
        var pool=Array(sorted.prefix(max(240,limit*12))),seen=Set(pool.map{$0.p.id})
        if radio{
            var represented:[String:Int]=[:];for r in pool{represented[r.p.main,default:0]+=1}
            for r in sorted where pool.count<480 && !seen.contains(r.p.id) && (represented[r.p.main] ?? 0)<4{pool.append(r);seen.insert(r.p.id);represented[r.p.main,default:0]+=1}
        }
        while !pool.isEmpty, out.count<limit{
            if Task.isCancelled{break}
            let eligible=pool.enumerated().filter{_,r in
                r.p.names.allSatisfy{(artistQueue[$0] ?? 0)<4} && (previous==nil || ((radio ? radioLink(previous,r.p):flowLink(previous,r.p)) ?? 0)>=0.48)
            }
            if eligible.isEmpty{
                if let row=sorted.first(where:{r in !seen.contains(r.p.id) && r.p.names.allSatisfy{(artistQueue[$0] ?? 0)<4} && ((radio ? radioLink(previous,r.p):flowLink(previous,r.p)) ?? 0)>=0.48}){pool.append(row);seen.insert(row.p.id);continue};break
            }
            let quality=eligible.map{$0.element.quality}.max() ?? 0
            let topArtists=Set(eligible.filter{$0.element.quality>=quality-0.08}.map{$0.element.p.main})
            let qualityWindow=topArtists.count<min(5,max(3,limit-out.count)) ? 0.24:0.08
            var load:[String:Int]=[:];for a in window{load[a,default:0]+=1}
            let viable=radio ? eligible.filter{$0.element.quality>=quality-qualityWindow}:eligible
            let minLoad=viable.map{load[$0.element.p.main] ?? 0}.min() ?? 0,tail=window.last
            let other=viable.contains{r in r.element.p.main != tail && (load[r.element.p.main] ?? 0)<=minLoad+1}
            let explore=radio ? freshCount<Int(Double(out.count+1)*discovery):(out.count+1)%5==0
            let hasNew=explore && eligible.contains{!taste.heard.contains($0.element.p.id) && $0.element.musical >= (sorted.first?.musical ?? 0)-1.4}
            let known = !radio && !explore && eligible.contains{taste.heard.contains($0.element.p.id)}
            var best:Int?,bestScore = -Double.infinity
            for (k,row) in viable{
                let p=row.p,artistLoad=load[p.main] ?? 0
                if radio && (artistLoad>minLoad+1 || (other && p.main==tail)){continue}
                let link=radio ? radioLink(previous,p):flowLink(previous,p),fresh = !taste.heard.contains(p.id)
                let balance=radio ? Double(artistLoad)*(0.65+variety*0.75):0
                let intensity:Double
                if let a=previous?.track.audioMetadata?.energy,let b=p.track.audioMetadata?.energy{intensity=(radio ? (1-abs(a-b))*0.45:(1-2*abs(a-b))*1.35)*continuity}else{intensity=0}
                let transition=((link ?? 0.25)-0.35)*continuity*1.55,repeatCost=(Double(repeats[p.main] ?? 0)*0.18+(previous?.main==p.main ? 0.20:0))*variety
                let albumCost=Double(albums[p.album] ?? 0)*variety*0.10
                let score=row.score-balance+intensity+transition-repeatCost-albumCost+(hasNew && fresh ? (radio ? 0.015:0.85):0)+(known && !fresh ? 0.32:0)+(fresh ? discovery*(radio ? 0.015:0.12):0)
                if score>bestScore{bestScore=score;best=k}
            }
            guard let best else{break}
            let p=pool.remove(at:best).p;out.append(p.track);previous=p
            if !taste.heard.contains(p.id){freshCount+=1};repeats[p.main,default:0]+=1;albums[p.album,default:0]+=1
            for a in p.names{artistQueue[a,default:0]+=1}
            window.append(p.main);if window.count>16{window.removeFirst()}
        };return out
    }
    public func flow(stats:[ListeningStat],favorites:[String],recent:[String],playlists:[Playlist],seeds:[Track]=[],blocked:Set<String>=[],queue:[Track]=[],limit:Int=20,random:()->Double={Double.random(in:0...1)})->[Track]{
        guard limit>0 else{return []}
        let taste=self.taste(stats:stats,favorites:favorites,recent:recent),denied=blocked.union(seeds.map(\.id)),co=coPlaylist(playlists,ids:Set(seeds.suffix(5).map(\.id)))
        var candidates:[Candidate]=[]
        for p in rows.values.sorted(by:{$0.id<$1.id}) where !denied.contains(p.id){
            guard !Task.isCancelled else{return []}
            let score=2.1*tasteScore(p,taste)+1.4*taste.dna.explain(p.track).total+popularity(p)-(taste.rank[p.id] != nil ? 0.55:0)+random()*0.25
            candidates.append(Candidate(p:p,score:score,musical:score,affinity:tasteScore(p,taste),quality:0))
        }
        var prior=seeds.last.map{rows[$0.id] ?? Self.info($0)},first:[Track]=[]
        if prior==nil,!candidates.isEmpty{
            candidates.sort{if $0.score != $1.score{return $0.score>$1.score};return $0.p.id<$1.p.id}
            let index=taste.has ? 0:(candidates.firstIndex{!$0.p.styles.isEmpty} ?? 0),selected=candidates.remove(at:index).p
            prior=selected;first=[selected.track]
        }
        for i in candidates.indices{if Task.isCancelled{return []};let link=flowLink(prior,candidates[i].p);candidates[i].score+=(link ?? 0)*0.75+((link ?? 0)>=0.48 ? (co[candidates[i].p.id] ?? 0)*0.25:0)}
        return first+sequence(candidates,limit:limit-first.count,previous:prior,taste:taste,queue:queue+first,radio:false,continuity:0.94,variety:0.65,discovery:0.2,diversity:[])
    }
    public func autoplay(anchor:Track,stats:[ListeningStat],favorites:[String],recent:[String],playlists:[Playlist],seeds:[Track]=[],blocked:Set<String>=[],queue:[Track]=[],tuning:AutoplayTuning=AutoplayTuning(),limit:Int=16,random:()->Double={Double.random(in:0...1)})->[Track]{
        guard limit>0 else{return []}
        let t=tuning.normalized,a=t.artistSimilarity/100,g=t.genreSimilarity/100,c=t.continuity/100,v=t.variety/100,d=t.discovery/100
        let root=rows[anchor.id] ?? Self.info(anchor),rootScene=scene(root),rootLanguage=Self.language(root),rootCue=cue(root),relations=self.relations(root.names,depth:1),extended=self.relations(root.names,depth:2)
        let taste=self.taste(stats:stats,favorites:favorites,recent:recent),co=coPlaylist(playlists,ids:[root.id]),denied=blocked.union(seeds.map(\.id)).union([root.id])
        let floor=g>=0.9 ? 0.85:g>=0.75 ? 0.70:g>=0.35 ? 0.62:0.55
        let manual=seeds.suffix(12).filter{$0.id != root.id}.map{rows[$0.id] ?? Self.info($0)}.filter{(radioStyle(root,$0)?.score ?? 0)>=0.58}
        var candidates:[Candidate]=[]
        for p in rows.values.sorted(by:{$0.id<$1.id}) where !denied.contains(p.id){
            if Task.isCancelled{break}
            let primary = !root.main.isEmpty && root.main==p.main,same=self.same(root,p),album=primary && root.album==p.album
            let primaryRelation=relations[p.main] ?? 0,rel=p.names.map{relations[$0] ?? 0}.max() ?? 0,style=radioStyle(root,p),audio=self.audio(root,p)
            let scene=self.scene(p),language=Self.language(p),cue=self.cue(p)
            if let rootScene,let scene,rootScene != scene{continue}
            if let rootLanguage,let language,rootLanguage != language{continue}
            if rootScene != nil,let rootCue,let cue,rootCue != cue{continue}
            let english=cue=="en" || (cue==nil && (extended[p.main] ?? 0)>=0.43)
            let unproven=(rootScene != nil && scene==nil || rootScene=="hip-hop" && rootCue=="en" && cue==nil && rel<0.76 && !english) && !album && !same
            let contradiction=(style?.confidence ?? 0)>=0.78 && style?.best==0,close=(style?.score ?? 0)>=floor
            let supported = !contradiction && (album || same && (style==nil || (style?.best ?? 0)>=0.60) || rel>=0.76 && (style?.score ?? 0)>=floor-0.06 && (style?.raw ?? 0)>=0.50)
            if unproven || contradiction || (!close && !supported) || (g>=0.9 && !close) || (a>=0.9 && !same && !(close && ((style?.raw ?? 0)>=0.85 || rel>=0.76))) || (audio.strong>=2 && (audio.score ?? 0)<0.28 && !album){continue}
            guard radioAdmitted(root,p,style:style,audio:audio,album:album,primary:primary,primaryRelation:primaryRelation,rootScene:rootScene,scene:scene,rootCue:rootCue,englishEvidence:english)else{continue}
            let affinity=style?.score ?? 0,artist=primary ? 1:max(primaryRelation,affinity*0.65),context=manual.isEmpty ? 0:manual.reduce(0){$0+(radioStyle($1,p)?.score ?? 0)}/Double(manual.count),personal=min(1,affinity+0.25)
            let musical=affinity*(5+4*g)+artist*(0.65+2.4*a)+(album ? 0.35:0)+(audio.score ?? 0)*(0.8+2.6*c)+(audio.year ?? 0)*0.12+context*0.20
            let score=musical+(co[p.id] ?? 0)*0.015+tasteScore(p,taste)*0.015*personal+taste.dna.explain(p.track).total*0.18*personal*0.14+popularity(p)*0.03-(taste.rank[p.id] != nil ? 0.01:0)+random()*0.005
            candidates.append(Candidate(p:p,score:score,musical:musical,affinity:affinity,quality:affinity*0.75+(audio.score ?? 0.65)*0.25))
        }
        let last=queue.last.map{rows[$0.id] ?? Self.info($0)},prior=last.flatMap{p in (radioStyle(root,p)?.score ?? 0)>=floor && (rootScene==nil || scene(p)==rootScene) ? p:nil} ?? root
        return sequence(candidates,limit:limit,previous:prior,taste:taste,queue:queue,radio:true,continuity:c,variety:v,discovery:d,diversity:[anchor]+queue)
    }
    /// A conservative continuation for catalogs whose recordings lack enough
    /// metadata for strict radio. Never relax a known language/genre conflict
    /// or explicit high-similarity tuning. ADN ranks compatible candidates;
    /// if the root is unclassified, require actual positive personal evidence.
    public func autoplayFallback(anchor:Track,stats:[ListeningStat],favorites:[String],recent:[String],
                                 blocked:Set<String>,queue:[Track],tuning:AutoplayTuning,limit:Int)->[Track]{
        guard limit>0,tuning.enabled,tuning.genreSimilarity<90,tuning.artistSimilarity<90,!Task.isCancelled else{return []}
        let root=rows[anchor.id] ?? Self.info(anchor),rootStyles=radioProfile(root).0
        let rootLanguage=Self.language(root),rootScene=scene(root),rootCue=cue(root)
        let taste=self.taste(stats:stats,favorites:favorites,recent:recent)
        let denied=blocked.union(queue.map(\.id)).union([anchor.id])
        var scored:[(profile:Profile,score:Double)]=[]
        for candidate in rows.values where !denied.contains(candidate.id){
            guard !Task.isCancelled else{return []}
            if let rootLanguage,let language=Self.language(candidate),rootLanguage != language{continue}
            if let rootScene,let scene=scene(candidate),rootScene != scene{continue}
            if rootScene != nil,let rootCue,let cue=cue(candidate),rootCue != cue{continue}
            let subtypes=subtype(root),otherSubtypes=subtype(candidate)
            if !subtypes.isEmpty,!otherSubtypes.isEmpty,subtypes.isDisjoint(with:otherSubtypes){continue}
            let style=radioStyle(root,candidate),sameCredit=same(root,candidate),candidateStyles=radioProfile(candidate).0
            if let style,style.best==0{continue}
            let evidence=tasteScore(candidate,taste)+taste.dna.explain(candidate.track).total
            let missing=rootStyles.isEmpty || candidateStyles.isEmpty
            let related=sameCredit && missing || (style?.score ?? 0)>=0.50
            let personalized=rootStyles.isEmpty && evidence>0 && (sameCredit || candidateStyles.isEmpty)
            guard related || personalized else{continue}
            let measured=audio(root,candidate)
            if measured.strong>=2,(measured.score ?? 0)<0.45{continue}
            scored.append((candidate,(sameCredit ? 1.5:0)+(style?.score ?? 0)*2+evidence+(measured.score ?? 0)*0.25))
        }
        scored.sort{if $0.score != $1.score{return $0.score>$1.score};return $0.profile.id<$1.profile.id}
        var counts:[String:Int]=[:],result:[Track]=[]
        for row in queue{for artist in Self.creditedArtists(row){counts[artist,default:0]+=1}}
        for row in scored where row.profile.names.allSatisfy({counts[$0,default:0]<4}){
            guard !Task.isCancelled else{return []}
            result.append(row.profile.track)
            for artist in row.profile.names{counts[artist,default:0]+=1}
            if result.count>=limit{break}
        }
        return result
    }

    /// Search-generated temporary collection. Select a representative primary
    /// recording, reject contradictory recordings, then reuse native radio
    /// ranking rather than adding unrelated favorites to fill the limit.
    public func selection(artist:String,stats:[ListeningStat],favorites:[String],limit:Int=50,random:()->Double={Double.random(in:0...1)})->[Track]{
        let key=Self.compact(artist),cap=max(1,min(50,limit))
        guard !key.isEmpty else{return []}
        let own=rows.values.filter{$0.names.contains(key)}.sorted{$0.id<$1.id}
        guard !own.isEmpty else{return []}
        let main=own.filter{$0.main==key},references=main.isEmpty ? own:main
        var counts:[String:Int]=[:]
        for p in references{if let scene=scene(p){counts[scene,default:0]+=1}}
        let dominant=counts.sorted{a,b in a.value==b.value ? a.key<b.key:a.value>b.value}.first?.key
        let relevant=references.filter{dominant==nil || scene($0)==dominant}
        var profiles:[String:(Profile,Int)]=[:]
        for p in relevant{
            let style=radioProfile(p).0.sorted().joined(separator:"|")
            if let (prior,count)=profiles[style]{profiles[style]=(popularity(p)>popularity(prior) ? p:prior,count+1)}
            else{profiles[style]=(p,1)}
        }
        let samples=Array(profiles.values.sorted{a,b in a.1==b.1 ? a.0.id<b.0.id:a.1>b.1}.prefix(16))
        let scores=samples.map{p,count in (p,samples.reduce(Double(count)*0.1){sum,x in sum+Double(x.1)*(radioStyle(p,x.0)?.score ?? (p.id==x.0.id ? 1:0))})}
        let root=scores.sorted{a,b in a.1==b.1 ? a.0.id<b.0.id:a.1>b.1}.first?.0 ?? references[0]
        let rootScene=scene(root),rootLang=Self.language(root),rootCue=cue(root)
        func compatible(_ p:Profile)->Bool{
            let other=scene(p),lang=Self.language(p),style=radioStyle(root,p),sound=audio(root,p),otherCue=cue(p)
            if let rootScene,let other,rootScene != other{return false}
            if rootScene != nil,let rootCue,let otherCue,rootCue != otherCue{return false}
            if let rootLang,let lang,rootLang != lang{return false}
            if let style,style.best==0 && style.confidence>=0.78{return false}
            if sound.strong>=2,(sound.score ?? 0)<0.28{return false}
            if p.names.contains(key){return style==nil || (style?.score ?? 0)>=0.48 || p.id==root.id}
            return (rootScene==nil || other==rootScene) && (style?.score ?? 0)>=0.62
        }
        let model=taste(stats:stats,favorites:favorites,recent:[])
        func rank(_ p:Profile)->Double{
            (radioStyle(root,p)?.score ?? 0.55)*2+(p.main==key ? 0.65:0)+model.dna.explain(p.track).total*0.18+popularity(p)
        }
        var rankedOwn:[(profile:Profile,score:Double)]=[]
        for p in own where compatible(p){rankedOwn.append((p,rank(p)))}
        rankedOwn.sort{a,b in
            if a.score != b.score{return a.score>b.score}
            return a.profile.id<b.profile.id
        }
        let primary:[Track]=rankedOwn.map{$0.profile.track}
        let blocked=Set(rows.values.filter{$0.names.contains(key) || !compatible($0)}.map(\.id))
        let ranked=autoplay(anchor:root.track,stats:stats,favorites:favorites,recent:[],playlists:[],blocked:blocked,limit:cap,random:random)
        let genericRap=rootScene=="hip-hop" && radioProfile(root).0.allSatisfy{$0=="hip hop"}
        let related=relations(root.names,depth:1)
        var broadCount=0
        let secondary=ranked.filter{track in
            guard genericRap,let p=rows[track.id]else{return true}
            let sound=audio(root,p),relation=p.names.map{related[$0] ?? 0}.max() ?? 0,style=radioStyle(root,p)
            let strong=relation>=0.76 || (!Self.label(root).isEmpty && Self.label(root)==Self.label(p)) ||
                (sound.strong>=2 && (sound.score ?? 0)>=0.78) ||
                (radioProfile(p).0.contains{$0 != "hip hop"} && (style?.score ?? 0)>=0.85)
            if strong{return true};broadCount+=1;return broadCount<=16
        }
        var a:[Track]=Array(primary.prefix(Int(ceil(Double(cap)*0.7))))
        var b:[Track]=Array(secondary.prefix(max(0,cap-a.count)))
        var used=Set((a+b).map(\.id))
        let all:[Track]=primary+secondary
        for track in all where used.count<cap && used.insert(track.id).inserted{
            if Self.creditedArtists(track).contains(key){a.append(track)}else{b.append(track)}
        }
        var result:[Track]=[]
        while !a.isEmpty || !b.isEmpty{
            for _ in 0..<min(3,a.count){result.append(a.removeFirst())}
            if !b.isEmpty{result.append(b.removeFirst())}
        }
        return Array(result.prefix(cap))
    }
    public func connections(anchor:Track,limit:Int=7,excluding:Set<String>=[])->[Connection]{
        let root=rows[anchor.id] ?? Self.info(anchor);guard let current=artists[root.main]else{return []}
        let profile=root.styles.isEmpty ? self.profile(root):root.styles
        var results:[(Connection,Double)]=[]
        for (key,artist) in artists where key != root.main && !excluding.contains(key){
            if Task.isCancelled{return []}
            let tags=artist.styles.sorted{$0.value>$1.value}.prefix(6).map(\.key),exact=profile.filter{tags.contains($0)},affinity=self.affinity(profile,tags) ?? 0,shared=Int(current.links[key] ?? 0)
            guard shared>0 || (!exact.isEmpty && affinity>=0.57)else{continue}
            let candidates=artist.tracks.compactMap{rows[$0]}.filter{$0.main==key && $0.id != root.id}
            guard let representative=candidates.max(by:{ a,b in
                let x=(self.affinity(profile,self.profile(a)) ?? 0)+popularity(a)
                let y=(self.affinity(profile,self.profile(b)) ?? 0)+popularity(b)
                return x==y ? a.id>b.id:x<y
            })else{continue}
            let score=shared>0 ? 2+min(1,log1p(Double(shared))/3)+affinity*0.2:affinity*0.7+min(1,Double(exact.count)/4)*0.3
            results.append((Connection(id:key,label:artist.label,track:representative.track,shared:shared,affinity:affinity,genres:Array(exact.prefix(3))),score))
        }
        return results.sorted{if $0.1 != $1.1{return $0.1>$1.1};return $0.0.label<$1.0.label}.prefix(max(0,min(400,limit))).map(\.0)
    }
}
