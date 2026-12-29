import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Member: Codable, Equatable, Sendable {
    public var id: String
    public var email: String?
}
public struct AuthSession: Codable, Sendable {
    public var access_token: String
    public var refresh_token: String
    public var expires_at: Double?
    public var expires_in: Double?
    public var user: Member
    public var expiry: Double { expires_at ?? 0 }
    public func validated(for config: Deployment) -> Bool {
        let claims = Deployment.claims(access_token)
        return !refresh_token.isEmpty && UUID(uuidString: user.id) != nil &&
            claims?["iss"].string == config.supabaseUrl + "/auth/v1" && claims?["sub"].string == user.id
    }
}
public protocol SessionVault: Sendable {
    func read() throws -> AuthSession?
    func save(_ session: AuthSession) throws
    func remove() throws
}

/// Authenticated calls never follow redirects: an unexpected server response
/// cannot forward a bearer token or project API key to another origin.
final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public actor CloudClient {
    public let config: Deployment
    private let network: URLSession
    private let vault: SessionVault
    private var session: AuthSession?
    private var generation = UUID()
    private var knownLibraryVersion:(epoch:UUID,value:String?)?
    private var importSnapshot:(epoch:UUID,uid:String,at:Date,rows:[Track])?
    private var importHealth:(epoch:UUID,at:Date)?
    private var refreshFlight: (UUID, Task<AuthSession, Error>)?
    private var signedURLs: [String: (url: URL, expiry: Double)] = [:]
    private var signing: [String: Task<URL, Error>] = [:]
    public init(config: Deployment, vault: SessionVault, network: URLSession? = nil) throws {
        self.config = try config.validated(); self.vault = vault
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 25
        settings.timeoutIntervalForResource = 90
        self.network = network ?? URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil)
    }
    public func restore() throws -> Member? {
        guard let old = try vault.read(), old.validated(for: config) else { return nil }
        session = old; return old.user
    }
    public func member() -> Member? { session?.user }
    public func signIn(email: String, password: String) async throws -> Member {
        let epoch = UUID(); generation = epoch
        refreshFlight?.1.cancel(); refreshFlight = nil
        signing.values.forEach { $0.cancel() }; signing = [:]; signedURLs = [:]
        let next = try await auth(grant: "password", body: .object(["email": .string(email), "password": .string(password)]))
        guard generation == epoch, next.validated(for: config) else { throw NoiseError.changedAccount }
        let answer = try await direct(path: "/me", worker: true, credential: next.access_token)
        guard answer["id"].string == next.user.id else { throw NoiseError.unauthorized }
        guard generation == epoch else { throw NoiseError.changedAccount }
        try vault.save(next); session = next; return next.user
    }
    public func signOut() throws {
        let original = session
        generation = UUID(); refreshFlight?.1.cancel(); refreshFlight = nil
        signing.values.forEach { $0.cancel() }; signing = [:]; signedURLs = [:]
        try vault.remove(); session = nil
        // Local sign-out never waits on a slow or disconnected network.
        if let original {
            Task { _ = try? await self.direct(path: "/auth/v1/logout", worker: false,
                query: [URLQueryItem(name: "scope", value: "local")], method: "POST", credential: original.access_token) }
        }
    }
    private func auth(grant: String, body: JSONValue) async throws -> AuthSession {
        let result = try await direct(path: "/auth/v1/token", worker: false, query: [URLQueryItem(name: "grant_type", value: grant)], method: "POST", body: body)
        var value = try JSONDecoder().decode(AuthSession.self, from: JSONEncoder().encode(result))
        if value.expires_at == nil { value.expires_at = Date().timeIntervalSince1970 + (value.expires_in ?? 0) }
        return value
    }
    private func token(rejected: String? = nil) async throws -> String {
        guard let old = session else { throw NoiseError.noSession }
        if old.expiry > Date().timeIntervalSince1970 + 60, rejected != old.access_token { return old.access_token }
        let epoch = generation
        if let current = refreshFlight {
            let value = try await current.1.value
            guard generation == epoch else { throw NoiseError.changedAccount }
            return value.access_token
        }
        let id = UUID()
        // The task owns persistence; every waiter receives the same committed refresh.
        let task = Task<AuthSession, Error> {
            let next = try await self.auth(grant: "refresh_token", body: .object(["refresh_token": .string(old.refresh_token)]))
            guard self.generation == epoch, next.user.id == old.user.id, next.validated(for: self.config) else { throw NoiseError.changedAccount }
            try self.vault.save(next)
            self.session = next
            return next
        }
        refreshFlight = (id, task)
        defer { if refreshFlight?.0 == id { refreshFlight = nil } }
        return try await task.value.access_token
    }
    private func direct(path: String, worker: Bool, query: [URLQueryItem] = [], method: String = "GET", body: JSONValue? = nil, credential: String? = nil) async throws -> JSONValue {
        let url = try config.url(path, worker: worker, query: query)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !worker { request.setValue(config.supabaseKey, forHTTPHeaderField: "apikey") }
        if let credential { request.setValue("Bearer " + credential, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (bytes, response) = try await network.data(for: request)
        try Task.checkCancellation()
        guard let h = response as? HTTPURLResponse else { throw NoiseError.invalidResponse }
        guard (200..<300).contains(h.statusCode) else { throw NoiseError.remote(h.statusCode) }
        if bytes.isEmpty { return .null }
        return try JSONDecoder().decode(JSONValue.self, from: bytes)
    }
    private func authorized(path: String, worker: Bool, query: [URLQueryItem] = [], method: String = "GET", body: JSONValue? = nil) async throws -> JSONValue {
        let epoch = generation
        let credential = try await token()
        guard generation == epoch else { throw NoiseError.changedAccount }
        let result: JSONValue
        do { result = try await direct(path: path, worker: worker, query: query, method: method, body: body, credential: credential) }
        catch NoiseError.remote(401) {
            let renewed = try await token(rejected: credential)
            guard generation == epoch else { throw NoiseError.changedAccount }
            result = try await direct(path: path, worker: worker, query: query, method: method, body: body, credential: renewed)
        }
        guard generation == epoch else { throw NoiseError.changedAccount }
        return result
    }
    public func sealAI(provider:DJProvider,key:String)async throws->String{
        guard !key.isEmpty,key.count<=8192 else{throw NoiseError.invalidConfiguration("Clave de IA inválida.")}
        let value=try await authorized(path:"/functions/v1/noise-ai",worker:false,method:"POST",body:.object(["action":.string("seal"),"provider":.string(provider.rawValue),"key":.string(key)]))
        guard let credential=value["credential"].string,!credential.isEmpty,credential.count<=32000 else{throw NoiseError.invalidResponse}
        return credential
    }
    public func generateNoiseData(provider:DJProvider,credential:String,kind:String,context:String,onText:@Sendable(String)async->Void)async throws->String{
        guard ["song_v2","artist","album","song_followup"].contains(kind),context.utf8.count<=16384,!credential.isEmpty else{throw NoiseError.invalidResponse}
        let epoch=generation
        let body:JSONValue = .object(["action":.string("generate"),"kind":.string(kind),"context":.string(context),"provider":.string(provider.rawValue),"credential":.string(credential)])
        func request(_ jwt:String)throws->URLRequest{
            var r=URLRequest(url:try config.url("/functions/v1/noise-ai",worker:false));r.httpMethod="POST";r.timeoutInterval=65
            r.setValue("application/json",forHTTPHeaderField:"Content-Type");r.setValue("text/event-stream",forHTTPHeaderField:"Accept")
            r.setValue(config.supabaseKey,forHTTPHeaderField:"apikey");r.setValue("Bearer "+jwt,forHTTPHeaderField:"Authorization")
            r.httpBody=try JSONEncoder().encode(body);return r
        }
        let jwt=try await token()
        var (bytes,response)=try await network.bytes(for:request(jwt))
        if (response as? HTTPURLResponse)?.statusCode==401{
            let renewed=try await token(rejected:jwt)
            guard generation==epoch else{throw NoiseError.changedAccount}
            (bytes,response)=try await network.bytes(for:request(renewed))
        }
        guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
        guard (200..<300).contains(http.statusCode)else{throw NoiseError.remote(http.statusCode)}
        var stream=NoiseDataStream(),last=Date.distantPast
        for try await line in bytes.lines{
            try Task.checkCancellation()
            guard generation==epoch else{throw NoiseError.changedAccount}
            try stream.ingest(line)
            if Date().timeIntervalSince(last)>0.06{
                last=Date();await onText(stream.text)
            }
        }
        let text=try stream.result();await onText(text);return text
    }
    public func djIntent(provider:DJProvider,credential:String,prompt:String,previous:DJIntent?,previousPrompt:String)async throws->DJIntent{
        let latest=String(prompt.prefix(1000))
        var context=latest
        if let previous,!previousPrompt.isEmpty{
            let data:JSONValue = .object(["previous":.object(["prompt":.string(String(previousPrompt.prefix(220))),"Artist":.array(previous.Artist.prefix(3).map{.string(String($0.prefix(60)))}),"Album":.array(previous.Album.prefix(3).map{.string(String($0.prefix(60)))}),"Genre":.array(previous.Genre.prefix(3).map{.string(String($0.prefix(60)))}),"comand":.string(previous.comand),"year":.string(previous.year)]),"latest":.string(latest)])
            if let bytes=try? JSONEncoder().encode(data),let text=String(data:bytes,encoding:.utf8),text.count<=1000{context=text}
        }
        let packet=try await authorized(path:"/functions/v1/noise-ai",worker:false,method:"POST",body:.object(["action":.string("generate"),"kind":.string("dj_intent_v6"),"provider":.string(provider.rawValue),"credential":.string(credential),"context":.string(context)]))
        return try DJIntent(strict:packet)
    }
    public func noiseShare(_ request:ShareRequest,previous:ShareSnapshot?,expectedUID:String)async throws->ShareSnapshot{
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let epoch=generation
        let data=try await authorized(path:"/rest/v1/rpc/noise_share_v3",worker:false,method:"POST",body:request.body(roster:previous?.roster ?? ""))
        try Task.checkCancellation()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return try ShareSnapshot(data,previous:previous)
    }
    public func deviceControl(action:String,device:String,args:[String:JSONValue]=[:],expectedUID:String)async throws->DeviceSnapshot{
        guard session?.user.id==expectedUID,UUID(uuidString:device) != nil,["snapshot","claim","publish","heartbeat","takeover","command","ack","release","transfer","complete_transfer"].contains(action),args.keys.allSatisfy({["p_label","p_state","p_command","p_ack"].contains($0)})else{throw NoiseError.invalidResponse}
        var body=args;body["p_action"] = .string(action);body["p_device"] = .string(device)
        var command=body["p_command"]?.object ?? [:];command["connect_v"] = .number(1);body["p_command"] = .object(command)
        let value=try await authorized(path:"/rest/v1/rpc/noise_device_control",worker:false,method:"POST",body:.object(body))
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return try DeviceSnapshot(value)
    }
    public func queueSync(device:String,room:String?,state:QueueState?=nil,revision:Int?=nil,expectedUID:String)async throws->QueueSyncResponse{
        guard session?.user.id==expectedUID,UUID(uuidString:device) != nil,room.map({UUID(uuidString:$0) != nil}) != false else{throw NoiseError.changedAccount}
        let epoch=generation
        var body:[String:JSONValue]=["p_device":.string(device)]
        if let room{body["p_room"] = .string(room)}
        if let state{body["p_state"]=state.raw;body["p_revision"] = .number(Double(revision ?? 0))}
        let raw=try await authorized(path:"/rest/v1/rpc/noise_queue_sync",worker:false,method:"POST",body:.object(body))
        guard epoch==generation,session?.user.id==expectedUID,!Task.isCancelled else{throw NoiseError.changedAccount}
        return try QueueSyncResponse(raw)
    }
    public func deezerCatalog(path:String,query:String="",index:Int=0)async throws->JSONValue{
        guard path.range(of:"^(track/[0-9]{1,20}|search(/(track|album|artist|playlist))?|(album|artist|playlist)/[0-9]{1,20}(/(tracks|albums))?)$",options:.regularExpression) != nil,(0...5000).contains(index),query.count<=250 else{throw NoiseError.invalidConfiguration("Consulta de catálogo inválida.")}
        var params=[URLQueryItem(name:"path",value:path),URLQueryItem(name:"index",value:String(index))]
        if !query.isEmpty{params.append(URLQueryItem(name:"q",value:query))}
        return try await authorized(path:"/deezer-catalog",worker:true,query:params)
    }
    public func verifyMembership() async throws -> JSONValue {
        let result = try await authorized(path: "/me", worker: true)
        guard result["id"].string == session?.user.id else { throw NoiseError.unauthorized }
        return result
    }
    public func catalog(ids:[String]?=nil, progress: (@Sendable (Int) async -> Void)? = nil) async throws -> [Track] {
        let epoch = generation
        if let ids {
            guard (1...20).contains(ids.count),ids.allSatisfy({ UUID(uuidString:$0) != nil }) else { throw NoiseError.invalidFile }
        }
        var accumulator = CatalogAccumulator()
        var cursor: String?
        var pages = 0
        repeat {
            try Task.checkCancellation()
            guard generation == epoch else { throw NoiseError.changedAccount }
            var query = cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
            if let ids { query.append(.init(name:"ids",value:ids.joined(separator:","))) }
            let response = try await authorized(path: "/catalog", worker: true, query: query)
            cursor = try accumulator.append(response)
            pages += 1
            if let progress { await progress(accumulator.tracks.count) }
            guard pages < 10000 else { throw NoiseError.invalidResponse }
        } while cursor != nil
        guard generation == epoch else { throw NoiseError.changedAccount }
        if let ids { let requested=Set(ids);return accumulator.tracks.filter { requested.contains($0.id) } }
        return accumulator.tracks
    }
    public func sign(_ source: String,forceRefresh:Bool=false) async throws -> URL {
        guard source.hasPrefix("r2:"), source.count > 3 else { throw NoiseError.missingAudio }
        let epoch = generation
        if forceRefresh{signedURLs[source]=nil}
        if let cached = signedURLs[source], cached.expiry > Date().timeIntervalSince1970 + 30 { return cached.url }
        if let job = signing[source] {
            let result = try await job.value
            guard generation == epoch else { throw NoiseError.changedAccount }
            return result
        }
        let task = Task<URL, Error> {
            let response = try await self.authorized(path: "/sign", worker: true,
                query: [URLQueryItem(name: "key", value: String(source.dropFirst(3)))])
            guard self.generation == epoch, let value = response["url"].string, let url = URL(string: value),
                  self.config.validatesSignedURL(url) else { throw NoiseError.invalidResponse }
            if let expires = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "expires" })?.value,
               let expiry = Double(expires) {
                self.signedURLs[source] = (url, expiry)
                if self.signedURLs.count > 128, let first = self.signedURLs.keys.first { self.signedURLs.removeValue(forKey: first) }
            }
            return url
        }
        signing[source] = task
        defer { if generation == epoch { signing[source] = nil } }
        let result = try await task.value
        try Task.checkCancellation()
        guard generation == epoch else { throw NoiseError.changedAccount }
        return result
    }
    public func publicProfile(owner:String,playlist:String?=nil,offset:Int=0)async throws->PublicProfile{
        guard UUID(uuidString:owner) != nil,(0...10000).contains(offset),
              playlist.map({!$0.isEmpty && $0.count<=128}) != false else{throw NoiseError.invalidResponse}
        let raw=try await authorized(path:"/rest/v1/rpc/noise_profile_view",worker:false,method:"POST",body:.object(["p_user":.string(owner),"p_playlist":playlist.map(JSONValue.string) ?? .null,"p_offset":.number(Double(offset))]))
        return try PublicProfile(raw:raw,owner:owner,playlist:playlist)
    }
    public func linkedPlaylists(action:String="list",owner:String?=nil,playlist:String?=nil)async throws->[PublicPlaylistSummary]{
        guard ["list","add","remove"].contains(action)else{throw NoiseError.invalidResponse}
        if action != "list"{guard let owner,UUID(uuidString:owner) != nil,let playlist,!playlist.isEmpty,playlist.count<=128 else{throw NoiseError.invalidResponse}}
        let raw=try await authorized(path:"/rest/v1/rpc/noise_follow_list",worker:false,method:"POST",body:.object(["p_action":.string(action),"p_owner":owner.map(JSONValue.string) ?? .null,"p_playlist":playlist.map(JSONValue.string) ?? .null]))
        guard let rows=raw.array else{throw NoiseError.invalidResponse}
        var seen=Set<String>()
        return rows.compactMap{PublicPlaylistSummary(raw:$0)}.filter{seen.insert($0.id).inserted}
    }
    public func createGuestSongLink(_ id:String)async throws->GuestSongLink{
        guard UUID(uuidString:id) != nil else{throw NoiseError.invalidResponse}
        let answer=try await authorized(path:"/guest-song-link",worker:true,method:"POST",body:.object(["id":.string(id)]))
        return try GuestSongLink(raw:answer,worker:config.url("/guest-song-link",worker:true),trackID:id)
    }
    public func publishPlaylist(_ id:String)async throws->String{
        guard UUID(uuidString:id) != nil else{throw NoiseError.invalidResponse}
        let value=try await authorized(path:"/rest/v1/rpc/noise_live_playlist",worker:false,method:"POST",body:.object(["p_action":.string("publish"),"p_value":.string(id)]))
        guard let code=value["code"].string.flatMap(PlaylistShareCode.normalize)else{throw NoiseError.invalidResponse}
        return code
    }
    public func resolvePlaylist(_ input:String)async throws->SharedPlaylist{
        guard let code=PlaylistShareCode.normalize(input) else{throw NoiseError.invalidResponse}
        let live=try await authorized(path:"/rest/v1/rpc/noise_live_playlist",worker:false,method:"POST",body:.object(["p_action":.string("resolve"),"p_value":.string(code)]))
        if live["unavailable"].bool==true{throw NoiseError.unauthorized}
        if live["playlist"].object != nil{return try SharedPlaylist(raw:live)}
        let old=try await authorized(path:"/playlist-share",worker:true,query:[.init(name:"code",value:code)])
        return try SharedPlaylist(raw:old)
    }
    public func managedUsers(page:Int=1)async throws->ManagedUsersPage{
        guard (1...10000).contains(page)else{throw NoiseError.invalidResponse}
        let raw=try await authorized(path:"/users",worker:true,query:[.init(name:"page",value:String(page))])
        return try ManagedUsersPage(raw:raw,current:page)
    }
    public func changeManagedUser(_ action:ManagedUserAction)async throws{
        let request=try action.request()
        let result=try await authorized(path:"/users",worker:true,method:request.method,body:request.body)
        guard let id=result["id"].string,UUID(uuidString:id) != nil else{throw NoiseError.invalidResponse}
        if case .delete(let row)=action{guard result["deleted"].bool==true,id==row.id else{throw NoiseError.invalidResponse}}
    }
    public func approvalDirectory()async throws->ApprovalDirectory{
        let epoch=generation
        var items:[ApprovalItem]=[],seen=Set<String>(),cursor:String?,admin:Bool?,role:String?,permissions=Set<ModerationPermission>()
        repeat{
            var q:[URLQueryItem]=[]
            if let cursor{q.append(.init(name:"cursor",value:cursor))}
            let page=try await authorized(path:"/approvals",worker:true,query:q)
            guard generation==epoch,let rows=page["tracks"].array,let owner=page["admin"].bool else{throw NoiseError.invalidResponse}
            let currentRole=page["role"].string ?? "collaborator"
            let currentPermissions=Set((page["permissions"].array ?? []).compactMap{$0.string.flatMap(ModerationPermission.init(rawValue:))})
            if let admin{guard admin==owner,role==currentRole,permissions==currentPermissions else{throw NoiseError.changedAccount}}
            admin=owner;role=currentRole;permissions=currentPermissions
            items.append(contentsOf:rows.compactMap{ApprovalItem(raw:$0)})
            cursor=page["cursor"].string
            if let cursor,!seen.insert(cursor).inserted{throw NoiseError.invalidResponse}
            guard seen.count<500 else{throw NoiseError.invalidResponse}
        }while cursor != nil
        return ApprovalDirectory(admin:admin ?? false,role:role ?? "collaborator",permissions:permissions,items:items)
    }
    public func reviewSubmission(_ item:ApprovalItem,decision:ReviewDecision)async throws{
        guard item.allows(decision)else{throw NoiseError.invalidResponse}
        _=try await authorized(path:"/approvals",worker:true,query:[.init(name:"uid",value:item.uploader),.init(name:"id",value:item.trackID),.init(name:"decision",value:decision.rawValue)],method:"PUT")
    }
    public func artistPhoto(name:String,automatic:Bool,version:String?)async throws->ArtistPhotoResponse{
        guard ArtistPhotoService.eligible(name)else{throw NoiseError.invalidResponse}
        let epoch=generation
        var query=[URLQueryItem(name:"name",value:name)]
        if !automatic{query.append(.init(name:"cachedOnly",value:"1"))}
        if automatic,let version,!version.isEmpty{query.append(.init(name:"version",value:version))}
        let url=try config.url("/artist-photo",worker:true,query:query)
        var request=URLRequest(url:url);request.httpMethod=automatic ? "POST":"GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData;request.timeoutInterval=65
        request.setValue("image/*",forHTTPHeaderField:"Accept")
        let credential=try await token()
        guard generation==epoch else{throw NoiseError.changedAccount}
        request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
        var (data,response)=try await network.data(for:request)
        if (response as? HTTPURLResponse)?.statusCode==401{
            let renewed=try await token(rejected:credential)
            guard generation==epoch else{throw NoiseError.changedAccount}
            request.setValue("Bearer "+renewed,forHTTPHeaderField:"Authorization")
            (data,response)=try await network.data(for:request)
        }
        try Task.checkCancellation()
        guard generation==epoch,let h=response as? HTTPURLResponse else{throw NoiseError.changedAccount}
        return try ArtistPhotoResponse.decode(status:h.statusCode,mime:h.mimeType,cached:h.value(forHTTPHeaderField:"X-Sonora-Photo-Cached")=="1",etag:h.value(forHTTPHeaderField:"ETag"),data:data,previousVersion:automatic ? version:nil)
    }
    public func artwork(_ key: String) async throws -> Data {
        let epoch=generation
        let source="r2:"+key
        for attempt in 0..<2{
            try Task.checkCancellation()
            let url=try await sign(source,forceRefresh:attempt>0)
            guard epoch==generation else{throw NoiseError.changedAccount}
            var request=URLRequest(url:url)
            // A signed cover URL may have expired while the application slept.
            // Avoid caching a stale HTTP response, and renew it once on denial.
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval=15
            let (data,response)=try await network.data(for:request)
            try Task.checkCancellation()
            guard epoch==generation else{throw NoiseError.changedAccount}
            guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
            if attempt==0 && (http.statusCode==401 || http.statusCode==403){continue}
            guard http.statusCode==200,http.mimeType?.hasPrefix("image/")==true,
                  !data.isEmpty,data.count<=8*1024*1024 else{throw NoiseError.invalidFile}
            return data
        }
        throw NoiseError.invalidFile
    }
    private func personalCoverRequest(ref:String?,payload:Data?,expectedUID:String)async throws->(Data,HTTPURLResponse){
        let epoch=generation
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        if let ref{guard PersonalCover.validReference(ref)else{throw NoiseError.invalidFile}}
        if let payload{guard PersonalCover.validJPEG(payload)else{throw NoiseError.invalidFile}}
        func request(_ jwt:String)throws->URLRequest{
            let query=ref.map{[URLQueryItem(name:"hash",value:String($0.dropFirst(4)))]} ?? []
            var request=URLRequest(url:try config.url("/personal-cover",worker:true,query:query))
            request.httpMethod=payload == nil ? "GET":"PUT";request.timeoutInterval=20
            request.setValue("Bearer "+jwt,forHTTPHeaderField:"Authorization")
            if let payload{request.setValue("image/jpeg",forHTTPHeaderField:"Content-Type");request.httpBody=payload}
            return request
        }
        let jwt=try await token()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        var (data,response)=try await network.data(for:request(jwt))
        if (response as? HTTPURLResponse)?.statusCode==401{
            let renewed=try await token(rejected:jwt)
            guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            (data,response)=try await network.data(for:request(renewed))
        }
        try Task.checkCancellation()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
        guard (200..<300).contains(http.statusCode)else{throw NoiseError.remote(http.statusCode)}
        return (data,http)
    }
    public func personalCover(_ ref:String,expectedUID:String)async throws->Data{
        let (data,http)=try await personalCoverRequest(ref:ref,payload:nil,expectedUID:expectedUID)
        guard http.mimeType=="image/jpeg",PersonalCover.validJPEG(data),PersonalCover.reference(data)==ref else{throw NoiseError.invalidFile}
        return data
    }
    public func uploadPersonalCover(_ data:Data,expectedUID:String)async throws->String{
        let (bytes,_)=try await personalCoverRequest(ref:nil,payload:data,expectedUID:expectedUID)
        let ref=PersonalCover.reference(data)
        guard (try JSONDecoder().decode(JSONValue.self,from:bytes))["ref"].string==ref else{throw NoiseError.invalidResponse}
        return ref
    }
    /// Cheap revision check: never download the full library when unchanged.
    public func libraryHasChanges() async throws -> Bool {
        guard let uid=session?.user.id else{throw NoiseError.noSession}
        let epoch=generation
        let result=try await authorized(path:"/rest/v1/sonora_library",worker:false,
            query:[URLQueryItem(name:"select",value:"updated_at"),URLQueryItem(name:"user_id",value:"eq."+uid)])
        guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
        guard let rows=result.array,rows.count<=1,rows.isEmpty || rows[0]["updated_at"].string != nil else{throw NoiseError.invalidResponse}
        let version=rows.first?["updated_at"].string
        guard let known=knownLibraryVersion,known.epoch==epoch else{return true}
        return known.value != version
    }
    public func readLibrary() async throws -> VersionedLibrary {
        guard let uid = session?.user.id else { throw NoiseError.noSession }
        let result = try await authorized(path: "/rest/v1/sonora_library", worker: false,
            query: [URLQueryItem(name: "select", value: "data,updated_at"), URLQueryItem(name: "user_id", value: "eq." + uid)])
        guard let rows = result.array else { throw NoiseError.invalidResponse }
        if rows.isEmpty { return VersionedLibrary(snapshot: LibrarySnapshot(), version: nil) }
        guard rows.count == 1, let row = rows.first, row["data"].object != nil, let version = row["updated_at"].string else { throw NoiseError.invalidResponse }
        return VersionedLibrary(snapshot: LibrarySnapshot(raw: row["data"]), version: version)
    }
    /// CAS against the existing PWA RPC. Never overwrite unmerged remote
    /// changes and never send listening counters to the legacy DB.
    public func flush(_ operations: [LibraryOperation]) async throws -> LibrarySnapshot {
        let epoch = generation
        guard let uid=session?.user.id else{throw NoiseError.noSession}
        var remote = try await readLibrary()
        var uploaded:[String:String]=[:]
        if operations.isEmpty { guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount};knownLibraryVersion=(epoch,remote.version);return remote.snapshot }
        for _ in 0..<8 {
            try Task.checkCancellation()
            guard generation == epoch else { throw NoiseError.changedAccount }
            var merged = remote.snapshot
            operations.forEach { merged.apply($0) }
            // Convert legacy inline covers only at synchronization, preserving
            // the offline journal and every unrelated playlist field.
            for playlist in merged.playlists{
                guard let cover=playlist.cover,let data=PersonalCover.bytes(cover)else{continue}
                let hash=PersonalCover.reference(data)
                let ref:String
                if let cached=uploaded[hash]{ref=cached}else{ref=try await uploadPersonalCover(data,expectedUID:uid);uploaded[hash]=ref}
                merged.apply(LibraryOperation(.playlistCover,target:playlist.id,text:ref))
            }
            guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
            let result = try await authorized(path: "/rest/v1/rpc/noise_library_sync", worker: false, method: "POST",
                body: .object(["p_version": remote.version.map(JSONValue.string) ?? .null,
                               "p_stats": .array([]), "p_library": merged.payload(includingBookmarks:operations.contains{[.addBookmark,.renameBookmark,.removeBookmark].contains($0.action)})]))
            guard let object = result.object, object.keys.contains("version") else { throw NoiseError.invalidResponse }
            if let snapshot = object["snapshot"] {
                guard snapshot.object != nil else { throw NoiseError.invalidResponse }
                remote = VersionedLibrary(snapshot: LibrarySnapshot(raw: snapshot), version: result["version"].string)
                continue
            }
            if operations.contains(where:{[.addBookmark,.renameBookmark,.removeBookmark].contains($0.action)}) {
                // A deployment without the PWA bookmark migration can accept
                // the old CAS shape while ignoring the optional bookmark field.
                // Do not acknowledge the durable journal in that situation.
                let verified=try await readLibrary()
                guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
                guard verified.snapshot.raw["bookmarks"].array != nil else{throw NoiseError.invalidConfiguration("El servidor no confirmó los marcadores. Se conservan sin sincronizar.")}
                if verified.version==result["version"].string,verified.snapshot.bookmarks != merged.bookmarks.filter({!$0.track.hasPrefix("local-")}) {throw NoiseError.conflict}
                knownLibraryVersion=(epoch,verified.version);return verified.snapshot
            }
            knownLibraryVersion=(epoch,result["version"].string);return merged
        }
        throw NoiseError.conflict
    }
    public func lyrics(_ track:Track,preferences:LyricPreferences=LyricPreferences())async throws->LyricsDocument?{
        var best:LyricsDocument?,seen=Set<String>()
        let names=([track.artist]+(track.artists ?? [])).filter{!$0.isEmpty && seen.insert($0.folded).inserted}
        for search in [false,true]{
            for name in names.prefix(search ? 2:3){
                try Task.checkCancellation()
                var args=[URLQueryItem(name:"title",value:track.title),.init(name:"artist",value:name),.init(name:"album",value:track.album ?? ""),.init(name:"duration",value:String(max(1,min(7200,track.duration))))]
                if search{args.append(.init(name:"search",value:"1"))}
                let result:JSONValue
                do{result=try await authorized(path:"/lyrics",worker:true,query:args)}
                catch{if let best{return best};throw error}
                if let doc=LyricsDocument.bestMatch(result.array ?? [result],track:track,preferences:preferences){
                    if doc.rank(preferences:preferences)>(best?.rank(preferences:preferences) ?? 0){best=doc}
                    if doc.instrumental || (!doc.lines.isEmpty && (!preferences.preferKanji || doc.japaneseScore==2)){return best}
                    if !doc.lines.isEmpty{break}
                }
            }
        }
        return best
    }
}

