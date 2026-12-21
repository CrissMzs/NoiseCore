import Foundation
public enum MomentPeriod:Int,CaseIterable,Identifiable,Sendable{
    case dawn,morning,afternoon,night
    public var id:Int{rawValue}
    public var label:String{switch self{case .dawn:return "Madrugada";case .morning:return "Mañana";case .afternoon:return "Tarde";case .night:return "Noche"}}
    public var greeting:String{switch self{case .dawn:return "De madrugada";case .morning:return "Buenos días";case .afternoon:return "Buenas tardes";case .night:return "Buenas noches"}}
    public static func at(_ date:Date=Date(),calendar:Calendar = .current)->Self{Self(rawValue:calendar.component(.hour,from:date)/6) ?? .night}
}
public struct MomentRow:Codable,Sendable,Equatable{
    public var id:String,day:String,slot:Int,seconds:Double
    public var key:String{PlaylistMix.key(day,String(slot))+"|"+id}
    public init(id:String,day:String,slot:Int,seconds:Double){self.id=id;self.day=day;self.slot=slot;self.seconds=seconds}
    public var valid:Bool{!id.isEmpty && id.count<=150 && ListeningDay.valid(day) && (0...3).contains(slot) && seconds.isFinite && seconds>0}
    public var raw:JSONValue{.object(["id":.string(id),"day":.string(day),"slot":.number(Double(slot)),"seconds":.number(seconds)])}
    public init?(raw:JSONValue){
        guard let id=raw["id"].string,let day=raw["day"].string,let slot=raw["slot"].number,slot.isFinite,slot.rounded()==slot,(0...3).contains(slot),let seconds=raw["seconds"].number else{return nil}
        self.init(id:id,day:day,slot:Int(slot),seconds:seconds);guard valid else{return nil}
    }
}
public struct MomentJournal:Codable,Sendable{
    public var device=UUID().uuidString.lowercased()
    private var local:[String:MomentRow]=[:],remote:[String:MomentRow]=[:],acked:[String:Double]=[:]
    public init(){}
    public var patch:[MomentRow]{Array(local.values.filter{!$0.id.hasPrefix("local-") && $0.seconds>(acked[$0.key] ?? 0)}.sorted{$0.key<$1.key}.prefix(250))}
    public var rows:[MomentRow]{
        var combined=remote
        for (key,row) in local{var value=row;value.seconds+=remote[key]?.seconds ?? 0;combined[key]=value}
        return Array(combined.values)
    }
    public mutating func record(_ delta:ListeningDelta,calendar:Calendar = .current,allowLocal:Bool=false){
        guard allowLocal || !delta.track.isLocal else{return}
        let row=MomentRow(id:delta.track.id,day:delta.day,slot:MomentPeriod.at(delta.at,calendar:calendar).rawValue,seconds:delta.seconds)
        guard row.valid else{return}
        var value=local[row.key] ?? row
        value.seconds=min(86400,(local[row.key]?.seconds ?? 0)+row.seconds);local[row.key]=value
        if local.count>4100{prune(now:delta.at,calendar:calendar)}
    }
    public mutating func acknowledge(sent:[MomentRow],others:[MomentRow],now:Date=Date(),calendar:Calendar = .current){
        remote=[:]
        for row in others where row.valid{if row.seconds>(remote[row.key]?.seconds ?? 0){remote[row.key]=row}}
        for row in sent where local[row.key] != nil{acked[row.key]=max(acked[row.key] ?? 0,row.seconds)}
        prune(now:now,calendar:calendar)
    }
    public mutating func prune(now:Date=Date(),calendar:Calendar = .current){
        let cutoff=calendar.date(byAdding:.day,value:-59,to:now).map{ListeningDay.key($0,calendar:calendar)} ?? ""
        func retained(_ values:[String:MomentRow])->[String:MomentRow]{
            let rows=values.values.filter{$0.valid && $0.day>=cutoff}.sorted{a,b in
                if a.day != b.day{return a.day>b.day}
                if a.seconds != b.seconds{return a.seconds>b.seconds}
                return a.key<b.key
            }
            return Dictionary(uniqueKeysWithValues:rows.prefix(4000).map{($0.key,$0)})
        }
        local=retained(local);remote=retained(remote);acked=acked.filter{local[$0.key] != nil}
    }
}
public struct MomentSelection:Sendable{
    public enum Source:String,Sendable{case hour,weekday,general,none}
    public let period:MomentPeriod,source:Source,tracks:[Track]
    public var ready:Bool{source == .hour && !tracks.isEmpty}
    public init(catalog:[Track],daily:[ListeningStat],hourly:[MomentRow],now:Date=Date(),calendar:Calendar = .current){
        let p=MomentPeriod.at(now,calendar:calendar);period=p
        let today=ListeningDay.key(now,calendar:calendar),cut=calendar.date(byAdding:.day,value:-59,to:now).map{ListeningDay.key($0,calendar:calendar)} ?? today
        let by=Dictionary(catalog.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        func valid(_ row:MomentRow)->Bool{row.valid && by[row.id] != nil && row.day>=cut && row.day<=today}
        let hours=hourly.filter{valid($0) && $0.slot==p.rawValue}
        let days=daily.map{MomentRow(id:$0.id,day:$0.day,slot:p.rawValue,seconds:$0.seconds)}.filter(valid)
        let weekday=calendar.component(.weekday,from:now)
        func date(_ day:String)->Date?{
            let n=day.split(separator:"-").compactMap{Int($0)}
            guard n.count==3 else{return nil};return calendar.date(from:DateComponents(year:n[0],month:n[1],day:n[2],hour:12))
        }
        let sameDay=days.filter{row in date(row.day).map{calendar.component(.weekday,from:$0)==weekday} ?? false}
        func enough(_ rows:[MomentRow],_ n:Int)->Bool{Set(rows.map(\.day)).count>=n && rows.reduce(0){$0+$1.seconds}>=300}
        let source:Source=enough(hours,3) ? .hour:enough(sameDay,2) ? .weekday:days.isEmpty ? .none:.general
        self.source=source
        let rows=source == .hour ? hours:source == .weekday ? sameDay:days
        var scores:[String:Double]=[:]
        for row in rows{
            let age=Double(max(0,calendar.dateComponents([.day],from:date(row.day) ?? now,to:date(today) ?? now).day ?? 0))
            scores[row.id,default:0]+=row.seconds/(1+age/30)
        }
        let ranked=scores.sorted{a,b in a.value==b.value ? a.key<b.key:a.value>b.value}
        tracks=ranked.prefix(30).compactMap{by[$0.key]}
    }
}
