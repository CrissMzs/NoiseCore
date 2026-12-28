import Foundation

public enum ListenDecision:String,Codable,Sendable {case completed,partial,skipped,removedLikes}
public enum ListenBoundary:Equatable,Sendable {case pause,seek,switchTrack,ended,failure,reset}
public struct ListeningDelta:Sendable {
    public var track:Track
    public var day:String
    public var seconds:Double
    public var local:Bool
    public var plays:Int
    public var loopMax:Int
    public var decision:ListenDecision?
    public var entry:UUID
    public var at:Date
    public init(track:Track,day:String,seconds:Double,local:Bool,plays:Int,loopMax:Int,decision:ListenDecision?,entry:UUID,at:Date){
        self.track=track;self.day=day;self.seconds=seconds;self.local=local;self.plays=plays;self.loopMax=loopMax;self.decision=decision;self.entry=entry;self.at=at
    }
}
public enum ListeningDay {
    public static func key(_ date:Date,calendar:Calendar = .current)->String {
        let c=calendar.dateComponents([.year,.month,.day],from:date)
        return String(format:"%04d-%02d-%02d",c.year ?? 0,c.month ?? 0,c.day ?? 0)
    }
    public static func valid(_ s:String)->Bool{s.range(of:"^\\d{4}-\\d{2}-\\d{2}$",options:.regularExpression) != nil}
}

/// Port of listenTracker: only positive source advancement bounded by real
/// elapsed time counts. Seeking invalidates the previous observation; coverage
/// is a union of source intervals, not a sum of replayed sections.
public struct ListeningTracker:Sendable {
    private struct Previous:Sendable {var clock:Double;var position:Double}
    private struct Decision:Sendable {
        let track:Track, day:String, duration:Double, entry:UUID
        var seconds:Double=0
        var intervals:[ClosedRange<Double>]=[]
        mutating func cover(_ from:Double,_ to:Double){
            var a=max(0,from),b=min(duration,to);guard b>a else{return}
            var i=0;while i<intervals.count && intervals[i].upperBound<a{i+=1}
            var j=i;while j<intervals.count && intervals[j].lowerBound<=b{a=min(a,intervals[j].lowerBound);b=max(b,intervals[j].upperBound);j+=1}
            intervals.replaceSubrange(i..<j,with:[a...b])
        }
    }
    private var previous:Previous?
    private var entry:UUID?
    private var listened:Double=0
    private var counted=false
    private var pending:ListeningDelta?
    private var decision:Decision?
    private var loopID="",loopDay="",loopCount=0
    public init(){}
    public mutating func sample(track:Track,entry key:UUID,position:Double,duration:Double,rate:Double=1,local:Bool,clock:Double,date:Date=Date(),calendar:Calendar = .current)->[ListeningDelta] {
        var output:[ListeningDelta]=[]
        if key != entry {
            output += boundary(.switchTrack,at:date)
            entry=key;listened=0;counted=false
            if loopID != track.id{loopID=track.id;loopCount=0}
        }
        guard position.isFinite,position>=0,duration.isFinite,duration>0,rate.isFinite,rate>0,clock.isFinite else{previous=nil;return output}
        let day=ListeningDay.key(date,calendar:calendar)
        if decision==nil{decision=Decision(track:track,day:day,duration:duration,entry:key)}
        if let prev=previous {
            let wall=clock-prev.clock,delta=position-prev.position
            if wall>0,wall<=120,delta>0,delta<=wall*rate+1 {
                let seconds=min(delta/rate,wall+0.15)
                listened+=seconds;decision?.seconds+=seconds;decision?.cover(prev.position,position)
                let play=(!counted && listened>=min(30,max(1,(track.duration>0 ? track.duration:30)*0.8))) ? 1:0
                if play>0 {counted=true;if loopID != track.id || loopDay != day{loopID=track.id;loopDay=day;loopCount=0};loopCount+=1}
                if let p=pending,(p.day != day || p.local != local || p.entry != key) {output+=flush()}
                if pending==nil{pending=ListeningDelta(track:track,day:day,seconds:0,local:local,plays:0,loopMax:0,decision:nil,entry:key,at:date)}
                pending?.seconds+=seconds;pending?.plays+=play;pending?.at=date
                if play>0{let best=max(pending?.loopMax ?? 0,loopCount);pending?.loopMax=best}
                if (pending?.seconds ?? 0) >= 5 || play>0{output+=flush()}
            }
        }
        previous=Previous(clock:clock,position:position)
        return output
    }
    public mutating func flush()->[ListeningDelta] {
        defer{pending=nil};return pending.map{[$0]} ?? []
    }
    public mutating func boundary(_ reason:ListenBoundary,at date:Date=Date())->[ListeningDelta] {
        var output=flush();previous=nil
        switch reason {
        case .pause,.seek:return output
        case .failure,.reset:decision=nil
        case .switchTrack,.ended:
            if let d=decision,d.seconds>=1,d.duration>0 {
                let coverage=d.intervals.reduce(0){$0+$1.upperBound-$1.lowerBound}/d.duration
                let kind:ListenDecision=coverage>=0.9 ? .completed:(reason == .switchTrack && coverage<0.2 && d.seconds<30 ? .skipped:.partial)
                output.append(ListeningDelta(track:d.track,day:d.day,seconds:0,local:false,plays:0,loopMax:0,decision:kind,entry:d.entry,at:date))
            }
            decision=nil
        }
        entry=nil;listened=0;counted=false
        if reason == .reset{loopID="";loopDay="";loopCount=0}
        return output
    }
}

