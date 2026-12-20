import Foundation

public struct RecentEvent:Codable,Equatable,Sendable{
    public let id:String,route:String?
    public init(id:String,route:String?=nil){
        self.id=id
        self.route=route.flatMap{r in r.count<=2048 && (r.hasPrefix("album:") && r.count>6 || r.hasPrefix("playlist:") && r.count>9) ? r:nil}
    }
}
public struct RecentCard:Identifiable,Sendable{
    public enum Kind:Sendable{case song,album,playlist}
    public let id:String,kind:Kind,title:String,subtitle:String,track:Track
    public init(id:String,kind:Kind,title:String,subtitle:String,track:Track){self.id=id;self.kind=kind;self.title=title;self.subtitle=subtitle;self.track=track}
}
public struct HomeRecents:Codable,Sendable{
    public private(set) var events:[RecentEvent]=[]
    public init(){}
    public mutating func record(_ event:RecentEvent)->Bool{
        guard !event.id.isEmpty,events.first != event else{return false}
        events.removeAll{$0==event};events.insert(event,at:0);events=Array(events.prefix(120));return true
    }
    public func cards(legacy:[String],limit:Int=10,track:(String)->Track?,collection:(String)->RecentCard?)->[RecentCard]{
        guard limit>0 else{return []}
        var output:[RecentCard]=[],seen=Set<String>()
        let known=Set(events.map(\.id))
        for row in events+legacy.filter{!known.contains($0)}.map({RecentEvent(id:$0)}){
            let card=row.route.flatMap(collection) ?? track(row.id).map{RecentCard(id:"song:"+$0.id,kind:.song,title:$0.title,subtitle:$0.artistLabel,track:$0)}
            guard let card,seen.insert(card.id).inserted else{continue}
            output.append(card);if output.count>=limit{break}
        }
        return output
    }
}
