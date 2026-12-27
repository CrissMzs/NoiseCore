import Foundation

public struct AnnualWindow: Sendable, Equatable, Identifiable {
    public var id:String { (preview ? "annual-preview-" : "annual-")+String(year) }
    public let year:Int
    public let preview:Bool
    public let start:String
    public let end:String
    public let through:String
    public static var calendar:Calendar {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(identifier:"America/Mexico_City")!
        return cal
    }
    public static func previewAllowed(_ now:Date=Date())->Bool {
        let key=ListeningDay.key(now,calendar:calendar)
        return key >= "2026-12-25" && key <= "2026-12-31"
    }
    public static func visible(_ now:Date=Date(),preview:Bool=false)->Bool {
        let c=calendar
        return (c.component(.year,from:now)>=2027 && c.component(.month,from:now)==12) || (preview && previewAllowed(now))
    }
    public init(now:Date=Date(),forcePreview:Bool=false){
        let c=Self.calendar
        preview=forcePreview && Self.previewAllowed(now)
        year=c.component(.year,from:now)+(preview ? 1:0)
        start="\(year-1)-12-01";end="\(year)-11-30"
        through=min(ListeningDay.key(now,calendar:c),end)
    }
    public static func cutoff(_ now:Date=Date())->String{
        let c=calendar,year=c.component(.year,from:now)
        let jan1=c.component(.month,from:now)==1 && c.component(.day,from:now)==1
        return "\(year-(jan1 ? 2:1))-12-01"
    }
}

public struct AnnualWrapped:Sendable,Identifiable {
    public var id:String{window.id}
    public struct Month:Identifiable,Sendable{
        public let id:String,name:String
        public var seconds:Double=0,newSongs:Int=0,plays:Int=0,leader:String=""
    }
    public let window:AnnualWindow
    public let recap:WrappedSummary
    public let months:[Month]
    public let activeDays:Set<String>
    public let local:Double
    public let firstDay:String?
    public var offlineShare:Int{recap.seconds>0 ? Int((100*local/recap.seconds).rounded()):0}
    public var average:Double{activeDays.isEmpty ? 0:recap.seconds/Double(activeDays.count)}
    public var bestMonth:Month?{months.filter{$0.seconds>0}.max{$0.seconds<$1.seconds}}
    public static let durations:[Double]=[8.5,11,10.5,10,12,11,12.5,12,11.5,12.5,11,12,10.5,12.5,11.5,12.5,12,12,14.5,16]
    public init(rows:[ListeningStat],now:Date=Date(),preview:Bool=false){
        let w=AnnualWindow(now:now,forcePreview:preview);window=w
        let selected=rows.filter{$0.day>=w.start && $0.day<=w.through && $0.seconds.isFinite && $0.seconds>0}
        recap=WrappedSummary(rows:selected,now:now,calendar:AnnualWindow.calendar,annual:w)
        activeDays=Set(selected.map(\.day));firstDay=activeDays.min()
        local=selected.reduce(0){$0+min($1.seconds,max(0,$1.local))}
        let labels=["Dic","Ene","Feb","Mar","Abr","May","Jun","Jul","Ago","Sep","Oct","Nov"]
        var first:[String:String]=[:]
        for row in selected{first[row.id]=min(first[row.id] ?? row.day,row.day)}
        months=(0..<12).map{i in
            let key=i==0 ? "\(w.year-1)-12":String(format:"%04d-%02d",w.year,i)
            let subset=selected.filter{$0.day.hasPrefix(key+"-")}
            var leaders:[String:Double]=[:]
            for row in subset{for artist in Set(row.artists ?? [row.artist]){leaders[artist,default:0]+=row.seconds}}
            return Month(id:key,name:labels[i],seconds:subset.reduce(0){$0+$1.seconds},newSongs:first.values.filter{$0.hasPrefix(key+"-")}.count,plays:subset.reduce(0){$0+max(0,$1.plays)},leader:leaders.max{$0.value<$1.value}?.key ?? "")
        }
    }
}

public extension ListeningJournal {
    mutating func retainCurrentCycles(now:Date=Date()){
        let cutoff=AnnualWindow.cutoff(now)
        rows.removeAll{$0.day<cutoff}
        dirty.formIntersection(Set(rows.map(\.key)))
    }
}
