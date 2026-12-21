import Foundation

public struct ListeningSession:Codable,Identifiable,Equatable,Sendable {
    public struct Entry:Codable,Equatable,Sendable {
        public var id:String,key:String,seconds:Double,plays:Int
    }
    public var id:String,day:String,start:Double,end:Double,entries:[Entry]
    public var seconds:Double{entries.reduce(0){$0+$1.seconds}}
    public var trackIDs:[String]{var seen=Set<String>();return entries.map(\.id).filter{seen.insert($0).inserted}}
}
public struct ListeningSessions:Codable,Sendable {
    public var rows:[ListeningSession]=[]
    public init(){}
    public mutating func record(_ delta:ListeningDelta,allowLocal:Bool=false){
        guard delta.seconds.isFinite,delta.seconds>0,ListeningDay.valid(delta.day),(allowLocal || !delta.track.isLocal) else{return}
        let time=delta.at.timeIntervalSince1970*1000
        if !rows.contains(where:{$0.day==delta.day}){
            rows.append(ListeningSession(id:delta.day,day:delta.day,start:time-delta.seconds*1000,end:time,entries:[]))
            rows.sort{$0.day>$1.day};rows=Array(rows.prefix(120))
        }
        guard let index=rows.firstIndex(where:{$0.day==delta.day}) else{return}
        var row=rows[index]
        let key=delta.entry.uuidString.lowercased()
        if let last=row.entries.last,last.id==delta.track.id,last.key==key,!(delta.plays>0 && last.plays>0) {
            row.entries[row.entries.count-1].seconds+=delta.seconds;row.entries[row.entries.count-1].plays+=delta.plays
        }else{row.entries.append(.init(id:delta.track.id,key:key,seconds:delta.seconds,plays:delta.plays))}
        row.end=max(row.end,time);rows[index]=row
    }
    public func visible(now:Date=Date(),calendar:Calendar = .current)->[ListeningSession]{
        let day=ListeningDay.key(now,calendar:calendar),hour=calendar.component(.hour,from:now)
        return rows.filter{$0.day<day || ($0.day==day && hour>=20)}
    }
}
public struct ListeningSummary:Sendable {
    public enum Period:String,CaseIterable,Identifiable,Sendable {
        case today,week,month,all
        public var id:String{rawValue}
        public var label:String{switch self{case .today:return "Hoy";case .week:return "Semana";case .month:return "Mes";case .all:return "Todo"}}
        var days:Int{switch self{case .today:return 1;case .week,.all:return 7;case .month:return 30}}
    }
    public struct Rank:Identifiable,Sendable {
        public var id:String,name:String,subtitle:String,seconds:Double,plays:Int
    }
    public struct Day:Identifiable,Sendable{public var id:String,seconds:Double}
    public var seconds:Double=0,local:Double=0
    public var plays:Int=0,artists:Int=0
    public var topSongs:[Rank]=[],topArtists:[Rank]=[],topGenres:[Rank]=[],daily:[Day]=[]
    public var offline:Int{seconds>0 ? Int((local/seconds*100).rounded()):0}
    public init(rows:[ListeningStat],period:Period,now:Date=Date(),calendar:Calendar = .current){
        let dates=(0..<period.days).compactMap{calendar.date(byAdding:.day,value:$0-period.days+1,to:now)}.map{ListeningDay.key($0,calendar:calendar)}
        let included=Set(dates)
        var songs:[String:Rank]=[:],artistsMap:[String:Rank]=[:],genres:[String:Rank]=[:],days:[String:Double]=[:]
        func add(_ map:inout [String:Rank],key:String,name:String,subtitle:String="",row:ListeningStat){
            var entry=map[key] ?? Rank(id:key,name:name,subtitle:subtitle,seconds:0,plays:0)
            entry.seconds+=row.seconds;entry.plays+=row.plays;map[key]=entry
        }
        for row in rows where row.seconds>0 && (period == .all || included.contains(row.day)){
            seconds+=row.seconds;local+=row.local;plays+=row.plays;days[row.day,default:0]+=row.seconds
            let names=row.artists?.isEmpty==false ? row.artists!:[row.artist]
            for name in Set(names){add(&artistsMap,key:name.folded,name:name,row:row)}
            for name in Set(row.genres ?? []){add(&genres,key:name.folded,name:name,row:row)}
            add(&songs,key:row.id,name:row.title,subtitle:names.joined(separator:", "),row:row)
        }
        func rank(_ map:[String:Rank])->[Rank]{
            Array(map.values.sorted{a,b in
                if a.seconds != b.seconds{return a.seconds>b.seconds}
                if a.plays != b.plays{return a.plays>b.plays}
                return a.id<b.id
            }.prefix(10))
        }
        artists=artistsMap.count;topArtists=rank(artistsMap);topSongs=rank(songs);topGenres=rank(genres)
        daily=dates.map{Day(id:$0,seconds:days[$0] ?? 0)}
    }
}
