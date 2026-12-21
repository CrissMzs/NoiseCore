import Foundation

public enum DJProvider:String,CaseIterable,Codable,Sendable,Identifiable{
    case openai,gemini
    public var id:String{rawValue}
    public var label:String{self == .openai ? "ChatGPT":"Gemini"}
}
public struct DJPreferences:Codable,Equatable,Sendable{
    public var provider:DJProvider = .openai
    public var useDJ=false
    public init(){}
}
public struct DJIntent:Codable,Equatable,Sendable{
    public var Artist:[String]=[],Album:[String]=[],Genre:[String]=[]
    public var year="",comand="",response=""
    public init(){}
    public static let commands=Set(["top_music","top_week","top_month","top_artists","top_genres","favorites","recent","rediscover","discover","shuffle_library","similar_current","ask"])
    public init(strict value:JSONValue)throws{
        guard let fields=value.object,Set(fields.keys)==Set(["Artist","Album","Genre","year","comand","response"])else{throw NoiseError.invalidResponse}
        func labels(_ key:String,limit:Int)throws->[String]{
            guard let array=value[key].array,array.count<=limit,array.allSatisfy({$0.string.map{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.count<=100} ?? false})else{throw NoiseError.invalidResponse}
            var seen=Set<String>();return array.compactMap(\.string).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{seen.insert($0.folded).inserted}
        }
        Artist=try labels("Artist",limit:12);Album=try labels("Album",limit:6);Genre=try labels("Genre",limit:6)
        guard let y=value["year"].string,y.isEmpty || y.range(of:"^(18|19|20)[0-9]{2}$",options:.regularExpression) != nil,
              let command=value["comand"].string,command.isEmpty || command=="search" || Self.commands.contains(command),
              let reply=value["response"].string,!reply.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,reply.count<=500,reply.split(whereSeparator:{$0.isWhitespace}).count<=45 else{throw NoiseError.invalidResponse}
        year=y;comand=command=="search" ? "":command;response=reply.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !Artist.isEmpty || !Album.isEmpty || !Genre.isEmpty || !year.isEmpty || !comand.isEmpty else{throw NoiseError.invalidResponse}
    }
    public static func local(_ prompt:String,catalog:[Track],previous:DJIntent?=nil)->DJIntent{
        let q=DiscoveryGraph.words(prompt).joined(separator:" ")
        let normalized=q.replacingOccurrences(of:"^(por favor )?(quiero (oir|escuchar)|ponme|pon|reproduce|dame|escuchar|oir) ",with:"",options:.regularExpression)
        var out=DJIntent()
        let rules:[(String,String,String)]=[
            ("top_week","^(mi |mis )?(top (musical )?(de )?(esta |la )?semana|(canciones |musica )?mas escuchadas? (de )?(esta |la )?semana)$","Recuperaré lo que más escuchaste esta semana."),
            ("top_month","^(mi |mis )?(top (musical )?(de )?(este |el )?mes|(canciones |musica )?mas escuchadas? (de )?(este |el )?mes)$","Vamos con tu top de este mes."),
            ("top_music","^(mi |mis )?(top( musical| de canciones)?|canciones mas escuchadas|musica mas escuchada)$","Vamos con tus canciones más escuchadas."),
            ("top_artists","^(mis |mi )?(artistas (favoritos|mas escuchados)|top (de )?artistas)$","Busquemos música de tus artistas más escuchados."),
            ("top_genres","^(mis |mi )?(generos (favoritos|mas escuchados)|top (de )?generos)$","Vamos con tus géneros favoritos."),
            ("favorites","^(mis )?(favoritas|favoritos|canciones favoritas|musica favorita)$","Voy a poner tus canciones favoritas."),
            ("recent","^(mis )?(recientes|canciones recientes|ultimas canciones escuchadas|escuchas recientes)$","Recuperemos tus escuchas recientes."),
            ("rediscover","^(musica olvidada|canciones olvidadas|redescubrir musica|algo que hace tiempo no escucho)$","Vamos a rescatar música que hace tiempo no escuchas."),
            ("discover","^(algo nuevo|sorprendeme|descubrir musica|musica nueva|canciones que no he escuchado)$","Busquemos algo nuevo que quizá te guste."),
            ("shuffle_library","^(aleatorio|mi biblioteca al azar|musica aleatoria|canciones al azar)$","Voy a mezclar canciones de tu biblioteca."),
            ("similar_current","^(algo parecido a esta cancion|algo similar a esta cancion|musica similar a la actual|canciones similares a esta)$","Busquemos música parecida a la canción actual.")
        ]
        if let rule=rules.first(where:{normalized==$0.0.replacingOccurrences(of:"_",with:" ") || normalized.range(of:$0.1,options:.regularExpression) != nil}){out.comand=rule.0;out.response=rule.2;return out}
        if ["mas","mas de lo mismo","continua","sigue","otras canciones"].contains(normalized),let previous,previous.comand != "ask"{return previous}
        func matches(_ labels:[String],limit:Int)->[String]{
            var known=[String:String]()
            for label in labels{
                let key=DiscoveryGraph.words(label).joined(separator:" ")
                if key.count>=3,(" "+q+" ").contains(" "+key+" "){known[key]=label}
            }
            return known.sorted{a,b in a.key.count==b.key.count ? a.key<b.key:a.key.count>b.key.count}.prefix(limit).map(\.value)
        }
        out.Artist=matches(catalog.flatMap{$0.artists?.isEmpty==false ? $0.artists! : [$0.artist]},limit:12)
        out.Album=matches(catalog.compactMap(\.album),limit:6);out.Genre=matches(catalog.flatMap{$0.genres ?? []},limit:6)
        out.year=q.split(separator:" ").map(String.init).first{ $0.range(of:"^(18|19|20)[0-9]{2}$",options:.regularExpression) != nil } ?? ""
        if out.Artist.isEmpty && out.Album.isEmpty && out.Genre.isEmpty && out.year.isEmpty{
            out.comand="ask";out.response="No encontré un artista, álbum o género en tu biblioteca. ¿Quieres descubrir otra música?"
        }else{out.response="Voy a buscar canciones que coincidan con tu petición."}
        return out
    }
}
public struct DJSession:Codable,Sendable{
    public struct Turn:Codable,Identifiable,Sendable{
        public var id=UUID()
        public var prompt:String,message:String,rows:[String],local:Bool
        public init(prompt:String,message:String,rows:[String],local:Bool){self.prompt=String(prompt.prefix(1000));self.message=String(message.prefix(500));self.rows=Array(rows.prefix(13));self.local=local}
    }
    public var history:[Turn]=[],seen:Set<String>=[],intent:DJIntent?
    public var tuning:DJTuning?
    public var commentary:DJCommentary?
    public var awaitingAnswer:Bool?
    public var sessionPrompt="",perpetual=false,proactive=true,active=false
    public init(){}
    public mutating func add(_ turn:Turn){history=Array((history+[turn]).suffix(10));seen.formUnion(turn.rows)}
}
public enum DJPlanner{
    public static func batch(catalog:[Track],intent:DJIntent,current:Track?,stats:[ListeningStat],favorites:[String],recent:[String],playlists:[Playlist],seen:Set<String>,now:Date=Date(),calendar:Calendar = .current,limit:Int=9,tuning:DJTuning=DJTuning())->[Track]{
        guard intent.comand != "ask" else{return []}
        let limit=min(13,max(0,limit)),available=catalog.filter{!seen.contains($0.id)}
        guard limit>0 else{return []}
        let fav=Set(favorites),by=Dictionary(available.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        func take(_ rows:[Track])->[Track]{var ids=Set<String>();return Array(rows.filter{ids.insert($0.id).inserted}.prefix(limit))}
        if intent.comand=="favorites"{return take(favorites.compactMap{by[$0]})}
        if intent.comand=="recent"{return take(recent.compactMap{by[$0]})}
        if intent.comand=="shuffle_library"{return take(available.shuffled())}
        let today=ListeningDay.key(now,calendar:calendar)
        let week=calendar.date(byAdding:.day,value:-6,to:now).map{ListeningDay.key($0,calendar:calendar)} ?? today
        var weighted:[String:Double]=[:],latest:[String:String]=[:],artists:[String:Double]=[:],genres:[String:Double]=[:]
        let all=Dictionary(catalog.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        for row in stats where row.seconds>0 && row.day<=today{
            if latest[row.id]==nil || row.day>latest[row.id]!{latest[row.id]=row.day}
            if intent.comand=="top_week" && row.day<week || intent.comand=="top_month" && String(row.day.prefix(7)) != String(today.prefix(7)){continue}
            let w=row.seconds/60+2*Double(row.plays);weighted[row.id,default:0]+=w
            if let t=all[row.id]{for a in DiscoveryGraph.creditedArtists(t){artists[a,default:0]+=w};for g in t.genres ?? []{genres[DiscoveryGraph.genre(g),default:0]+=w}}
        }
        let sorted=available.sorted{a,b in (weighted[a.id] ?? 0)==(weighted[b.id] ?? 0) ? a.id<b.id:(weighted[a.id] ?? 0)>(weighted[b.id] ?? 0)}
        if ["top_music","top_week","top_month"].contains(intent.comand){return take(sorted.filter{(weighted[$0.id] ?? 0)>0})}
        if intent.comand=="rediscover"{
            let cutoff=calendar.date(byAdding:.day,value:-30,to:now).map{ListeningDay.key($0,calendar:calendar)} ?? today
            return take(available.filter{(latest[$0.id] ?? today)<=cutoff}.sorted{(latest[$0.id] ?? "")<(latest[$1.id] ?? "")})
        }
        if intent.comand=="discover" || intent.comand=="similar_current"{
            let graph=DiscoveryGraph(catalog:catalog)
            if intent.comand=="similar_current",let current{return graph.autoplay(anchor:current,stats:stats,favorites:favorites,recent:recent,playlists:playlists,blocked:seen,tuning:tuning.radio,limit:limit)}
            return graph.flow(stats:stats,favorites:favorites,recent:recent,playlists:playlists,blocked:seen.union(latest.keys).union(fav),limit:limit)
        }
        let requested=Set(intent.Artist.map(DiscoveryGraph.compact)),albums=Set(intent.Album.map(DiscoveryGraph.compact)),wanted=Set(intent.Genre.map(DiscoveryGraph.genre))
        func score(_ track:Track)->Double?{
            let names=DiscoveryGraph.creditedArtists(track),tags=(track.genres ?? []).map(DiscoveryGraph.genre)
            if !intent.year.isEmpty && String(track.year ?? 0) != intent.year{return nil}
            if intent.comand=="top_artists"{let n=names.map{artists[$0] ?? 0}.max() ?? 0;return n>0 ? n:nil}
            if intent.comand=="top_genres"{let n=tags.map{genres[$0] ?? 0}.max() ?? 0;return n>0 ? n:nil}
            if !requested.isEmpty,names.allSatisfy({!requested.contains($0)}){return nil}
            if !albums.isEmpty,!albums.contains(DiscoveryGraph.compact(track.album ?? "")){return nil}
            if !wanted.isEmpty,tags.allSatisfy({tag in !wanted.contains(where:{tag==$0 || (" "+tag+" ").contains(" "+$0+" ") || (" "+$0+" ").contains(" "+tag+" ")})}){return nil}
            if requested.isEmpty && albums.isEmpty && wanted.isEmpty && intent.year.isEmpty{return nil}
            return 100+min(20,log1p(weighted[track.id] ?? 0))+(fav.contains(track.id) ? 0.8:0)+(track.audioMetadata?.rank ?? 0)*0.00000001
        }
        var ranked:[(track:Track,score:Double)]=[]
        for track in available{if let rating=score(track){ranked.append((track,rating))}}
        ranked.sort{a,b in
            if a.score==b.score{return a.track.id<b.track.id}
            return a.score>b.score
        }
        let t=tuning.normalized
        var result=[Track](),counts=[String:Int]()
        var remaining=Array(ranked.prefix(240))
        while result.count<limit,!remaining.isEmpty,!Task.isCancelled{
            let prior=result.last ?? current
            let shared=Set((prior?.genres ?? []).map(DiscoveryGraph.genre))
            var best=0,highest = -Double.infinity
            for (i,item) in remaining.enumerated(){
                let track=item.track,artist=DiscoveryGraph.compact(track.artist)
                let matches=(track.genres ?? []).map(DiscoveryGraph.genre).contains(where:shared.contains)
                let continuity=matches ? t.continuity/25:0
                let novelty=latest[track.id]==nil ? (t.discovery-30)/10:0
                let repeats=Double(counts[artist,default:0])*t.variety/12
                let direct=artist==DiscoveryGraph.compact(prior?.artist ?? "") ? (100-t.nodeFreedom)/20:0
                let value=item.score+continuity+novelty+direct-repeats
                if value>highest{highest=value;best=i}
            }
            let selected=remaining.remove(at:best).track
            counts[DiscoveryGraph.compact(selected.artist),default:0]+=1
            result.append(selected)
        }
        return take(result)
    }
}