public extension CloudClient {
    func socialDirectory() async throws -> SocialDirectory {
        guard let uid = session?.user.id else { throw NoiseError.noSession }
        let epoch=generation
        let data = try await authorized(path: "/rest/v1/rpc/noise_social_directory", worker: false, method: "POST", body: .object([:]))
        guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
        return try SocialDirectory(data, uid: uid)
    }
    func addFriend(code: String) async throws -> SocialDirectory {
        guard let uid = session?.user.id else { throw NoiseError.noSession }
        guard let clean=FriendCode.normalize(code)else{throw NoiseError.invalidFile}
        let epoch=generation
        let value = try await authorized(path: "/rest/v1/rpc/noise_social_add_friend", worker: false, method: "POST", body: .object(["p_code":.string(clean)]))
        guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
        return try SocialDirectory(value, uid: uid)
    }
    func removeFriend(peer: String) async throws -> SocialDirectory {
        guard let uid = session?.user.id else { throw NoiseError.noSession }
        guard UUID(uuidString: peer) != nil, peer != uid else { throw NoiseError.invalidFile }
        let epoch=generation
        let value = try await authorized(path: "/rest/v1/rpc/noise_social_remove_friend", worker: false, method: "POST", body: .object(["p_user":.string(peer)]))
        guard generation==epoch,session?.user.id==uid else{throw NoiseError.changedAccount}
        return try SocialDirectory(value, uid: uid)
    }
    func editSocialProfile(_ edit:FriendProfileEdit,expectedUID:String)async throws->SocialDirectory{
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let epoch=generation
        let reference:String?
        if let value=edit.avatar,let bytes=PersonalCover.bytes(value){reference=try await uploadPersonalCover(bytes,expectedUID:expectedUID)}
        else{reference=edit.avatar}
        try Task.checkCancellation()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let result=try await authorized(path:"/rest/v1/rpc/noise_social_edit_profile",worker:false,method:"POST",body:edit.body(reference:reference))
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return try SocialDirectory(result,uid:expectedUID)
    }
    func rotateFriendCode(expectedUID:String)async throws->String{
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let epoch=generation
        let result=try await authorized(path:"/rest/v1/rpc/noise_social_my_code",worker:false,method:"POST",body:.object(["p_rotate":.bool(true)]))
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        guard let code=result.string,let valid=FriendCode.normalize(code)else{throw NoiseError.invalidResponse}
        return valid
    }
    private func activityRPC(_ name:String,body:JSONValue,expectedUID:String)async throws->JSONValue{
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let epoch=generation
        let value=try await authorized(path:"/rest/v1/rpc/noise_social_"+name,worker:false,method:"POST",body:body)
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return value
    }
    func friendActivity(expectedUID:String)async throws->FriendActivitySnapshot{
        let value=try await activityRPC("snapshot",body:.object([:]),expectedUID:expectedUID)
        return try FriendActivitySnapshot(value,uid:expectedUID)
    }
    func friendRecentTracks(friends:Set<String>,expectedUID:String)async throws->[String:[String]]{
        let value=try await activityRPC("top_snapshot",body:.object([:]),expectedUID:expectedUID)
        return try FriendRecentTracks.decode(value,friends:friends)
    }
    func publishFriendActivity(_ value:FriendPublication,expectedUID:String)async throws{
        guard value.valid else{throw NoiseError.invalidFile}
        _=try await activityRPC("publish",body:value.body,expectedUID:expectedUID)
    }
    func likeFriendActivity(_ activity:FriendActivity,expectedUID:String)async throws{
        guard activity.id != expectedUID,activity.active()else{throw NoiseError.invalidFile}
        _=try await activityRPC("like",body:.object(["p_recipient":.string(activity.id),"p_listen":.string(activity.listenID)]),expectedUID:expectedUID)
    }
    func readFriendNotices(_ ids:[String],expectedUID:String)async throws{
        let clean=Array(Set(ids)).sorted()
        guard !clean.isEmpty,clean.count<=100,clean.allSatisfy({UUID(uuidString:$0) != nil})else{throw NoiseError.invalidFile}
        _=try await activityRPC("read",body:.object(["p_ids":.array(clean.map(JSONValue.string))]),expectedUID:expectedUID)
    }
    func chat(peer: String, cursor: String? = nil, expectedUID: String) async throws -> ChatPage {
        guard let uid = session?.user.id, uid==expectedUID else { throw NoiseError.changedAccount }
        guard UUID(uuidString: peer) != nil, peer != uid else { throw NoiseError.invalidFile }
        var query = [URLQueryItem(name:"peer",value:peer)]
        if let cursor { query.append(URLQueryItem(name:"cursor",value:cursor)) }
        let data = try await authorized(path:"/noise-chat",worker:true,query:query)
        return try ChatPage(data,uid:uid,peer:peer)
    }
    func sendChat(peer: String, pending: PendingChat, expectedUID: String) async throws -> ChatMessage {
        guard let uid = session?.user.id, uid==expectedUID else { throw NoiseError.changedAccount }
        guard UUID(uuidString: peer) != nil, peer != uid, pending.canRetry() else { throw NoiseError.invalidFile }
        let data = try await authorized(path:"/noise-chat",worker:true,query:[URLQueryItem(name:"peer",value:peer)],method:"POST",body:pending.body)
        guard let message = ChatMessage(json:data["message"],uid:uid,peer:peer), message.from == uid, message.id == pending.id else { throw NoiseError.invalidResponse }
        return message
    }
}

