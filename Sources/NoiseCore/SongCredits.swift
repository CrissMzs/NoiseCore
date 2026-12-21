import Foundation

public enum CreditRole:String,CaseIterable,Codable,Sendable {
    case composers,performers,engineers,producers
    public var title:String {
        switch self {
        case .composers:return "Compositores"
        case .performers:return "Intérpretes"
        case .engineers:return "Ingeniería y mezcla"
        case .producers:return "Productores"
        }
    }
    init?(role:String) {
        let value=role.lowercased()
        if ["composer","songwriter","lyricist","author"].contains(where:value.contains) { self = .composers }
        else if ["engineer","mixing","mastering"].contains(where:value.contains) { self = .engineers }
        else if value.contains("producer") { self = .producers }
        else if ["main","featured","performer","artist","vocal"].contains(where:value.contains) { self = .performers }
        else { return nil }
    }
}

public struct SongCredits:Codable,Hashable,Sendable {
    public private(set) var names:[String:[String]]=[:]
    public private(set) var isrc:String?
    public private(set) var deezerID:String?
    public init() {}
    public subscript(_ role:CreditRole) -> [String] { names[role.rawValue] ?? [] }
    private mutating func add(_ name:String?,to role:CreditRole) {
        guard let name else { return }
        let clean=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(100))
        guard !clean.isEmpty,self[role].count < 8,!self[role].contains(clean) else { return }
        names[role.rawValue,default:[]].append(clean)
    }
    static func identifier(_ raw:JSONValue) -> String? {
        if let value=raw.string,value.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil { return value }
        if let n=raw.number,(1...9e15).contains(n),n.rounded()==n { return String(Int64(n)) }
        return nil
    }
    mutating func merge(_ row:JSONValue) {
        for data in [row,row["musicMetadata"]] {
            isrc=data["isrc"].string ?? isrc
            deezerID=Self.identifier(data["deezer_track_id"]) ?? Self.identifier(data["deezerTrackId"]) ?? deezerID
            for role in CreditRole.allCases {
                for key in [role.rawValue,String(role.rawValue.dropLast())] {
                    for value in data[key].array ?? [data[key]] { add(value.string,to:role) }
                }
            }
        }
    }
    static func list(_ value:JSONValue) -> [JSONValue] { value.array ?? value["data"].array ?? [] }
    public init(track:Track,remote:JSONValue?=nil) {
        self=track.audioMetadata?.credits ?? Self()
        for name in track.artists ?? [] { add(name,to:.performers) }
        if self[.performers].isEmpty { add(track.artist,to:.performers) }
        guard let remote else { return }
        add(remote["artist"]["name"].string,to:.performers)
        for credit in Self.list(remote["contributors"])+Self.list(remote["credits"]) {
            let name=credit["name"].string ?? credit["artist"]["name"].string ?? credit["contributor"]["name"].string
            let roles=(credit["role"].array ?? [credit["role"]])+Self.list(credit["roles"])
            for role in roles {
                let title=role.string ?? role["name"].string ?? role["role"].string ?? ""
                if let key=CreditRole(role:title) { add(name,to:key) }
            }
        }
    }
    public static func matches(_ row:JSONValue,track:Track) -> Bool {
        func key(_ raw:String?) -> String {
            (raw ?? "").precomposedStringWithCompatibilityMapping
                .replacingOccurrences(of:"[‘’ʼ]",with:"'",options:.regularExpression)
                .replacingOccurrences(of:"[‐‑‒–—−]",with:"-",options:.regularExpression)
                .replacingOccurrences(of:"[\\u200B-\\u200D\\uFEFF]",with:"",options:.regularExpression)
                .trimmingCharacters(in:.whitespacesAndNewlines).folded
        }
        let album=key(track.album),title=key(track.title)
        guard !album.isEmpty,!title.isEmpty,album==key(row["album"]["title"].string),title==key(row["title"].string) else { return false }
        if let wanted=track.audioMetadata?.credits?.isrc, !wanted.isEmpty, let actual=row["isrc"].string,!actual.isEmpty,
           wanted.uppercased() != actual.uppercased() { return false }
        let artists=Set(([track.artist]+(track.artists ?? [])).map{key($0)}).subtracting([""])
        let credits=[row["artist"]]+list(row["contributors"])
        return credits.contains { artists.contains(key($0["name"].string)) }
    }
    public static func cacheKey(_ song:Track) -> String {
        "song-dna-"+OfflineStore.digest([song.id,song.title,song.album ?? "",song.artist,song.audioMetadata?.credits?.isrc ?? ""].joined(separator:"|"))
    }
}

extension CloudClient {
    public func songCredits(_ song:Track) async throws -> SongCredits {
        guard !song.isLocal else { throw NoiseError.invalidFile }
        if let id=song.audioMetadata?.credits?.deezerID {
            do {
                let raw=try await deezerCatalog(path:"track/"+id)
                if SongCredits.matches(raw,track:song) { return SongCredits(track:song,remote:raw) }
            } catch NoiseError.remote(404) {}
        }
        let primary=song.artists?.first ?? song.artist
        for query in [primary+" "+song.title,song.title+" "+(song.album ?? "")] {
            try Task.checkCancellation()
            let data=try await deezerCatalog(path:"search",query:String(query.prefix(250)))
            let matches=SongCredits.list(data).filter { SongCredits.matches($0,track:song) }
            var ids=Set(matches.compactMap { SongCredits.identifier($0["id"]) })
            if ids.count>1,let code=song.audioMetadata?.credits?.isrc,!code.isEmpty {
                let exact=matches.filter { $0["isrc"].string?.uppercased()==code.uppercased() }
                if exact.count==1 { ids=Set(exact.compactMap { SongCredits.identifier($0["id"]) }) }
            }
            if ids.isEmpty { continue }
            guard ids.count==1,let id=ids.first else { throw NoiseError.invalidResponse }
            let detail=try await deezerCatalog(path:"track/"+id)
            guard SongCredits.matches(detail,track:song) else { throw NoiseError.invalidResponse }
            return SongCredits(track:song,remote:detail)
        }
        throw NoiseError.invalidResponse
    }
}
