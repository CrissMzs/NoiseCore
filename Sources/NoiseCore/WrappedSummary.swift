import Foundation

public struct WrappedSummary:Sendable,Identifiable{
    public var id:String{monthKey}
    public struct Rank:Identifiable,Sendable{
        public var id:String,name:String,artist:String,trackID:String
        public var seconds:Double=0,plays:Int=0,days:Int=0
    }
    public struct Day:Identifiable,Sendable{public var id:String,seconds:Double,level:Int}
    public let monthKey:String,monthLabel:String,capsuleName:String,through:String
    public let available:Bool
    public var seconds:Double=0,plays:Int=0,artistCount:Int=0,songCount:Int=0,longest:Int=0,current:Int=0
    public var topArtists:[Rank]=[],topSongs:[Rank]=[],topGenres:[Rank]=[],capsule:[Rank]=[]
    public var obsession:Rank?,bestDay:Day?,topDay:Rank?,loop:Rank?
    public var personality:(name:String,detail:String){
        if seconds<=0{return ("Por descubrir","Escucha más música para conocer tu estilo.")}
        if (topArtists.first?.seconds ?? 0)/seconds>=0.55{return ("Incondicional","Más de la mitad de tu tiempo incluye a tu artista favorito.")}
        if songCount>=40 && artistCount>=15{return ("Explorador","Tu mes estuvo lleno de canciones y artistas distintos.")}
        if plays>=max(1,songCount)*3{return ("En repetición","Volviste a tus canciones favoritas una y otra vez.")}
        if longest>=14{return ("Constante","La música fue parte de tu rutina durante semanas.")}
        return ("Ecléctico","Combinas distintos artistas y canciones a tu ritmo.")}
    public var tier:String{Self.streakTier(current)}
    public static func streakTier(_ days:Int)->String{days>50 ? "purple":days>10 ? "strong":days>=3 ? "lit":"off"}
    public static let durations:[Double]=[10,11.5,10,11.5,10,10,10,10,10,12,15,16]
    private static func daysSinceEpoch(_ day:String)->Int?{
        let pieces=day.split(separator:"-"),n=pieces.compactMap{Int($0)}
        guard pieces.count==3,n.count==3 else{return nil}
        var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!
        guard let date=c.date(from:DateComponents(year:n[0],month:n[1],day:n[2])),ListeningDay.key(date,calendar:c)==day else{return nil}
        return Int(floor(date.timeIntervalSince1970/86400))
    }
    public init(rows:[ListeningStat],now:Date=Date(),calendar:Calendar = .current,annual:AnnualWindow?=nil){
        through=annual?.through ?? ListeningDay.key(now,calendar:calendar);monthKey=annual?.id ?? String(through.prefix(7))
        let month=calendar.component(.month,from:now),year=calendar.component(.year,from:now)
        let labels=["Enero","Febrero","Marzo","Abril","Mayo","Junio","Julio","Agosto","Septiembre","Octubre","Noviembre","Diciembre"]
        let abbreviations=["Ene","Feb","Mar","Abr","May","Jun","Jul","Ago","Sep","Oct","Nov","Dic"]
        monthLabel=annual.map{String($0.year)} ?? labels[max(0,min(11,month-1))]
        capsuleName=annual.map{"Nøise Capsule "+String($0.year)+($0.preview ? " · Vista previa":"")} ?? ("Nøise Capsule "+abbreviations[max(0,min(11,month-1))]+". "+String(year))
        available=annual != nil || calendar.component(.day,from:now)>=(calendar.range(of:.day,in:.month,for:now)?.count ?? 31)-7
        let start=annual?.start ?? monthKey+"-01",end=through
        let validDays=Set(Set(rows.map(\.day)).filter{$0>=start && $0<=end && Self.daysSinceEpoch($0) != nil})
        let selected=rows.filter{validDays.contains($0.day) && $0.seconds.isFinite && $0.seconds>0}
        var songs:[String:Rank]=[:],artists:[String:Rank]=[:],genres:[String:Rank]=[:]
        var songDays:[String:Set<String>]=[:],days:[String:Double]=[:],daySongs:[String:[String:Rank]]=[:],artistPeak:[String:Double]=[:]
        func add(_ map:inout [String:Rank],id:String,name:String,artist:String="",row:ListeningStat){
            var r=map[id] ?? Rank(id:id,name:name,artist:artist,trackID:row.id)
            r.seconds+=row.seconds;r.plays+=max(0,row.plays);map[id]=r
        }
        for row in selected{
            seconds+=row.seconds;plays+=max(0,row.plays);days[row.day,default:0]+=row.seconds
            let names=row.artists?.isEmpty==false ? row.artists!:[row.artist]
            let label=names.joined(separator:", ")
            add(&songs,id:row.id,name:row.title,artist:label,row:row)
            songDays[row.id,default:[]].insert(row.day)
            var map=daySongs[row.day] ?? [:];add(&map,id:row.id,name:row.title,artist:label,row:row);daySongs[row.day]=map
            var seen=Set<String>()
            for name in names{
                let key=DiscoveryGraph.compact(name)
                guard !key.isEmpty,seen.insert(key).inserted else{continue}
                add(&artists,id:key,name:name,row:row)
                if row.seconds>(artistPeak[key] ?? 0){artists[key]?.trackID=row.id;artistPeak[key]=row.seconds}
            }
            seen=[]
            for genre in row.genres ?? []{
                let key=DiscoveryGraph.genre(genre)
                guard !key.isEmpty,seen.insert(key).inserted else{continue}
                add(&genres,id:key,name:genre,row:row)
            }
            if let n=row.loopMax,n>1,n>(loop?.plays ?? 0){loop=Rank(id:row.id,name:row.title,artist:label,trackID:row.id,plays:n)}
        }
        for id in Array(songs.keys){songs[id]?.days=songDays[id]?.count ?? 0}
        func sorted(_ rows:[Rank],playFirst:Bool=false)->[Rank]{
            rows.sorted{a,b in
                if playFirst && a.plays != b.plays{return a.plays>b.plays}
                if a.seconds != b.seconds{return a.seconds>b.seconds}
                if a.plays != b.plays{return a.plays>b.plays}
                return a.id<b.id
            }
        }
        artistCount=artists.count;songCount=songs.count
        capsule=Array(sorted(Array(songs.values),playFirst:true).prefix(50))
        topSongs=Array(sorted(Array(songs.values),playFirst:true).prefix(5))
        topArtists=Array(sorted(Array(artists.values)).prefix(5));topGenres=Array(sorted(Array(genres.values)).prefix(5))
        obsession=songs.values.sorted{a,b in
            if a.days != b.days{return a.days>b.days}
            if a.plays != b.plays{return a.plays>b.plays}
            if a.seconds != b.seconds{return a.seconds>b.seconds}
            return a.id<b.id
        }.first
        var previous:Int?,chain=0
        for day in days.keys.sorted(){guard let n=Self.daysSinceEpoch(day)else{continue}
            chain=previous==n-1 ? chain+1:1;previous=n;longest=max(longest,chain)
        }
        if let previous,let end=Self.daysSinceEpoch(through),end-previous<=1{current=chain}
        if let best=days.sorted(by:{a,b in a.value==b.value ? a.key<b.key:a.value>b.value}).first{
            bestDay=Day(id:best.key,seconds:best.value,level:4)
            topDay=sorted(Array((daySongs[best.key] ?? [:]).values)).first
        }
    }
    public static func heatmap(rows:[ListeningStat],now:Date=Date(),calendar:Calendar = .current,length:Int=84)->[Day]{
        let today=ListeningDay.key(now,calendar:calendar)
        var totals:[String:Double]=[:],peaks:[String:Double]=[:]
        for row in rows where row.day<=today && row.seconds>0 && row.seconds.isFinite && ListeningDay.valid(row.day){totals[row.day,default:0]+=row.seconds}
        for (day,n) in totals{let month=String(day.prefix(7));peaks[month]=max(peaks[month] ?? 0,n)}
        let count=max(0,min(366,length))
        return (0..<count).compactMap{offset in
            guard let date=calendar.date(byAdding:.day,value:offset-count+1,to:now)else{return nil}
            let id=ListeningDay.key(date,calendar:calendar),n=totals[id] ?? 0,peak=peaks[String(id.prefix(7))] ?? 0
            return Day(id:id,seconds:n,level:peak>0 ? Int(ceil(min(1,n/peak)*4)):0)
        }
    }
    public static func heatmapCalendar(rows:[ListeningStat],now:Date=Date(),calendar:Calendar = .current,length:Int=84)->[[Day?]]{
        let days=heatmap(rows:rows,now:now,calendar:calendar,length:length)
        guard let first=calendar.date(byAdding:.day,value:1-days.count,to:now),!days.isEmpty else{return []}
        let leading=(calendar.component(.weekday,from:first)+5)%7
        var cells=Array<Day?>(repeating:nil,count:leading)+days.map{Optional($0)}
        while cells.count%7 != 0{cells.append(nil)}
        return stride(from:0,to:cells.count,by:7).map{Array(cells[$0..<($0+7)])}
    }
}

public extension WrappedSummary {
    static func recapStart(duration:Double,previous:Double?,random:Double=Double.random(in:0..<1))->Double {
        guard duration.isFinite,duration>0 else{return 0}
        let half=duration/2
        guard half>0 else{return 0}
        let slots=max(2,ceil(half))
        let last=previous.flatMap{$0.isFinite && $0>=0 && $0<half ? min(slots-1,floor($0/half*slots)):nil}
        let count=slots-(last==nil ? 0:1)
        let value=random.isFinite ? max(0,min(1-Double.ulpOfOne,random)):0
        var slot=min(count-1,floor(value*count))
        if let last,slot>=last{slot+=1}
        return slot/slots*half
    }
}