public extension CloudClient {
    /// Private per-user Realtime inbox already used by the web client. The
    /// caller owns retry/backoff and can cancel immediately on navigation.
    func listenInbox(_ receive:@escaping @Sendable(InboxEvent) async -> Void) async throws {
        try await listenSocialChannel(share:false,receive)
    }
    func listenShareSignals(_ receive:@escaping @Sendable(InboxEvent) async -> Void) async throws{
        try await listenSocialChannel(share:true,receive)
    }
    private func listenSocialChannel(share:Bool,_ receive:@escaping @Sendable(InboxEvent)async->Void)async throws{
        guard let uid=session?.user.id else{throw NoiseError.noSession}
        let epoch=generation
        let access=try await token()
        guard epoch==generation else{throw NoiseError.changedAccount}
        let topic=share ? "realtime:noise-social-v1":"realtime:noise-k-v1:"+uid
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource=3600
        let connection=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        let socket=connection.webSocketTask(with:try PhoenixInbox.url(config:self.config))
        socket.maximumMessageSize=128*1024
        let watch=InboxWatch()
        socket.resume()
        defer { socket.cancel(with:.goingAway,reason:nil);connection.invalidateAndCancel() }
        try await withTaskCancellationHandler {
            try await socket.send(.string(PhoenixInbox.join(topic:topic,token:access,changes:share ? PhoenixInbox.shareChanges(uid:uid)+PhoenixInbox.profileChanges+PhoenixInbox.activityChanges(uid:uid):[])))
            try await withThrowingTaskGroup(of:Void.self) { group in
                group.addTask {
                    while !Task.isCancelled {
                        let raw=try await socket.receive()
                        let value=try PhoenixInbox.parse(raw)
                        let valid=await self.inboxCurrent(epoch:epoch)
                        guard valid else{throw NoiseError.changedAccount}
                        let t=value["topic"].string,event=value["event"].string,ref=value["ref"].string
                        if t=="phoenix",event=="phx_reply" { await watch.acknowledge(ref);continue }
                        guard t==topic else{continue}
                        if event=="phx_reply",ref=="1" {
                            guard value["payload"]["status"].string=="ok" else{throw NoiseError.unauthorized}
                            await watch.setJoined();await receive(.connected)
                        } else if event=="phx_error" || event=="phx_close" {
                            throw NoiseError.unauthorized
                        } else if event=="postgres_changes",share,await watch.joined{
                            if let table=PhoenixInbox.shareSignal(value,uid:uid){await receive(.signal(table,.null))}
                            else if let id=PhoenixInbox.profileSignal(value,uid:uid){await receive(.signal("directory-changed",.string(id)))}
                            else if let event=PhoenixInbox.activitySignal(value,uid:uid){await receive(.signal(event.table,event.row))}
                        } else if event=="broadcast",!share,await watch.joined {
                            let name=value["payload"]["event"].string ?? ""
                            let body=value["payload"]["payload"]
                            if name=="chat" { await receive(.message(body)) }
                            else if !name.isEmpty { await receive(.signal(name,body)) }
                        }
                    }
                }
                group.addTask {
                    var previous=access
                    while !Task.isCancelled {
                        try await Task.sleep(for:.seconds(20))
                        let ref=try await watch.heartbeat()
                        try await socket.send(.string(PhoenixInbox.frame(topic:"phoenix",event:"heartbeat",payload:.object([:]),ref:ref,joinRef:nil)))
                        let refreshed=try await self.inboxToken(epoch:epoch)
                        if refreshed != previous {
                            let authRef=await watch.nextRef()
                            try await socket.send(.string(PhoenixInbox.frame(topic:topic,event:"access_token",payload:.object(["access_token":.string(refreshed)]),ref:authRef,joinRef:"1")))
                            previous=refreshed
                        }
                    }
                }
                defer { group.cancelAll();socket.cancel(with:.goingAway,reason:nil) }
                _ = try await group.next()
            }
        } onCancel: {
            socket.cancel(with:.goingAway,reason:nil)
        }
    }
    private func inboxCurrent(epoch:UUID)->Bool{generation==epoch}
    private func inboxToken(epoch:UUID) async throws -> String {
        guard generation==epoch else{throw NoiseError.changedAccount}
        let value=try await token()
        guard generation==epoch else{throw NoiseError.changedAccount};return value
    }
}

