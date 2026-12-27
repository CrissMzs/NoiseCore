import Foundation
import CryptoKit

public enum CatalogProvider: String, Codable, CaseIterable {
    case automatic = "Automático", deezer = "Deezer", spotify = "Spotify"
}

public struct SpotifyLogin: Sendable {
    public static let scheme = "com.crissmzs.noisecore"
    public static let callback = scheme + "://spotify/callback"
    public let client: String
    private let state = UUID().uuidString
    fileprivate let verifier = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of:"-",with:"")
    public init(client: String) throws {
        guard client.range(of:"^[A-Za-z0-9]{32}$",options:.regularExpression) != nil else { throw SpotifyFailure.identifier }
        self.client = client
    }
    public var url: URL {
        let digest = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
        let challenge = digest.replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        var parts = URLComponents(string:"https://accounts.spotify.com/authorize")!
        parts.queryItems = [
            .init(name:"response_type",value:"code"),.init(name:"client_id",value:client),
            .init(name:"redirect_uri",value:Self.callback),.init(name:"state",value:state),
            .init(name:"code_challenge_method",value:"S256"),.init(name:"code_challenge",value:challenge),
            .init(name:"scope",value:"user-library-read playlist-read-private playlist-read-collaborative")
        ]
        return parts.url!
    }
    public func code(from url: URL) throws -> String {
        let parts = URLComponents(url:url,resolvingAgainstBaseURL:false)
        let fields = parts?.queryItems ?? []
        guard url.absoluteString.hasPrefix(Self.callback + "?"),
              fields.filter({$0.name == "state"}).map(\.value) == [state],
              !fields.contains(where:{$0.name == "error"}),
              let code = fields.first(where:{$0.name == "code"})?.value, !code.isEmpty else { throw SpotifyFailure.login }
        return code
    }
}

public enum SpotifyFailure: LocalizedError {
    case identifier, login, unavailable, limit
    public var errorDescription: String? {
        switch self {
        case .identifier: return "Revisa el Client ID de Spotify."
        case .login: return "Vuelve a conectar Spotify desde Servicios."
        case .unavailable: return "Spotify no permite consultar esta colección con tu cuenta."
        case .limit: return "Spotify ha limitado las consultas. Intenta más tarde."
        }
    }
}

