import Foundation

/// Port of createADN (music-discovery.js) and blendCandidates (noise-blend.js).
/// Only ranked track IDs leave the device when the user expressly consents.
public struct PersonalDNA: Sendable {
    public struct Score: Sendable, Equatable {
        public var song: Double
        public var artist: Double
        public var genre: Double
        public var total: Double { song + artist + genre }
    }
    private static let rules: [(String, Double)] = [("completed",3),("partial",0.4),("skipped",-3),("removedLikes",-1.5)]
    private static let aliases = ["hip hop rap":"hip hop","rap hip hop":"hip hop","hiphop":"hip hop","rap":"hip hop","regueton":"reggaeton","reggaeton":"reggaeton","r b":"rnb","r and b":"rnb","rhythm and blues":"rnb","musica latina":"latin","latin music":"latin","electronica":"electronic","musica electronica":"electronic","electronic music":"electronic","musica clasica":"classical","classical music":"classical","musica mexicana":"regional mexican","regional mexicano":"regional mexican","rnb":"rnb","r and b soul":"rnb","hip hop urbano":"hip hop","reggaeton latino":"reggaeton","musica de banda":"banda","musica de salsa":"salsa","musica country":"country"]
    public private(set) var signalCounts: [String: Double] = [:]
    public private(set) var direct: [String: Double] = [:]
    public private(set) var artists: [String: Double] = [:]
    public private(set) var genres: [String: Double] = [:]
    private var historical: [String: Double] = [:]
    private static func words(_ value: String) -> [String] {
        value.folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    private static func unique(_ values: [String]) -> [String] {
        var keys = Set<String>(); return values.filter { keys.insert($0).inserted }
    }
    private static func names(_ names: [String]) -> [String] {
        unique(names.map { words($0).joined() }.filter { !$0.isEmpty && $0 != "desconocido" })
    }
    private static func genreKeys(_ values: [String]) -> [String] {
        unique(values.filter { $0.count <= 100 }.map { words($0).joined(separator:" ") }.map { aliases[$0] ?? $0 }.filter { !$0.isEmpty })
    }
    private static func names(_ t: Track) -> [String] { names(t.artists?.isEmpty == false ? t.artists! : [t.artist]) }
    private static func keys(_ t: Track) -> [String] { genreKeys(t.genres ?? []) }
    private static func count(_ row: JSONValue, _ key: String) -> Double {
        guard let n = row[key].number, n.isFinite else { return 0 }
        return max(0,n)
    }
    public init(catalog: [Track], stats: [JSONValue], favorites: [String], now: Date = Date(), timezone: TimeZone = .current) {
        let byID = Dictionary(catalog.map { ($0.id,$0) },uniquingKeysWith:{_,new in new})
        let parser = DateFormatter()
        parser.locale = Locale(identifier:"en_US_POSIX"); parser.timeZone = timezone
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var metadata: [String: JSONValue] = [:]
        for (key,_) in Self.rules { signalCounts[key] = 0 }; signalCounts["favorite"] = 0
        var dateWeights:[String:Double]=[:]
        for row in stats {
            if Task.isCancelled{break}
            guard let id = row["id"].string,!id.isEmpty else { continue }
            let day=row["day"].string ?? ""
            let decay:Double
            if let cached=dateWeights[day]{decay=cached}else{
                let date=parser.date(from:day+"T12:00:00") ?? now
                decay=pow(2,-max(0,now.timeIntervalSince(date)/86400)/90);dateWeights[day]=decay
            }
            var signaled = false
            for (key,weight) in Self.rules {
                let n=Self.count(row,key); guard n>0 else{continue}
                signaled=true
                direct[id,default:0] += n*weight*decay
                signalCounts[key,default:0] += n
                if metadata[id]==nil{metadata[id]=row}
            }
            if !signaled { historical[id,default:0] += Self.count(row,"seconds")/60 + 2*Self.count(row,"plays") }
        }
        for id in Set(favorites) { direct[id,default:0] += 5; signalCounts["favorite",default:0]+=1 }
        for (id,points) in direct {
            if Task.isCancelled{break}
            let names:[String], tags:[String]
            if let track=byID[id] {names=Self.names(track);tags=Self.keys(track)}
            else if let row=metadata[id] {
                let values=row["artists"].array?.compactMap(\.string) ?? []
                names=Self.names(values.isEmpty ? [row["artist"].string ?? ""] : values)
                let genres=row["genres"].array?.compactMap(\.string) ?? []
                tags=Self.genreKeys(genres.isEmpty ? [row["genre"].string ?? ""] : genres)
            } else { continue }
            for key in names {artists[key,default:0] += points/Double(max(1,names.count))}
            for key in tags {genres[key,default:0] += points/Double(max(1,tags.count))}
        }
    }
    public func explain(_ track: Track) -> Score {
        func mean(_ keys:[String],_ map:[String:Double])->Double{
            keys.isEmpty ? 0 : keys.reduce(0){$0+tanh((map[$1] ?? 0)/12)}/Double(keys.count)
        }
        return Score(song:0.5*tanh((direct[track.id] ?? 0)/8),artist:0.3*mean(Self.names(track),artists),genre:0.2*mean(Self.keys(track),genres))
    }
    public func blendCandidates(_ catalog: [Track], limit: Int = 80) -> [String] {
        let cap=max(0,min(80,limit));guard cap>0 else{return []}
        var pool: [String: Track] = [:]
        for track in catalog {
            if !track.id.isEmpty, track.visible != false, !track.isLocal, track.source != nil {
                pool[track.id] = track
            }
        }
        var ranked: [(track: Track, score: Double)] = []
        for track in pool.values {
            var boost: Double = 0
            if (direct[track.id] ?? 0) == 0 {
                let history: Double = historical[track.id] ?? 0
                boost = 0.08 * tanh(log1p(history) / 4.0)
            }
            let score = explain(track).total + boost
            if score.isFinite && score > 0 { ranked.append((track, score)) }
        }
        ranked.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.track.id < b.track.id
        }
        var result:[String]=[], counts:[String:Int]=[:]
        for (track,_) in ranked {
            let primary=Self.names(track).first ?? track.id
            guard counts[primary,default:0]<5 else{continue}
            counts[primary,default:0]+=1;result.append(track.id)
            if result.count>=cap{break}
        }
        return result
    }
}

public enum BlendAction: String, Sendable { case status, invite, accept, reject, cancel }
public struct BlendState: Sendable, Equatable {
    public enum Status: String, Sendable { case new, waiting, invited, ready, rejected, cancelled, insufficient }
    public let status: Status
    public let invitationID: String?
    public let inviter: String?
    public let id: String?
    public let tracks: [String]
    public let changed: Bool
    public init(_ value: JSONValue) throws {
        guard let raw=value["status"].string,let status=Status(rawValue:raw) else {throw NoiseError.invalidResponse}
        self.status=status
        invitationID=value["invitation_id"].string; inviter=value["inviter"].string
        id=value["id"].string;changed=value["changed"].bool ?? false
        tracks=value["tracks"].array?.compactMap(\.string) ?? []
        if status == .waiting || status == .invited {
            guard let invitationID,UUID(uuidString:invitationID) != nil,let inviter,UUID(uuidString:inviter) != nil else {throw NoiseError.invalidResponse}
        }
        if status == .ready {
            guard let id,UUID(uuidString:id) != nil,!tracks.isEmpty,tracks.count<=30,Set(tracks).count==tracks.count,tracks.allSatisfy({UUID(uuidString:$0) != nil}) else{throw NoiseError.invalidResponse}
        }
    }
}