/// R2 uses cumulative counters and compare-and-swap on the per-account object.
/// Keep each native installation's device ID stable, and never send another
/// device's counters back as local changes.
public struct ListeningStat:Codable,Equatable,Sendable {
    public var device:String,day:String,id:String,title:String,artist:String
    public var artists:[String]?,genres:[String]?
    public var seconds:Double=0,local:Double=0
    public var plays:Int=0,loopMax:Int?=nil,completed:Int?=nil,partial:Int?=nil,skipped:Int?=nil,removedLikes:Int?=nil
    public var key:String{PlaylistMix.key(device,day)+"|"+id}
    public init(device:String,day:String,track:Track){
        self.device=device;self.day=day;id=String(track.id.prefix(150));title=String(track.title.prefix(120));artist=String(track.artist.prefix(120))
        artists=track.artists.map{Array($0.prefix(20)).map{String($0.prefix(120))}}
        genres=track.genres.map{Array($0.prefix(8)).map{String($0.prefix(100))}}
    }
    public init?(raw:JSONValue) {
        guard let device=raw["device"].string,!device.isEmpty,device.count<=150,let day=raw["day"].string,ListeningDay.valid(day),let id=raw["id"].string,!id.isEmpty,id.count<=150 else{return nil}
        self.device=device;self.day=day;self.id=id;title=String((raw["title"].string ?? "Sin título").prefix(120));artist=String((raw["artist"].string ?? "Desconocido").prefix(120))
        artists=raw["artists"].array.map{Array($0.compactMap(\.string).prefix(20)).map{String($0.prefix(120))}}
        genres=raw["genres"].array.map{Array($0.compactMap(\.string).prefix(8)).map{String($0.prefix(100))}}
        seconds=MixPlan.clamp(raw["seconds"].number ?? 0,0,86400);local=MixPlan.clamp(raw["local"].number ?? 0,0,seconds)
        plays=Int(MixPlan.clamp(raw["plays"].number ?? 0,0,86400))
        func count(_ name:String)->Int?{raw[name].number.map{Int(MixPlan.clamp($0,0,86400))}}
        loopMax=count("loopMax");completed=count("completed");partial=count("partial");skipped=count("skipped");removedLikes=count("removedLikes")
    }
    public var raw:JSONValue {
        var value:[String:JSONValue]=["device":.string(device),"day":.string(day),"id":.string(id),"title":.string(title),"artist":.string(artist),"seconds":.number(seconds),"local":.number(local),"plays":.number(Double(plays))]
        if let artists{value["artists"] = .array(artists.map(JSONValue.string))}
        if let genres{value["genres"] = .array(genres.map(JSONValue.string))}
        for (key,count) in [("loopMax",loopMax),("completed",completed),("partial",partial),("skipped",skipped),("removedLikes",removedLikes)]{if let count{value[key] = .number(Double(count))}}
        return .object(value)
    }
    public mutating func add(_ delta:ListeningDelta){
        seconds=MixPlan.clamp(seconds+delta.seconds,0,86400);if delta.local{local=MixPlan.clamp(local+delta.seconds,0,seconds)}
        plays=min(86400,plays+delta.plays);if delta.loopMax>0{loopMax=max(loopMax ?? 0,delta.loopMax)}
        switch delta.decision {
        case .completed:completed=min(86400,(completed ?? 0)+1)
        case .partial:partial=min(86400,(partial ?? 0)+1)
        case .skipped:skipped=min(86400,(skipped ?? 0)+1)
        case .removedLikes:removedLikes=min(86400,(removedLikes ?? 0)+1)
        case nil:break
        }
        if let tags=delta.track.genres,!tags.isEmpty{genres=Array(tags.prefix(8))}
    }
    func merged(_ other:ListeningStat)->ListeningStat {
        var result=other
        result.seconds=max(seconds,other.seconds);result.local=max(local,other.local);result.plays=max(plays,other.plays)
        if result.artists?.isEmpty != false{result.artists=artists}
        if result.genres?.isEmpty != false{result.genres=genres}
        func maxCount(_ a:Int?,_ b:Int?)->Int?{a==nil && b==nil ? nil:max(a ?? 0,b ?? 0)}
        result.completed=maxCount(completed,other.completed);result.skipped=maxCount(skipped,other.skipped)
        result.partial=maxCount(partial,other.partial);result.removedLikes=maxCount(removedLikes,other.removedLikes);result.loopMax=maxCount(loopMax,other.loopMax)
        return result
    }
}
/// Global listening streak, matching the PWA: a day counts once across
/// devices; yesterday's chain stays active until the current day ends.
public enum GlobalListeningStreak{
    public static func current(_ rows:[ListeningStat],now:Date=Date(),calendar:Calendar = .current)->Int{
        let today=calendar.startOfDay(for:now)
        let days=Set(rows.lazy.filter{$0.seconds.isFinite && $0.seconds>0}.map(\.day))
        var date=today
        if !days.contains(ListeningDay.key(date,calendar:calendar)){
            guard let yesterday=calendar.date(byAdding:.day,value:-1,to:date) else{return 0}
            date=yesterday
        }
        var count=0
        while days.contains(ListeningDay.key(date,calendar:calendar)){
            count+=1
            guard let prior=calendar.date(byAdding:.day,value:-1,to:date),prior<date else{break}
            date=prior
        }
        return count
    }
}
public struct ListeningJournal:Codable,Sendable {
    public var device:String=UUID().uuidString.lowercased()
    public var version:String?
    public var rows:[ListeningStat]=[]
    public var dirty:Set<String>=[]
    public init(){}
    public mutating func record(_ delta:ListeningDelta,allowLocal:Bool=false){
        guard (allowLocal || !delta.track.isLocal),ListeningDay.valid(delta.day),!delta.track.id.isEmpty,delta.track.id.count<=150 else{return}
        var row=ListeningStat(device:device,day:delta.day,track:delta.track)
        if let i=rows.firstIndex(where:{$0.key==row.key}){rows[i].add(delta);row=rows[i]}
        else{row.add(delta);rows.append(row)}
        if !delta.track.isLocal { dirty.insert(row.key) }
    }
    public var patch:[ListeningStat]{Array(rows.filter{ $0.device==device && dirty.contains($0.key)}.prefix(250))}
    public mutating func integrate(snapshot:[ListeningStat],version:String?) {
        let remote=Dictionary(snapshot.map{($0.key,$0)},uniquingKeysWith:{$0.merged($1)})
        var merged=remote
        for row in rows where row.device==device{merged[row.key]=merged[row.key]?.merged(row) ?? row}
        rows=Array(merged.values).sorted{($0.day,$0.device,$0.id)<($1.day,$1.device,$1.id)}
        dirty=Set(rows.filter{$0.device==device && remote[$0.key] != $0}.map(\.key))
        self.version=version
    }
    public mutating func acknowledge(sent:[ListeningStat],version:String?){
        let current=Dictionary(rows.map{($0.key,$0)},uniquingKeysWith:{$0.merged($1)})
        for row in sent where current[row.key]==row{dirty.remove(row.key)}
        self.version=version
    }
}