public actor SpotifyCatalog {
    private let client: String
    private let vault: AIServiceVault
    private var access = ""
    private var expiry = Date.distantPast
    private var renewal: Task<JSONValue, Error>?
    private var genreArtistCache:[String:[String]]=[:]
    private var revoked = false
    public init(scope: String, client: String) {
        self.client = client
        vault = AIServiceVault(spotifyScope: scope + "|" + client)
    }
    public func disconnect() throws {
        revoked = true
        renewal?.cancel()
        access = ""
        genreArtistCache=[:]
        try vault.remove()
    }
    private static func response(_ request: URLRequest) async throws -> JSONValue {
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, metadata) = try await session.data(for:request)
        switch (metadata as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401,400: throw SpotifyFailure.login
        case 403,404: throw SpotifyFailure.unavailable
        case 429: throw SpotifyFailure.limit
        default: throw NoiseError.invalidResponse
        }
        guard data.count <= 10_000_000 else { throw NoiseError.invalidResponse }
        return try JSONDecoder().decode(JSONValue.self,from:data)
    }
    private static func exchange(_ fields: [String:String]) async throws -> JSONValue {
        var request = URLRequest(url:URL(string:"https://accounts.spotify.com/api/token")!,timeoutInterval:15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        var parts = URLComponents()
        parts.queryItems = fields.map { URLQueryItem(name:$0.key,value:$0.value) }
        request.httpBody = Data((parts.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B").utf8)
        return try await response(request)
    }
    private func accept(_ data: JSONValue, first: Bool) throws {
        guard !revoked, let token = data["access_token"].string, !token.isEmpty else { throw SpotifyFailure.login }
        if let refresh = data["refresh_token"].string, !refresh.isEmpty { try vault.save(refresh) }
        else if first { throw SpotifyFailure.login }
        access = token
        expiry = Date().addingTimeInterval((data["expires_in"].number ?? 3600) - 60)
    }
    public func connect(_ login: SpotifyLogin, callback: URL) async throws {
        guard login.client == client else { throw SpotifyFailure.login }
        let data = try await Self.exchange(["client_id":client,"grant_type":"authorization_code",
            "code":try login.code(from:callback),"code_verifier":login.verifier,"redirect_uri":SpotifyLogin.callback])
        try Task.checkCancellation()
        try accept(data,first:true)
    }
    private func token() async throws -> String {
        guard !revoked else { throw SpotifyFailure.login }
        if expiry > Date() { return access }
        if let renewal {
            let result = try await renewal.value
            if expiry <= Date() { try accept(result,first:false) }
        } else {
            guard let refresh = try vault.read() else { throw SpotifyFailure.login }
            let fields = ["client_id":client,"grant_type":"refresh_token","refresh_token":refresh]
            let job = Task { try await Self.exchange(fields) }
            renewal = job
            defer { renewal = nil }
            try accept(try await job.value,first:false)
        }
        return access
    }
    public func page(kind: StoreKind, query: String = "", index: Int = 0, context: StoreItem? = nil, personal: Bool = false) async throws -> StorePageResult {
        var path = "search"
        if personal { path = kind == .playlist ? "me/playlists" : "me/tracks" }
        else if let item = context {
            guard item.id.hasPrefix("s") else { throw NoiseError.invalidResponse }
            switch item.kind {
            case .artist: path = "artists/" + item.remoteID + "/albums"
            case .album: path = "albums/" + item.remoteID + "/tracks"
            case .playlist: path = "playlists/" + item.remoteID + "/items"
            case .track: throw NoiseError.invalidResponse
            }
        }
        var url = URLComponents(string:"https://api.spotify.com/v1/" + path)!
        var params = [URLQueryItem(name:"limit",value:path == "search" ? "10":"50"), URLQueryItem(name:"offset",value:String(max(index,0)))]
        if context?.kind == .artist {params.append(.init(name:"include_groups",value:"album,single"))}
        if path == "search" {
            params.append(.init(name:"type",value:kind.rawValue))
            params.append(.init(name:"q",value:String(query.prefix(150))))
        }
        url.queryItems = params
        for attempt in 0...1 {
            try Task.checkCancellation()
            let credential = try await token()
            var request = URLRequest(url:url.url!,timeoutInterval:18)
            request.setValue("Bearer " + credential,forHTTPHeaderField:"Authorization")
            do {
                let data = try await Self.response(request)
                guard !revoked else { throw SpotifyFailure.login }
                return try StorePageResult(spotify:path == "search" ? data[kind.rawValue + "s"] : data,kind:kind,context:context)
            } catch SpotifyFailure.login where attempt == 0 {
                if credential == access { expiry = .distantPast }
            }
        }
        throw SpotifyFailure.login
    }
}

public enum ImportBatch {
    public static func split(_ ids: [String]) -> [[String]] {
        var seen = Set<String>()
        let distinct = ids.filter { !$0.isEmpty && seen.insert($0).inserted }
        return stride(from:0,to:distinct.count,by:999).map { Array(distinct[$0..<min($0+999,distinct.count)]) }
    }
}

public extension SpotifyCatalog{
    private func genreRequest(_ path:String,query:[URLQueryItem]=[])async throws->JSONValue{
        guard path.range(of:"^(search|albums/[A-Za-z0-9]{22}(/tracks)?|artists/[A-Za-z0-9]{22})$",options:.regularExpression) != nil,
              var url=URLComponents(string:"https://api.spotify.com/v1/"+path)else{throw NoiseError.invalidFile}
        url.queryItems=query.isEmpty ? nil:query
        for attempt in 0...1{
            let auth=try await token()
            var request=URLRequest(url:url.url!,timeoutInterval:18);request.setValue("Bearer "+auth,forHTTPHeaderField:"Authorization")
            do{return try await Self.response(request)}
            catch SpotifyFailure.login where attempt==0{if access==auth{expiry = .distantPast}}
        }
        throw SpotifyFailure.login
    }
    func verifiedGenreRows(_ group:GenreGroup)async throws->[String:JSONValue]{
        let name=group.album.replacingOccurrences(of:"\"",with:""),artist=group.artist.replacingOccurrences(of:"\"",with:"")
        let type=group.single ? "track":"album",term=(group.single ? "track:":"album:")+"\""+name+"\" artist:\""+artist+"\""
        let page=try await genreRequest("search",query:[.init(name:"type",value:type),.init(name:"q",value:String(term.prefix(250))),.init(name:"limit",value:"10")])
        var items=page[type+"s"]["items"].array ?? []
        if !group.single{
            let albums=items.filter{raw in GenreMatch.title(raw["name"].string ?? "")==GenreMatch.title(group.album) && raw["artists"].array?.contains(where:{$0["name"].string?.folded==group.artist.folded})==true}
            let count=Double(group.tracks.count)
            let chosenAlbum=albums.min{left,right in
                let lhs=abs((left["total_tracks"].number ?? 0)-count)
                let rhs=abs((right["total_tracks"].number ?? 0)-count)
                return lhs<rhs
            }
            guard let chosen=chosenAlbum,
                  let id=chosen["id"].string,GenreMatch.spotifyID(id)else{return [:]}
            let detail=try await genreRequest("albums/"+id)
            guard detail["id"].string==id else{return [:]}
            var tracks=detail["tracks"];items=tracks["items"].array ?? []
            while tracks["next"].string?.isEmpty==false && items.count<1000{
                try Task.checkCancellation()
                tracks=try await genreRequest("albums/"+id+"/tracks",query:[.init(name:"limit",value:"50"),.init(name:"offset",value:String(items.count))])
                guard let more=tracks["items"].array,!more.isEmpty else{break}
                items+=more
            }
        }
        var result:[String:JSONValue]=[:]
        for track in group.tracks{
            try Task.checkCancellation()
            let primary=(track.artists?.first ?? track.artist).folded
            let candidates=items.filter{raw in
                guard GenreMatch.title(raw["name"].string ?? "")==GenreMatch.title(track.title),
                      raw["artists"].array?.first?["name"].string?.folded==primary,
                      let id=raw["id"].string,GenreMatch.spotifyID(id),
                      let duration=raw["duration_ms"].number,duration.isFinite,track.duration>0 else{return false}
                return abs(duration/1000-track.duration)<=max(5,track.duration*0.025)
            }
            guard candidates.count==1,let match=candidates.first,let id=match["id"].string else{continue}
            var genres=GenreMatch.clean(match["genres"].array?.compactMap(\.string) ?? []),source="spotify-track"
            if genres.isEmpty,let person=match["artists"].array?.first?["id"].string,GenreMatch.spotifyID(person){
                source="spotify-artist"
                if let existing=genreArtistCache[person]{genres=existing}
                else{
                    do{let raw=try await genreRequest("artists/"+person);genres=GenreMatch.clean(raw["genres"].array?.compactMap(\.string) ?? []);if genreArtistCache.count>=512,let key=genreArtistCache.keys.first{genreArtistCache.removeValue(forKey:key)};genreArtistCache[person]=genres}
                    catch SpotifyFailure.unavailable{genreArtistCache[person]=[]}
                }
            }
            if !genres.isEmpty{result[track.id] = .object(["genres":.array(genres.map(JSONValue.string)),"source":.string(source),"spotifyId":.string(id)])}
        }
        return result
    }
}
