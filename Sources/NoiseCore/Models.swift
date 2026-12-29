import Foundation

public struct TrackAudioMetadata:Codable,Hashable,Sendable {
    public var credits:SongCredits?
    public var rawMetadata:[String:JSONValue]?
    public var rank:Double?,energy:Double?,bpm:Double?,danceability:Double?,valence:Double?,acousticness:Double?,gain:Double?
    public var language:String?,label:String?
    public init(){}
    public mutating func merge(_ raw:JSONValue,preserveRaw:Bool=false){
        if let fields=preserveRaw ? raw.object:raw["musicMetadata"].object {
            var stored=rawMetadata ?? [:];stored.merge(fields){_,new in new};rawMetadata=stored
        }
        var roles=credits ?? SongCredits();roles.merge(raw);credits=roles
        func value(_ keys:[String],min lower:Double,max upper:Double)->Double?{
            for key in keys{for row in [raw,raw["audioFeatures"],raw["musicMetadata"]]{if let v=row[key].number,v.isFinite,(lower...upper).contains(v){return v}}};return nil
        }
        rank=value(["rank","popularity"],min:0.00001,max:1e12) ?? rank
        energy=value(["energy","intensity"],min:0,max:1) ?? energy
        bpm=value(["bpm","tempo"],min:40,max:240) ?? bpm
        danceability=value(["danceability"],min:0,max:1) ?? danceability
        valence=value(["valence"],min:0,max:1) ?? valence
        acousticness=value(["acousticness"],min:0,max:1) ?? acousticness
        gain=value(["gain","loudness"],min:-80,max:20) ?? gain
        language=[raw["language"],raw["lyricsLanguage"],raw["lyrics_language"],raw["musicMetadata"]["language"],raw["musicMetadata"]["lyrics_language"]].compactMap(\.string).first ?? language
        label=[raw["recordLabel"],raw["label"],raw["musicMetadata"]["label"]].compactMap(\.string).first ?? label
    }
}

public struct Track: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var artist: String
    public var artists: [String]?
    public var album: String?
    public var albumArtist: String?
    public var duration: Double
    public var trackNumber: Int?
    public var discNumber: Int?
    public var coverKey: String?
    public var cover: String?
    public var sources: [String: String]
    public var quality: String?
    public var metadataVersion:Int?
    public var genreIndexed:Bool?
    public var createdAt: String?
    public var genres: [String]?
    public var tags:[String]?
    public var year: Int?
    public var explicit_lyrics: Bool?
    public var visible: Bool?
    public var localPath: String?
    public var audioMetadata:TrackAudioMetadata?
    public var releaseType:String?
    public var releaseTypeFromSpotify:Bool?
    public var releaseTrackCount:Int?

    public init(id: String, title: String, artist: String, album: String? = nil, duration: Double, sources: [String: String] = [:], localPath: String? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.album = album
        self.duration = duration.isFinite ? max(0, duration) : 0; self.sources = sources; self.localPath = localPath
    }
    public init?(remote: JSONValue) {
        guard let id = remote["id"].string, UUID(uuidString: id) != nil,
              let title = remote["title"].string, let artist = remote["artist"].string, remote["visible"].bool != false,
              let sources = remote["sources"].object else { return nil }
        self.init(id: id, title: title, artist: artist, album: remote["album"].string,
                  duration: remote["duration"].number ?? 0, sources: sources.compactMapValues(\.string))
        artists = remote["artists"].array?.compactMap(\.string)
        albumArtist = remote["albumArtist"].string
        trackNumber = Self.integer(remote["trackNumber"]); discNumber = Self.integer(remote["discNumber"])
        coverKey = remote["coverKey"].string; cover = remote["cover"].string
        quality = remote["quality"].string; metadataVersion=Self.integer(remote["metadataVersion"]); createdAt = remote["createdAt"].string
        let remoteGenres=remote["genres"].array?.compactMap(\.string) ?? []
        genres = remoteGenres.isEmpty ? remote["genre"].string.map { [$0] }:remoteGenres
        tags=remote["tags"].array?.compactMap(\.string)
        year = Self.integer(remote["year"]); explicit_lyrics = remote["explicit_lyrics"].bool ?? remote["explicit_content_lyrics"].bool
        visible = remote["visible"].bool
        mergeReleaseMetadata(remote)
        var meta=TrackAudioMetadata();meta.merge(remote);audioMetadata=meta
    }
    mutating func mergeReleaseMetadata(_ raw:JSONValue){
        for row in [raw["musicMetadata"],raw]{
            if let type=row["record_type"].string{releaseType=type;releaseTypeFromSpotify=false}
            else if let type=row["album_type"].string ?? row["album_group"].string{releaseType=type;releaseTypeFromSpotify=true}
            if let count=Self.integer(row["track_count"]) ?? Self.integer(row["total_tracks"]) ?? Self.integer(row["nb_tracks"]){releaseTrackCount=count}
        }
    }
    private static func integer(_ value: JSONValue) -> Int? {
        guard let n = value.number, n.isFinite, n >= 0, n < Double(Int32.max) else { return nil }; return Int(n)
    }
    public var artistLabel: String { (artists?.isEmpty == false) ? artists!.joined(separator: ", ") : artist }
    public var albumLabel: String { album?.isEmpty == false ? album! : "Sencillo" }
    public var albumKey: String { (albumArtist ?? artist).folded + "\u{001F}" + albumLabel.folded }
    public var source: String? { sources["128"] ?? sources["original"] ?? sources.sorted(by: { $0.key < $1.key }).first?.value }
    public var isLocal: Bool { localPath != nil }
    public func matches(_ query: String) -> Bool {
        query.folded.split(separator: " ").allSatisfy { (title + " " + artistLabel + " " + albumLabel + " " + (genres ?? []).joined(separator: " ")).folded.contains($0) }
    }
    public func withoutEphemeralCover() -> Track { var t = self; if t.cover?.hasPrefix("https:") == true { t.cover = nil }; return t }
}