public extension CloudClient {
    /// Read the account's own statistics with the existing Worker snapshot
    /// protocol. No music history is sent to the other account.
    func personalStats(expectedUID: String) async throws -> [JSONValue] {
        guard session?.user.id == expectedUID else {throw NoiseError.changedAccount}
        let result=try await authorized(path:"/personal-stats",worker:true,method:"POST",body:.object(["version":.null,"rows":.array([])]))
        guard let rows=result["snapshot"].array else{throw NoiseError.invalidResponse}
        return rows
    }
    func blend(peer:String,action:BlendAction,candidates:[String]=[],invitationID:String?=nil,expectedUID:String) async throws -> BlendState {
        guard let uid=session?.user.id else{throw NoiseError.noSession}
        guard uid==expectedUID else{throw NoiseError.changedAccount}
        guard peer != uid,UUID(uuidString:peer) != nil,candidates.count<=80,
              candidates.allSatisfy({UUID(uuidString:$0) != nil}) else{throw NoiseError.invalidFile}
        let consenting=action == .invite || action == .accept
        guard consenting || candidates.isEmpty else{throw NoiseError.invalidFile}
        if action == .accept || action == .reject || action == .cancel {
            guard let invitationID,UUID(uuidString:invitationID) != nil else{throw NoiseError.invalidFile}
        }
        let result=try await authorized(path:"/rest/v1/rpc/noise_blend_invitation",worker:false,method:"POST",
            body:.object(["p_peer":.string(peer),"p_action":.string(action.rawValue),
                          "p_candidates":.array(candidates.map(JSONValue.string)),
                          "p_invitation_id":invitationID.map(JSONValue.string) ?? .null]))
        return try BlendState(result)
    }
}

