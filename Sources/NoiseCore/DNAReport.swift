import Foundation

public struct DNAReport: Sendable {
    public struct Decision: Identifiable, Sendable {
        public let id:String, title:String, artist:String
        public let counts:[String:Int], evidence:Double, score:PersonalDNA.Score
    }
    public static let rules = [("favorite","Favorita",5.0),("completed","Escucha completa",3.0),("partial","Escucha parcial",0.4),("skipped","Omisión",-3.0),("removedLikes","Quitada de favoritas",-1.5)]
    public let counts:[String:Double], artists:[String:Double], genres:[String:Double]
    public let tracks:[Decision], total:Int, updated:String?
    public init(_ value:JSONValue, catalog:[Track], now:Date = Date()) throws {
        guard let stats = value["rows"].array, let favorites = value["favorites"].array else { throw NoiseError.invalidResponse }
        let likes = Set(favorites.compactMap(\.string))
        let model = PersonalDNA(catalog:catalog,stats:stats,favorites:Array(likes),now:now)
        updated = value["updatedAt"].string
        counts = model.signalCounts
        artists = model.artists
        genres = model.genres
        total = model.direct.count
        let top = model.direct.sorted { a,b in
            abs(a.value) == abs(b.value) ? a.key < b.key : abs(a.value) > abs(b.value)
        }.prefix(100)
        let wanted = Set(top.map(\.key))
        var byID = Dictionary(catalog.map { ($0.id,$0) },uniquingKeysWith:{ _,last in last })
        var signals = [String:[String:Int]]()
        for row in stats {
            guard let id = row["id"].string, wanted.contains(id) else { continue }
            for (key,_,_) in Self.rules where key != "favorite" {
                if let number = row[key].number, number > 0 { signals[id,default:[:]][key,default:0] += Int(min(number,86400)) }
            }
            if byID[id] == nil {
                var track = Track(id:id,title:row["title"].string ?? id,artist:row["artist"].string ?? "",duration:0)
                track.artists = row["artists"].array?.compactMap(\.string)
                track.genres = row["genres"].array?.compactMap(\.string)
                byID[id] = track
            }
        }
        tracks = top.map { id,points in
            let track = byID[id] ?? Track(id:id,title:id,artist:"",duration:0)
            var data = signals[id] ?? [:]
            if likes.contains(id) { data["favorite"] = 1 }
            return Decision(id:id,title:track.title,artist:track.artistLabel,counts:data,evidence:points,score:model.explain(track))
        }
    }
}