public extension String {
    var folded: String { folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es")).lowercased() }
}
public struct CatalogPage: Sendable {
    public var tracks: [Track]; public var cursor: String?
    public init(_ response: JSONValue) throws {
        guard let rows = response["tracks"].array else { throw NoiseError.invalidResponse }
        tracks = rows.compactMap(Track.init(remote:)); cursor = response["cursor"].string
    }
}
public struct CatalogAccumulator {
    private var byID: [String: Track] = [:]
    private var seen: Set<String> = []
    private var genres: [String: JSONValue] = [:], metadata: [String: JSONValue] = [:]
    public init() {}
    public mutating func append(_ response: JSONValue) throws -> String? {
        let page = try CatalogPage(response)
        if let index = response["genreIndex"].object { genres.merge(index) { _, new in new } }
        if let index = response["metadataIndex"].object { metadata.merge(index) { _, new in new } }
        for var track in page.tracks {
            if let gs = genres[track.id]?.array?.compactMap(\.string) { track.genreIndexed=true;if !gs.isEmpty{track.genres = Array(gs.prefix(8))} }
            if let m = metadata[track.id]?["metadata"] {
                if let y = m["year"].number, y.isFinite, y >= 0, y < 10000 { track.year = Int(y) }
                track.explicit_lyrics = m["explicit_lyrics"].bool ?? m["explicit_content_lyrics"].bool ?? track.explicit_lyrics
                track.mergeReleaseMetadata(m)
                var meta=track.audioMetadata ?? TrackAudioMetadata();meta.merge(m,preserveRaw:true);track.audioMetadata=meta
            }
            if byID[track.id]?.quality != "128" || track.quality == "128" { byID[track.id] = track }
        }
        if let cursor = page.cursor, !seen.insert(cursor).inserted { throw NoiseError.invalidResponse }
        return page.cursor
    }
    public var tracks: [Track] { byID.values.sorted { ($0.createdAt ?? "", $0.id) > ($1.createdAt ?? "", $1.id) } }
}

public struct Playlist: Identifiable, Equatable, Sendable {
    public var raw: JSONValue
    public var id: String { raw["id"].string ?? "" }
    public var name: String { raw["name"].string ?? "Playlist" }
    public var trackIDs: [String] { raw["tracks"].array?.compactMap(\.string) ?? [] }
    public var cover:String? { raw["cover"].string.flatMap{PersonalCover.valid($0) ? $0:nil} }
    public var automaticDownload:Bool {raw["auto"].bool ?? false}
    public var isPublic: Bool { raw["isPublic"].bool ?? false }
    public var pinned: Bool { (raw["libraryOrder"]["pinAt"].number ?? 0) > 0 && (raw["libraryOrder"]["pinned"].bool ?? false) }
    public var lastPlayed: Double { raw["libraryOrder"]["playedAt"].number ?? 0 }
    public init(_ raw: JSONValue) { self.raw = raw }
}

public struct LibrarySnapshot: Codable, Equatable, Sendable {
    public var raw: JSONValue
    public init(raw: JSONValue = .object(["playlists": .array([]), "favorites": .array([])])) { self.raw = raw }
    public var favorites: [String] { raw["favorites"].array?.compactMap(\.string) ?? [] }
    public var playlists: [Playlist] { (raw["playlists"].array ?? []).map(Playlist.init).filter { !$0.id.isEmpty } }
    public var bookmarks:[MusicBookmark] {MusicBookmark.normalize(raw["bookmarks"].array ?? [])}
    /// Bookmark writes use the optional field of the existing CAS RPC. Other
    /// changes leave bookmarks and legacy statistics untouched on the server.
    public var payload: JSONValue { payload(includingBookmarks:false) }
    public func payload(includingBookmarks:Bool)->JSONValue {
        var value:[String:JSONValue]=["playlists":.array(playlists.map(\.raw)),"favorites":.array(favorites.map(JSONValue.string))]
        if includingBookmarks {value["bookmarks"] = .array(bookmarks.filter{!$0.track.hasPrefix("local-")}.map(\.raw))}
        return .object(value)
    }
    public mutating func apply(_ operation: LibraryOperation) {
        var object = raw.object ?? [:]
        switch operation.action {
        case .addBookmark,.renameBookmark,.removeBookmark:
            var rows=bookmarks
            switch operation.action {
            case .addBookmark:
                if let item=operation.bookmark,item.id==operation.target,item.valid,rows.count<5000,!rows.contains(where:{$0.id==item.id || ($0.track==item.track && abs($0.time-item.time)<0.5)}){rows.append(item)}
            case .renameBookmark:
                if let index=rows.firstIndex(where:{$0.id==operation.target}),let label=operation.text{rows[index].label=String(label.trimmingCharacters(in:.whitespacesAndNewlines).prefix(80))}
            case .removeBookmark:rows.removeAll{$0.id==operation.target}
            default:break
            }
            object["bookmarks"] = .array(rows.sorted{a,b in a.created==b.created ? a.id<b.id:a.created>b.created}.map(\.raw))
        case .favorite:
            var list = favorites
            if operation.flag == true { if !list.contains(operation.target) { list.append(operation.target) } }
            else { list.removeAll { $0 == operation.target } }
            object["favorites"] = .array(list.map(JSONValue.string))
        case .createImport, .createPlaylist, .createBlend, .createCapsule, .createSelection:
            var list = playlists.map(\.raw)
            if !playlists.contains(where: { $0.id == operation.target }), let name = operation.text {
                var fields: [String: JSONValue] = ["id": .string(operation.target), "name": .string(name), "tracks": .array([]), "isPublic": .bool(false), "created": .number(operation.created)]
                if operation.action == .createImport {
                    var seen = Set<String>()
                    fields["tracks"] = .array((operation.trackIDs ?? []).filter { seen.insert($0).inserted }.prefix(999).map(JSONValue.string))
                    fields["auto"] = .bool(false)
                }
                if operation.action == .createBlend {
                    fields["tracks"] = .array((operation.trackIDs ?? []).map(JSONValue.string))
                    fields["description"] = .string("Dos ADN, una playlist.")
                    fields["auto"] = .bool(false)
                }
                if operation.action == .createCapsule {
                    var seen=Set<String>();fields["tracks"] = .array((operation.trackIDs ?? []).filter{seen.insert($0).inserted}.prefix(50).map(JSONValue.string))
                    fields["description"] = .string("Tu música. Tu momento.")
                    fields["auto"] = .bool(false)
                }
                if operation.action == .createSelection{
                    var seen=Set<String>()
                    fields["tracks"] = .array((operation.trackIDs ?? []).filter{seen.insert($0).inserted}.prefix(50).map(JSONValue.string))
                    fields["description"] = .string(operation.description ?? "")
                    fields["auto"] = .bool(false)
                    if let cover=operation.cover,PersonalCover.valid(cover){fields["cover"] = .string(cover)}
                }
                list.append(.object(fields))
            }
            object["playlists"] = .array(list)
        case .renamePlaylist, .playlistCover, .playlistAutomatic, .addTracks, .addTrack, .removeTrack, .reorderTracks, .visibility, .pin, .played, .mixEnabled, .mixPair, .removeMixPair:
            object["playlists"] = .array(playlists.map { p in
                guard p.id == operation.target else { return p.raw }
                var fields = p.raw.object ?? [:]
                if operation.action == .renamePlaylist, let text = operation.text { fields["name"] = .string(text) }
                else if operation.action == .playlistCover {
                    if let cover=operation.text {if PersonalCover.valid(cover){fields["cover"] = .string(cover)}}else{fields.removeValue(forKey:"cover")}
                }
                else if operation.action == .playlistAutomatic {
                    fields["auto"] = .bool(operation.flag == true)
                }
                else if operation.action == .addTracks {
                    var ids=p.trackIDs
                    var seen=Set(ids)
                    for id in operation.trackIDs ?? [] where ids.count<999 && seen.insert(id).inserted {ids.append(id)}
                    fields["tracks"] = .array(ids.map(JSONValue.string))
                }
                else if operation.action == .visibility {
                    let stamp = fields["visibilityUpdatedAt"]?.number ?? 0
                    let revision = operation.created.rounded(.down)
                    if revision > stamp || (revision == stamp && operation.flag == false) {
                        fields["isPublic"] = .bool(operation.flag == true)
                        fields["visibilityUpdatedAt"] = .number(revision)
                    }
                } else if operation.action == .pin || operation.action == .played {
                    var order = fields["libraryOrder"]?.object ?? [:]
                    if operation.action == .played {
                        order["playedAt"] = .number(max(order["playedAt"]?.number ?? 0, operation.created.rounded(.down)))
                    } else {
                        let revision = operation.created.rounded(.down)
                        let stamp = order["pinAt"]?.number ?? 0
                        let capacity = playlists.filter { $0.pinned && $0.id != p.id }.count < 4
                        if (revision > stamp || (revision == stamp && operation.flag == false)) && (operation.flag != true || capacity) {
                            order["pinAt"] = .number(revision)
                            order["pinned"] = .bool(operation.flag == true)
                        }
                    }
                    fields["libraryOrder"] = .object(order)
                } else if operation.action == .mixEnabled || operation.action == .mixPair || operation.action == .removeMixPair {
                    var mix = fields["mix"]?.object ?? [:]
                    if operation.action == .mixEnabled {
                        mix["enabled"] = .bool(operation.flag == true)
                    } else if let key=operation.text,let ids=PlaylistMix.ids(key),ids.allSatisfy({p.trackIDs.contains($0)}) {
                        let canonical=PlaylistMix.key(ids[0],ids[1])
                        var pairs=mix["pairs"]?.object ?? [:]
                        if operation.action == .removeMixPair {pairs.removeValue(forKey:canonical)}
                        else if let plan=operation.mixPlan,pairs.count<1000 || pairs[canonical] != nil {pairs[canonical]=MixPlan(plan.raw).raw}
                        mix["pairs"] = .object(pairs)
                    }
                    fields["mix"] = .object(mix)
                } else if operation.action == .reorderTracks,let desired=operation.trackIDs {
                    fields["tracks"] = .array(PlaylistReorder.merge(current:p.trackIDs,desired:desired).map(JSONValue.string))
                } else if let id = operation.text {
                    var ids = p.trackIDs
                    if operation.action == .addTrack, !ids.contains(id), ids.count < 999 { ids.append(id) }
                    if operation.action == .removeTrack { ids.removeAll { $0 == id } }
                    fields["tracks"] = .array(ids.map(JSONValue.string))
                    if operation.action == .removeTrack,var mix=fields["mix"]?.object,let pairs=mix["pairs"]?.object {
                        let retained=pairs.filter{key,_ in
                            guard let refs=PlaylistMix.ids(key) else{return true}
                            return !refs.contains(id)
                        }
                        if retained.count != pairs.count {mix["pairs"] = .object(retained);fields["mix"] = .object(mix)}
                    }
                }
                return .object(fields)
            })
        case .deletePlaylist:
            object["playlists"] = .array(playlists.filter { $0.id != operation.target }.map(\.raw))
        }
        if object["playlists"]?.array == nil { object["playlists"] = .array([]) }
        if object["favorites"]?.array == nil { object["favorites"] = .array([]) }
        raw = .object(object)
    }
}
public struct LibraryOperation: Codable, Equatable, Identifiable, Sendable {
    public enum Action: String, Codable, Sendable { case favorite, addBookmark, renameBookmark, removeBookmark, createImport, createPlaylist, createBlend, createCapsule, createSelection, renamePlaylist, playlistCover, playlistAutomatic, deletePlaylist, addTrack, addTracks, removeTrack, reorderTracks, visibility, pin, played, mixEnabled, mixPair, removeMixPair }
    public var id = UUID()
    public var action: Action; public var target: String
    public var text: String?; public var flag: Bool?
    public var trackIDs: [String]?
    public var mixPlan: MixPlan?
    public var cover:String?
    public var description:String?
    public var bookmark:MusicBookmark?
    public var created: Double
    public init(_ action: Action, target: String, text: String? = nil, flag: Bool? = nil, trackIDs: [String]? = nil, mixPlan: MixPlan? = nil, cover:String?=nil,description:String?=nil,bookmark:MusicBookmark?=nil, created: Double = Date().timeIntervalSince1970 * 1000) {
        self.action = action; self.target = target; self.text = text; self.flag = flag; self.trackIDs = trackIDs; self.mixPlan = mixPlan; self.cover=cover;self.description=description;self.bookmark=bookmark; self.created = created
    }
}
public struct VersionedLibrary: Sendable {
    public var snapshot: LibrarySnapshot
    public var version: String?
    public init(snapshot: LibrarySnapshot, version: String?) { self.snapshot = snapshot; self.version = version }
}
public struct LibraryJournal: Codable, Sendable {
    public var base = LibrarySnapshot()
    public var pending: [LibraryOperation] = []
    public init() {}
    public var view: LibrarySnapshot { var value = base; for op in pending { value.apply(op) }; return value }
    public mutating func acknowledge(_ ids: Set<UUID>, remote: LibrarySnapshot) {
        base = remote; pending.removeAll { ids.contains($0.id) }
    }
}

public struct PlaybackSnapshot: Codable, Equatable, Sendable {
    public var trackIDs: [String]
    public var index: Int
    public var position: Double
    public var shuffle: Bool
    public var repeatMode: String
    public var volume: Double
    public var automaticIDs:Set<String>?
    public var autoplayAnchorID:String?
    public var flowMode:Bool?
    public var djMode:Bool?
    public var momentsMode:Bool?
    public var originPlaylist:String?
    public var originAlbum:String?
    public var queueUpdatedMS:Double?
    public init(trackIDs: [String], index: Int, position: Double, shuffle: Bool, repeatMode: String, volume: Double, originPlaylist:String?=nil,automaticIDs:Set<String>?=nil,autoplayAnchorID:String?=nil,flowMode:Bool?=nil,djMode:Bool?=nil,momentsMode:Bool?=nil,originAlbum:String?=nil,queueUpdatedMS:Double?=nil) {
        self.trackIDs = trackIDs; self.index = index; self.position = position
        self.shuffle = shuffle; self.repeatMode = repeatMode; self.volume = volume;self.originPlaylist=originPlaylist;self.automaticIDs=automaticIDs;self.autoplayAnchorID=autoplayAnchorID;self.flowMode=flowMode;self.djMode=djMode;self.momentsMode=momentsMode;self.originAlbum=originAlbum;self.queueUpdatedMS=queueUpdatedMS
    }
}