public extension CloudClient {
    func syncMoments(device:String,rows:[MomentRow],expectedUID:String)async throws->[MomentRow]{
        guard session?.user.id==expectedUID,UUID(uuidString:device) != nil,rows.count<=250,rows.allSatisfy({$0.valid && $0.seconds<=86400})else{throw NoiseError.invalidResponse}
        let value=try await authorized(path:"/rest/v1/rpc/noise_sync_moments",worker:false,method:"POST",body:.object(["p_device":.string(device),"p_rows":.array(rows.map(\.raw))]))
        guard let raw=value.array,raw.count<=50000 else{throw NoiseError.invalidResponse}
        let decoded=raw.compactMap(MomentRow.init(raw:))
        guard decoded.count==raw.count else{throw NoiseError.invalidResponse}
        return decoded
    }
    func syncListeningStats(version:String?,rows:[ListeningStat],expectedUID:String) async throws -> (version:String?,snapshot:[ListeningStat]?) {
        guard session?.user.id==expectedUID,rows.count<=250 else{throw NoiseError.changedAccount}
        let value=try await authorized(path:"/personal-stats",worker:true,method:"POST",body:.object([
            "version":version.map(JSONValue.string) ?? .null,"rows":.array(rows.map(\.raw))]))
        guard value.object?.keys.contains("version")==true else{throw NoiseError.invalidResponse}
        return (value["version"].string,value["snapshot"].array?.compactMap(ListeningStat.init(raw:)))
    }
}

