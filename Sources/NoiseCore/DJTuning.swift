import Foundation

public struct DJTuning:Codable,Equatable,Sendable {
    public var nodeFreedom=65.0,continuity=75.0,variety=50.0,discovery=30.0
    public init(){}
    public var normalized:Self{
        var value=self
        for key in [\Self.nodeFreedom,\.continuity,\.variety,\.discovery]{
            let number=self[keyPath:key]
            value[keyPath:key]=number.isFinite ? max(0,min(100,number.rounded())):Self()[keyPath:key]
        }
        return value
    }
    public var radio:AutoplayTuning{
        var radio=AutoplayTuning()
        let t=normalized
        radio.artistSimilarity=100-t.nodeFreedom
        radio.genreSimilarity=100-t.nodeFreedom*0.55
        radio.continuity=t.continuity;radio.variety=t.variety;radio.discovery=t.discovery
        return radio
    }
}

public struct DJCommentary:Codable,Sendable {
    public private(set) var notes:[String]=[]
    public private(set) var last:Date
    public private(set) var entry:UUID?
    private var count=0
    public init(now:Date=Date()){last=now}
    public mutating func observe(entry:UUID,position:Double,now:Date=Date(),message:()->String?)->Bool{
        guard position>=12,self.entry != entry else{return false}
        self.entry=entry;count+=1
        guard count>=3,now.timeIntervalSince(last)>=120,let note=message(),!note.isEmpty else{return false}
        count=0;last=now;notes=Array((notes+[String(note.prefix(350))]).suffix(3));return true
    }
    public static func note(track:Track,previous:Track?,stats:[ListeningStat],favorites:[String],recent:[String],now:Date=Date(),calendar:Calendar = .current)->String?{
        let rows=stats.filter{$0.id==track.id},title=String(track.title.prefix(100))
        let today=ListeningDay.key(now,calendar:calendar)
        let cutoff=ListeningDay.key(calendar.date(byAdding:.day,value:-30,to:now) ?? now,calendar:calendar)
        let history=recent.dropFirst(recent.first==track.id ? 1:0).prefix(30)
        if let last=rows.map(\.day).filter({$0<today}).max(),last<cutoff,!history.contains(track.id),
           !rows.contains(where:{$0.day==today && ($0.plays>1 || $0.seconds>120)}){
            return "Hace tiempo que no escuchabas "+title+". Buena oportunidad para redescubrirla."
        }
        if favorites.contains(track.id){return title+" está entre tus favoritas. Un toque conocido para esta sesión."}
        if rows.reduce(0.0,{$0+$1.seconds})<90 && rows.reduce(0,{$0+$1.plays})<=1 {
            return "Quizá te guste "+title+". Tiene poca actividad en tu historial y encaja en esta selección."
        }
        let genres=Set((previous?.genres ?? []).map(DiscoveryGraph.genre))
        if let shared=track.genres?.first(where:{genres.contains(DiscoveryGraph.genre($0))}){
            return "Seguimos en una línea de "+shared+", sin cambiar de ambiente de golpe."
        }
        return nil
    }
}