extension CloudClient {
    public func readDNA(user:String,catalog:[Track]) async throws -> DNAReport {
        guard let uid = session?.user.id, uid.lowercased() == config.ownerId,
              UUID(uuidString:user) != nil else { throw NoiseError.unauthorized }
        let epoch = generation
        let value = try await authorized(path:"/admin-adn",worker:true,query:[.init(name:"user",value:user)])
        try Task.checkCancellation()
        guard generation == epoch, session?.user.id == uid else { throw NoiseError.changedAccount }
        return try DNAReport(value,catalog:catalog)
    }
}

private final class UploadProgressDelegate:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    let progress:@Sendable(Double)->Void
    init(_ progress:@escaping @Sendable(Double)->Void) { self.progress=progress }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didSendBodyData bytesSent:Int64,totalBytesSent:Int64,totalBytesExpectedToSend:Int64) {
        if totalBytesExpectedToSend>0 { progress(min(1,Double(totalBytesSent)/Double(totalBytesExpectedToSend))) }
    }
}

extension CloudClient {
    public func verifiedImportCatalog(known:[Track],expectedUID:String) async throws -> [Track] {
        let epoch=generation
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        if importHealth?.epoch != epoch || Date().timeIntervalSince(importHealth?.at ?? .distantPast)>=60 {
            let health=try await authorized(path:"/health",worker:true)
            guard generation==epoch,health["ready"].bool==true,health["approvalVersion"].number==1,
                  health["largeUploadVersion"].number==1,
                  let version=health["version"].string,(6...11).contains(Int(version.replacingOccurrences(of:"sonora-upload-v",with:"")) ?? 0)
            else{throw NoiseError.invalidConfiguration("Actualiza el Worker antes de subir música.")}
            importHealth=(epoch,Date())
        }
        if let saved=importSnapshot,saved.epoch==epoch,saved.uid==expectedUID,Date().timeIntervalSince(saved.at)<120{return saved.rows}
        let rows=try await catalog()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let previous=max(known.filter{!$0.isLocal}.count,importSnapshot?.epoch==epoch ? (importSnapshot?.rows.count ?? 0):0)
        guard (previous==0 || !rows.isEmpty),previous<20 || Double(rows.count)>=Double(previous)*0.65 else{throw NoiseError.invalidConfiguration("El catálogo remoto parece incompleto. Reintenta antes de subir.")}
        importSnapshot=(epoch,expectedUID,Date(),rows)
        return rows
    }
    public func confirmedImport(_ job:ImportJob,expectedUID:String) async throws -> Bool? {
        let epoch=generation
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        do {
            let result=try await authorized(path:"/submission",worker:true,query:[.init(name:"id",value:job.id)])
            guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            guard job.matchesReceipt(result),let visible=result["visible"].bool else {
                throw NoiseError.invalidConfiguration("La subida existe, pero sus metadatos no coinciden. No se volverá a subir automáticamente.")
            }
            return visible
        } catch NoiseError.remote(404) { return nil }
    }
    public func submitImport(_ job:ImportJob,file:URL,cover:URL?=nil,fallbackCoverKey:String?=nil,expectedUID:String,progress:@escaping @Sendable(Double)->Void) async throws -> Bool {
        guard job.valid,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
        let epoch=generation
        guard try await uploadPermission(),generation==epoch else { throw NoiseError.unauthorized }
        if let prior=try await confirmedImport(job,expectedUID:expectedUID) { return prior }
        guard generation==epoch,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
        guard file.isFileURL,let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              (12...90*1024*1024).contains(size),Double(size)*8/job.duration/1000<=150 else { throw NoiseError.invalidFile }
        var parameters=job.parameters
        if let cover,let size=try? cover.resourceValues(forKeys:[.fileSizeKey]).fileSize,
           (3...256*1024).contains(size),let data=try? Data(contentsOf:cover),
           data.starts(with:[0xff,0xd8,0xff]) {
            let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
            let expected="music/covers/shared/"+digest+".jpg"
            let query=[URLQueryItem(name:"hash",value:digest)]
            let existing=try await authorized(path:"/cover",worker:true,query:query)
            guard generation==epoch else { throw NoiseError.changedAccount }
            if existing["exists"].bool==true {
                guard existing["key"].string==expected else { throw NoiseError.invalidResponse }
            } else {
                let credential=try await token()
                guard generation==epoch else { throw NoiseError.changedAccount }
                var request=URLRequest(url:try config.url("/cover",worker:true,query:query))
                request.httpMethod="PUT"
                request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
                request.setValue("image/jpeg",forHTTPHeaderField:"Content-Type")
                request.httpBody=data
                let (bytes,response)=try await network.data(for:request)
                guard let status=(response as? HTTPURLResponse)?.statusCode,(200..<300).contains(status),
                      try JSONDecoder().decode(JSONValue.self,from:bytes)["key"].string==expected else { throw NoiseError.invalidResponse }
            }
            parameters.append(.init(name:"coverKey",value:expected))
        } else if let fallbackCoverKey {
            parameters.append(.init(name:"coverKey",value:fallbackCoverKey))
        }
        let credential=try await token()
        try Task.checkCancellation()
        guard generation==epoch,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
        var request=URLRequest(url:try config.url("/upload",worker:true,query:parameters),timeoutInterval:180)
        request.httpMethod="PUT"
        request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
        request.setValue("audio/mpeg",forHTTPHeaderField:"Content-Type")
        request.setValue(String(size),forHTTPHeaderField:"Content-Length")
        let options=URLSessionConfiguration.ephemeral
        options.timeoutIntervalForResource=1800
        options.timeoutIntervalForRequest=180
        let client=URLSession(configuration:options,delegate:UploadProgressDelegate(progress),delegateQueue:nil)
        defer { client.finishTasksAndInvalidate() }
        do {
            let (bytes,response)=try await client.upload(for:request,fromFile:file)
            try Task.checkCancellation()
            guard generation==epoch else { throw NoiseError.changedAccount }
            guard let status=(response as? HTTPURLResponse)?.statusCode else { throw NoiseError.invalidResponse }
            guard (200..<300).contains(status) else { throw NoiseError.remote(status) }
            let value=try JSONDecoder().decode(JSONValue.self,from:bytes)
            guard job.matchesReceipt(value) else { throw NoiseError.invalidResponse }
            guard let confirmed=try await confirmedImport(job,expectedUID:expectedUID) else{throw NoiseError.remote(503)}
            return confirmed
        } catch {
            try Task.checkCancellation()
            guard generation==epoch,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
            if let resolved=try await confirmedImport(job,expectedUID:expectedUID) { return resolved }
            throw error
        }
    }
}

public extension CloudClient {
    func catalogPrivileges() async throws -> CatalogPrivileges {
        CatalogPrivileges(try await verifyMembership())
    }
    func changeCatalogMetadata(_ track:Track,edit:CatalogMetadataEdit,expectedUID:String) async throws -> Track {
        guard !track.isLocal, UUID(uuidString:track.id) != nil,let body=edit.request,session?.user.id==expectedUID else { throw NoiseError.invalidFile }
        let epoch=generation
        guard try await catalogPrivileges().owner,generation==epoch else { throw NoiseError.unauthorized }
        let value=try await authorized(path:"/metadata",worker:true,query:[.init(name:"id",value:track.id)],method:"PUT",body:body)
        guard generation==epoch,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
        guard var updated=Track(remote:value),updated.id==track.id else { throw NoiseError.invalidResponse }
        // The mutation result does not include the separate published genre index.
        updated.genres=track.genres;updated.genreIndexed=track.genreIndexed;updated.year=track.year;updated.explicit_lyrics=track.explicit_lyrics;updated.audioMetadata=track.audioMetadata
        return updated
    }
    func deleteCatalogTrack(_ track:Track,expectedUID:String) async throws {
        guard !track.isLocal,UUID(uuidString:track.id) != nil,session?.user.id==expectedUID else { throw NoiseError.invalidFile }
        let epoch=generation
        guard try await catalogPrivileges().deleteTracks,generation==epoch else { throw NoiseError.unauthorized }
        let result=try await authorized(path:"/delete",worker:true,query:[.init(name:"id",value:track.id)],method:"DELETE")
        guard generation==epoch,session?.user.id==expectedUID else { throw NoiseError.changedAccount }
        guard result["deleted"].bool==true,result["id"].string==track.id else { throw NoiseError.invalidResponse }
    }
}

public extension CloudClient {
    private func karaokeQuery(device:String,op:String,params:[URLQueryItem]=[])throws->[URLQueryItem] {
        guard UUID(uuidString:device) != nil else{throw NoiseError.invalidFile}
        return [.init(name:"device",value:device),.init(name:"op",value:op)]+params
    }
    func karaokeManifest(device:String,enabled:Bool,tracks:[String])async throws {
        let result=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"manifest"),method:"PUT",body:KaraokeRelayContract.manifest(enabled,tracks:tracks))
        guard result["ok"].bool==true else{throw NoiseError.invalidResponse}
    }
    func karaokeInbox(device:String)async throws->[KaraokeRequest] {
        let result=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"inbox"))
        guard let requests=result["requests"].array else{throw NoiseError.invalidResponse}
        return requests.prefix(4).compactMap(KaraokeRequest.init)
    }
    func karaokeProviders(device:String,track:String)async throws->[KaraokeProvider] {
        guard UUID(uuidString:track) != nil else{throw NoiseError.invalidFile}
        let result=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"lookup",params:[.init(name:"track",value:track)]))
        guard let providers=result["providers"].array else{throw NoiseError.invalidResponse}
        return providers.prefix(4).compactMap(KaraokeProvider.init)
    }
    func karaokeRequest(device:String,ticket:KaraokeTicket)async throws {
        let value=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"request"),method:"POST",body:ticket.body)
        guard value["id"].string==ticket.id else{throw NoiseError.invalidResponse}
    }
    func karaokeReady(device:String,ticket:KaraokeTicket)async throws->Bool {
        let result=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"status",params:ticket.parameters))
        return result["ready"].bool==true
    }
    func karaokeAck(device:String,ticket:KaraokeTicket)async throws {
        let result=try await authorized(path:"/noise-k-share",worker:true,query:try karaokeQuery(device:device,op:"ack",params:ticket.parameters),method:"POST")
        guard result["ok"].bool==true,result["deleted"].bool==true else{throw NoiseError.invalidResponse}
    }
    func karaokeUpload(device:String,id:String,file:URL,expectedUID:String)async throws {
        guard UUID(uuidString:id) != nil,session?.user.id==expectedUID,
              let count=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,(128...KaraokeRelayContract.limit).contains(count) else{throw NoiseError.invalidFile}
        let epoch=generation,credential=try await token()
        guard generation==epoch else{throw NoiseError.changedAccount}
        let query=try karaokeQuery(device:device,op:"upload",params:[.init(name:"id",value:id)])
        var request=URLRequest(url:try config.url("/noise-k-share",worker:true,query:query),timeoutInterval:45)
        request.httpMethod="PUT";request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization");request.setValue("audio/mpeg",forHTTPHeaderField:"Content-Type")
        let (bytes,response)=try await network.upload(for:request,fromFile:file)
        try Task.checkCancellation();guard generation==epoch else{throw NoiseError.changedAccount}
        guard let status=(response as? HTTPURLResponse)?.statusCode,(200..<300).contains(status),
              try JSONDecoder().decode(JSONValue.self,from:bytes)["ok"].bool==true else{throw NoiseError.invalidResponse}
    }
    func karaokeDownload(device:String,ticket:KaraokeTicket,expectedUID:String,to target:URL)async throws {
        guard session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let epoch=generation,credential=try await token()
        guard generation==epoch else{throw NoiseError.changedAccount}
        let query=try karaokeQuery(device:device,op:"download",params:ticket.parameters)
        var request=URLRequest(url:try config.url("/noise-k-share",worker:true,query:query),timeoutInterval:45)
        request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
        let (tmp,response)=try await network.download(for:request)
        defer{try? FileManager.default.removeItem(at:tmp)}
        try Task.checkCancellation();guard generation==epoch else{throw NoiseError.changedAccount}
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.mimeType=="audio/mpeg",
              let bytes=try tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize,(128...KaraokeRelayContract.limit).contains(bytes) else{throw NoiseError.invalidFile}
        try FileManager.default.moveItem(at:tmp,to:target)
    }
}

public extension CloudClient{
    func bucketUsage(expectedUID:String)async throws->BucketUsage{
        let epoch=generation
        guard session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        var total=BucketUsage(),cursor:String?=nil,seen=Set<String>()
        for _ in 0..<10_000{
            try Task.checkCancellation()
            guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            let query=cursor.map{[URLQueryItem(name:"cursor",value:$0)]} ?? []
            let page=try await authorized(path:"/storage-usage",worker:true,query:query)
            guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            cursor=try total.append(page)
            guard let next=cursor else{return total}
            guard seen.insert(next).inserted else{throw NoiseError.invalidResponse}
        }
        throw NoiseError.invalidResponse
    }
    func databaseUsage(expectedUID:String)async throws->DatabaseUsage{
        let epoch=generation
        guard session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        let raw=try await authorized(path:"/rest/v1/rpc/noise_db_usage",worker:false,method:"POST",body:.object([:]))
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return try DatabaseUsage(raw)
    }
}

public extension CloudClient{
    func ownerCatalog(expectedUID:String)async throws->[Track]{
        let epoch=generation
        guard session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        let rows=try await catalog()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return rows
    }
    func releaseSearch(album:String,artist:String,provider:String,release:String?=nil,expectedUID:String)async throws->JSONValue{
        guard ["itunes","deezer","musicbrainz"].contains(provider),session?.user.id==expectedUID,album.count<=120,artist.count<=200 else{throw NoiseError.invalidFile}
        let epoch=generation
        var q=release.map{[URLQueryItem(name:"release",value:$0)]} ?? [.init(name:"album",value:album),.init(name:"artist",value:artist)]
        if provider=="itunes"{q.append(.init(name:"country",value:"MX"))}
        let data=try await authorized(path:"/"+provider,worker:true,query:q)
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return data
    }
    private func ownerImage(path:String,query:[URLQueryItem],data:Data?=nil,expectedUID:String)async throws->(Data,HTTPURLResponse){
        let epoch=generation
        guard session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        let credential=try await token()
        guard generation==epoch else{throw NoiseError.changedAccount}
        var request=URLRequest(url:try config.url(path,worker:true,query:query),timeoutInterval:65)
        request.httpMethod=data==nil ? "GET":"PUT"
        request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization")
        if let data{request.httpBody=data;request.setValue("image/jpeg",forHTTPHeaderField:"Content-Type")}
        let (bytes,response)=try await network.data(for:request)
        try Task.checkCancellation()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        guard let http=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
        guard (200..<300).contains(http.statusCode)else{throw NoiseError.remote(http.statusCode)}
        return (bytes,http)
    }
    func ownerAlbumArtwork(_ url:String,expectedUID:String)async throws->Data{
        guard let c=URLComponents(string:url),c.scheme=="https",c.user==nil,c.password==nil,c.port==nil,url.count<=2048 else{throw NoiseError.invalidFile}
        let (data,h)=try await ownerImage(path:"/album-artwork",query:[.init(name:"url",value:url)],expectedUID:expectedUID)
        guard ["image/jpeg","image/png","image/webp"].contains(h.mimeType ?? ""),!data.isEmpty,data.count<=4*1024*1024 else{throw NoiseError.invalidFile}
        return data
    }
    func ensureAlbumCover(_ data:Data,expectedUID:String)async throws->String{
        guard data.count>2,data.count<=256*1024,data.prefix(2)==Data([255,216]),session?.user.id==expectedUID else{throw NoiseError.invalidFile}
        let epoch=generation
        let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
        let expected="music/covers/shared/"+hash+".jpg",q=[URLQueryItem(name:"hash",value:hash)]
        let existing=try await authorized(path:"/cover",worker:true,query:q)
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        if existing["exists"].bool==true{
            guard existing["key"].string==expected else{throw NoiseError.invalidResponse}
            return expected
        }
        let (bytes,_)=try await ownerImage(path:"/cover",query:q,data:data,expectedUID:expectedUID)
        guard try JSONDecoder().decode(JSONValue.self,from:bytes)["key"].string==expected else{throw NoiseError.invalidResponse}
        return expected
    }
    func editAlbumTrack(_ track:Track,name:String?,coverKey:String?,expectedUID:String)async throws->Track{
        let epoch=generation
        guard session?.user.id==expectedUID,!track.isLocal,UUID(uuidString:track.id) != nil,
              let body=CatalogMaintenancePlan.albumPatch(track,name:name,coverKey:coverKey) else{throw NoiseError.invalidFile}
        let value=try await authorized(path:"/metadata",worker:true,query:[.init(name:"id",value:track.id)],method:"PUT",body:body)
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        guard var updated=Track(remote:value),updated.id==track.id else{throw NoiseError.invalidResponse}
        if let name,updated.albumLabel.folded != name.folded{throw NoiseError.invalidResponse}
        if let coverKey,updated.coverKey != coverKey{throw NoiseError.invalidResponse}
        updated.genres=track.genres;updated.genreIndexed=track.genreIndexed;updated.year=track.year;updated.explicit_lyrics=track.explicit_lyrics;updated.audioMetadata=track.audioMetadata
        return updated
    }
    func optimizeOriginal(_ track:Track,originalFile:URL,encoded:URL,expectedUID:String,progress:@escaping @Sendable(Double)->Void)async throws->Track{
        let epoch=generation
        guard session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch,
              let source=track.sources["original"],track.quality != "128",source.hasPrefix("r2:music/uploads/"+track.id+"."),
              UUID(uuidString:track.id) != nil,track.duration.isFinite,track.duration>0 else{throw NoiseError.unauthorized}
        // The existing Worker expressly refuses streaming replacements; use
        // a bounded normal PUT and never delete the prior object ourselves.
        guard track.duration*16000<24*1024*1024 else{throw NoiseError.invalidConfiguration("El Worker actual limita las sustituciones a 25 MiB.")}
        try await NativeMP3.encode(originalFile,to:encoded){value in progress(value*0.65)}
        try Task.checkCancellation()
        let size=try encoded.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>12,size<=24*1024*1024 else{throw NoiseError.invalidFile}
        let credential=try await token()
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        let q:[URLQueryItem]=[("id",track.id),("ext","mp3"),("quality","128"),("replace",String(source.dropFirst(3))),("duration",String(track.duration)),("title",track.title),("artist",track.artist),("album",track.album ?? "Sencillos")].map{.init(name:$0.0,value:$0.1)}
        var request=URLRequest(url:try config.url("/upload",worker:true,query:q),timeoutInterval:180)
        request.httpMethod="PUT";request.setValue("Bearer "+credential,forHTTPHeaderField:"Authorization");request.setValue("audio/mpeg",forHTTPHeaderField:"Content-Type");request.setValue(String(size),forHTTPHeaderField:"Content-Length")
        let settings=URLSessionConfiguration.ephemeral;settings.timeoutIntervalForRequest=180;settings.timeoutIntervalForResource=600
        let session=URLSession(configuration:settings,delegate:UploadProgressDelegate{progress(0.65+$0*0.35)},delegateQueue:nil)
        defer{session.finishTasksAndInvalidate()}
        do{
            let (data,response)=try await session.upload(for:request,fromFile:encoded)
            guard generation==epoch,self.session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            guard let h=response as? HTTPURLResponse else{throw NoiseError.invalidResponse}
            guard (200..<300).contains(h.statusCode)else{throw NoiseError.remote(h.statusCode)}
            guard var updated=Track(remote:try JSONDecoder().decode(JSONValue.self,from:data)),updated.id==track.id,updated.quality=="128" else{throw NoiseError.invalidResponse}
            updated.genres=track.genres;updated.genreIndexed=track.genreIndexed;updated.year=track.year;updated.explicit_lyrics=track.explicit_lyrics;updated.audioMetadata=track.audioMetadata
            return updated
        }catch{
            try Task.checkCancellation()
            guard generation==epoch,self.session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            // A lost response must not prompt a destructive second upload.
            if let confirmed=try? await catalog(ids:[track.id]).first,confirmed.quality=="128"{return confirmed}
            throw error
        }
    }
    func artistChoices(name:String,page:Int,expectedUID:String)async throws->JSONValue{
        let epoch=generation
        guard ArtistPhotoService.eligible(name),(0...100).contains(page),session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        let data=try await authorized(path:"/artist-photo",worker:true,query:[.init(name:"name",value:name),.init(name:"choices",value:"2"),.init(name:"page",value:String(page))])
        guard generation==epoch,session?.user.id==expectedUID,data["choices"].array != nil else{throw NoiseError.invalidResponse}
        return data
    }
    func ownerArtistImage(name:String,choice:JSONValue,expectedUID:String)async throws->(Data,String,String){
        if let raw=choice["data"].string,raw.count<=2_800_000,let data=Data(base64Encoded:raw),!data.isEmpty,data.count<=2*1024*1024,
           let source=choice["source"].string{return(data,source,choice["credit"].string ?? "")}
        var q=[URLQueryItem(name:"name",value:name)]
        if let file=choice["file"].string,file.count<=250{q.append(.init(name:"file",value:file))}
        else if let artwork=choice["artwork"].string,artwork.count<=2048{q.append(.init(name:"artwork",value:artwork))}
        else{throw NoiseError.invalidFile}
        let (data,http)=try await ownerImage(path:"/artist-photo",query:q,expectedUID:expectedUID)
        guard ["image/jpeg","image/png","image/webp"].contains(http.mimeType ?? ""),!data.isEmpty,data.count<=2*1024*1024 else{throw NoiseError.invalidFile}
        return(data,http.value(forHTTPHeaderField:"X-Sonora-Photo-Source")?.removingPercentEncoding ?? choice["source"].string ?? "",http.value(forHTTPHeaderField:"X-Sonora-Photo-Credit")?.removingPercentEncoding ?? choice["credit"].string ?? "")
    }
    func saveArtistPhoto(name:String,data:Data,source:String,credit:String,expectedUID:String)async throws{
        guard ArtistPhotoService.eligible(name),data.count>2,data.count<=256*1024,data.prefix(2)==Data([255,216]),!source.isEmpty,source.count<2048,credit.count<500 else{throw NoiseError.invalidFile}
        let (bytes,_)=try await ownerImage(path:"/artist-photo",query:[.init(name:"name",value:name),.init(name:"source",value:source),.init(name:"credit",value:credit),.init(name:"replace",value:"1")],data:data,expectedUID:expectedUID)
        guard try JSONDecoder().decode(JSONValue.self,from:bytes)["saved"].bool==true else{throw NoiseError.invalidResponse}
    }
    func clearBucket(confirmation:String,expectedUID:String,progress:@Sendable(Int)async->Void)async throws{
        let epoch=generation
        guard confirmation=="LIMPIAR R2",session?.user.id==expectedUID,try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}
        var total=0
        for _ in 0..<10000{
            try Task.checkCancellation()
            guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
            let value=try await authorized(path:"/clean",worker:true,query:[.init(name:"confirm",value:confirmation)],method:"DELETE")
            guard let n=value["deleted"].number,n.isFinite,n>=0,n<=100000,let done=value["done"].bool else{throw NoiseError.invalidResponse}
            total+=Int(n);await progress(total)
            if done{return}
            guard n>0 else{throw NoiseError.invalidResponse}
        }
        throw NoiseError.invalidResponse
    }
}

public extension CloudClient{
    func deezerGenreAlbum(_ group:GenreGroup,expectedUID:String)async throws->JSONValue{
        let epoch=generation
        guard session?.user.id==expectedUID,!group.album.isEmpty,group.album.count<=300,!group.artist.isEmpty,group.artist.count<=200 else{throw NoiseError.invalidFile}
        var q=[URLQueryItem(name:"title",value:group.album),.init(name:"artist",value:group.artist)]
        if group.single{q.append(.init(name:"single",value:"1"))}
        let raw=try await authorized(path:"/genre-deezer",worker:true,query:q)
        guard generation==epoch,session?.user.id==expectedUID else{throw NoiseError.changedAccount}
        return raw["album"]
    }
    func deezerGenre(_ group:GenreGroup,expectedUID:String)async throws->[String:JSONValue]{
        GenreMatch.deezer(group,album:try await deezerGenreAlbum(group,expectedUID:expectedUID))
    }
    func publishGenreRows(_ rows:[String:JSONValue],upload:Bool,expectedUID:String)async throws->Int{
        let epoch=generation
        guard session?.user.id==expectedUID,!rows.isEmpty,rows.count<=(upload ? 10:50000),
              rows.allSatisfy({GenreMatch.valid($0.key,$0.value) && (!upload || $0.value["source"].string=="deezer-album")})else{throw NoiseError.invalidFile}
        var body:[String:JSONValue]=["schema":.number(1),"tracks":.object(rows)]
        if upload{body["mode"] = .string("upload")}
        else{guard try await catalogPrivileges().owner,generation==epoch else{throw NoiseError.unauthorized}}
        let value=JSONValue.object(body)
        guard (try JSONEncoder().encode(value)).count<=8*1024*1024 else{throw NoiseError.invalidFile}
        let answer=try await authorized(path:"/genre-index",worker:true,method:"PUT",body:value)
        guard generation==epoch,session?.user.id==expectedUID,let value=answer["affected"].number,value.isFinite,value>=0,value<=50000 else{throw NoiseError.invalidResponse}
        if upload{
            guard let accepted=answer["accepted"].array?.compactMap(\.string),let skipped=answer["skipped"].array?.compactMap(\.string),
                  Set(accepted+skipped)==Set(rows.keys),Set(accepted).isDisjoint(with:Set(skipped)) else{throw NoiseError.invalidResponse}
        }
        return Int(value)
    }
}
