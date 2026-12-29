import XCTest
import Foundation
@testable import NoiseCore

private final class TestVault: SessionVault, @unchecked Sendable {
    let lock = NSLock()
    private var session: AuthSession?
    func read() throws -> AuthSession? { lock.lock(); defer { lock.unlock() }; return session }
    func save(_ session: AuthSession) throws { lock.lock(); defer { lock.unlock() }; self.session = session }
    func remove() throws { lock.lock(); defer { lock.unlock() }; session = nil }
}
private final class FixtureProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (Int, JSONValue))?
    static var imageHandler:((URLRequest)throws->(Int,Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            if let handler=Self.imageHandler,let url=request.url,url.path=="/audio"{
                let (status,bytes)=try handler(request)
                let response=HTTPURLResponse(url:url,statusCode:status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"image/png"])!
                client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
                client?.urlProtocol(self,didLoad:bytes)
                client?.urlProtocolDidFinishLoading(self)
                return
            }
            guard let handler = Self.handler, let url = request.url else { throw NoiseError.invalidResponse }
            let (status, value) = try handler(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONEncoder().encode(value))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
final class CloudContractTests: XCTestCase {
    private let uid = "e1071752-7b74-4d08-bc7d-4a4c0578d1ce"
    private var deployment: Deployment { Deployment(supabaseUrl: "https://demo.supabase.co", supabaseKey: "sb_publishable_fake", workerUrl: "https://demo.workers.dev", ownerId: uid) }
    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        return URLSession(configuration: config)
    }
    private func authFixture() throws -> JSONValue {
        let claims = JSONValue.object(["iss": .string(deployment.supabaseUrl + "/auth/v1"), "sub": .string(uid)])
        let data = try JSONEncoder().encode(claims).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return .object(["access_token": .string("header."+data+".signature"), "refresh_token": .string("test-refresh"),
                        "expires_at": .number(Date().timeIntervalSince1970+3600), "user": .object(["id": .string(uid), "email": .string("test@example.invalid")])])
    }
    func testProfileUploadsValidatedAvatarBeforeEditAndRotatesCode()async throws{
        let uid=uid,auth=try authFixture(),vault=TestVault(),bytes=Data([0xff,0xd8,0xff,0xd9])
        let reference=PersonalCover.reference(bytes),inline=try XCTUnwrap(PersonalCover.inline(bytes)),code="SNRF0123456789ABCDEF"
        var uploaded=false
        FixtureProtocol.handler={req in
            switch req.url?.path{
            case "/auth/v1/token":return (200,auth)
            case "/me":return (200,.object(["id":.string(uid)]))
            case "/personal-cover":
                XCTAssertEqual(req.httpMethod,"PUT");uploaded=true
                return (200,.object(["ref":.string(reference)]))
            case "/rest/v1/rpc/noise_social_edit_profile":
                XCTAssertTrue(uploaded)
                return (200,.object(["profile":.object(["user_id":.string(uid),"display_name":.string("Nuevo"),"avatar":.string(reference)]),"code":.string(code),"people":.array([])]))
            case "/rest/v1/rpc/noise_social_my_code":return (200,.string(code))
            default:throw NoiseError.invalidResponse
            }
        }
        defer{FixtureProtocol.handler=nil}
        let client=try CloudClient(config:deployment,vault:vault,network:session())
        _=try await client.signIn(email:"test@example.invalid",password:"fake")
        let edit=try FriendProfileEdit(name:"Nuevo",avatar:inline)
        let result=try await client.editSocialProfile(edit,expectedUID:uid)
        XCTAssertEqual(result.profile.avatar,reference);XCTAssertEqual(result.profile.name,"Nuevo")
        let rotated=try await client.rotateFriendCode(expectedUID:uid);XCTAssertEqual(rotated,code)
    }
    func testDeezerGlobalUsesExistingMetadataProxy()async throws{
        let uid=uid,auth=try authFixture(),vault=TestVault()
        FixtureProtocol.handler={req in
            switch req.url?.path{
            case "/auth/v1/token":return (200,auth)
            case "/me":return (200,.object(["id":.string(uid)]))
            case "/deezer-catalog":
                let query=URLComponents(url:try XCTUnwrap(req.url),resolvingAgainstBaseURL:false)?.queryItems
                XCTAssertEqual(query?.first(where:{$0.name=="path"})?.value,"search")
                XCTAssertEqual(query?.first(where:{$0.name=="q"})?.value,"test ñ")
                XCTAssertNotNil(req.value(forHTTPHeaderField:"Authorization"))
                return (200,.object(["data":.array([])]))
            default:throw NoiseError.invalidResponse
            }
        }
        defer{FixtureProtocol.handler=nil}
        let cloud=try CloudClient(config:deployment,vault:vault,network:session())
        _=try await cloud.signIn(email:"test@example.invalid",password:"fake")
        let value=try await cloud.deezerCatalog(path:"search",query:"test ñ")
        XCTAssertEqual(value["data"].array,[])
        do{_=try await cloud.deezerCatalog(path:"https://example.com",query:"test");XCTFail("Ruta no autorizada")}catch{}
    }
    func testShareExistingAuthenticatedRPC()async throws{
        let uid=uid,auth=try authFixture(),vault=TestVault()
        FixtureProtocol.handler={req in
            switch req.url?.path{
            case "/auth/v1/token":return (200,auth)
            case "/me":return (200,.object(["id":.string(uid)]))
            case "/rest/v1/rpc/noise_share_v3":
                XCTAssertEqual(req.httpMethod,"POST")
                XCTAssertEqual(req.value(forHTTPHeaderField:"apikey"),"sb_publishable_fake")
                XCTAssertNotNil(req.value(forHTTPHeaderField:"Authorization"))
                return (200,.object(["room":.null,"server_ms":.number(10),"roster":.string("v"),"invites":.array([])]))
            default:throw NoiseError.invalidResponse
            }
        }
        defer{FixtureProtocol.handler=nil}
        let cloud=try CloudClient(config:deployment,vault:vault,network:session())
        _=try await cloud.signIn(email:"test@example.invalid",password:"fake")
        let result=try await cloud.noiseShare(.init(.snapshot),previous:nil,expectedUID:uid)
        XCTAssertNil(result.room);XCTAssertEqual(result.roster,"v")
        do{_=try await cloud.noiseShare(.init(.snapshot),previous:nil,expectedUID:UUID().uuidString);XCTFail("Debe rechazar otra cuenta")}
        catch{if case NoiseError.changedAccount=error{}else{XCTFail("Error inesperado: \(error)")}}
    }
    func testLoginRequiresMembershipAndOnlyThenPersists() async throws {
        let vault = TestVault(), auth = try authFixture(), uid = uid
        let cloud = try CloudClient(config: deployment, vault: vault, network: session())
        FixtureProtocol.handler = { req in
            if req.url?.path == "/auth/v1/token" { return (200,auth) }
            if req.url?.path == "/me" { return (403,.object([:])) }
            throw NoiseError.invalidResponse
        }
        defer { FixtureProtocol.handler = nil }
        do { _ = try await cloud.signIn(email: "test@example.invalid", password: "fake"); XCTFail("Must reject an unauthorized member") }
        catch { XCTAssertNil(try vault.read()) }
        FixtureProtocol.handler = { req in
            if req.url?.path == "/auth/v1/token" {
                XCTAssertEqual(req.value(forHTTPHeaderField: "apikey"), "sb_publishable_fake")
                return (200,auth)
            }
            if req.url?.path == "/me" {
                XCTAssertNotNil(req.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(req.value(forHTTPHeaderField: "apikey"))
                return (200,.object(["id":.string(uid)]))
            }
            throw NoiseError.invalidResponse
        }
        let member = try await cloud.signIn(email: "test@example.invalid", password: "fake")
        XCTAssertEqual(member.id, uid); XCTAssertEqual(try vault.read()?.user.id, uid)
    }
    func testPersonalCoverUsesWorkerAndConfirmsHashBeforeLibrarySync()async throws{
        let uid=uid,auth=try authFixture(),vault=TestVault(),data=Data([0xff,0xd8,0xff,0xd9])
        let ref=PersonalCover.reference(data),inline=try XCTUnwrap(PersonalCover.inline(data))
        var calls=0
        FixtureProtocol.handler={req in
            switch req.url?.path{
            case "/auth/v1/token":return (200,auth)
            case "/me":return (200,.object(["id":.string(uid)]))
            case "/rest/v1/sonora_library":
                return (200,.array([.object(["updated_at":.string("v1"),"data":.object(["playlists":.array([.object(["id":.string("p"),"name":.string("P"),"tracks":.array([])])])])])]))
            case "/personal-cover":
                calls+=1
                XCTAssertEqual(req.httpMethod,"PUT")
                XCTAssertEqual(req.url?.host,"demo.workers.dev")
                XCTAssertEqual(req.value(forHTTPHeaderField:"Content-Type"),"image/jpeg")
                XCTAssertNotNil(req.value(forHTTPHeaderField:"Authorization"))
                XCTAssertNil(req.value(forHTTPHeaderField:"apikey"))
                return (200,.object(["ref":.string(ref)]))
            case "/rest/v1/rpc/noise_library_sync":
                XCTAssertEqual(calls,1)
                return (200,.object(["version":.string("v2")]))
            default:throw NoiseError.invalidResponse
            }
        }
        defer{FixtureProtocol.handler=nil}
        let client=try CloudClient(config:deployment,vault:vault,network:session())
        _=try await client.signIn(email:"test@example.invalid",password:"fake")
        let result=try await client.flush([.init(.playlistCover,target:"p",text:inline)])
        XCTAssertEqual(result.playlists.first?.cover,ref);XCTAssertEqual(calls,1)
    }
    func testCASReappliesOnlyExplicitEditsAfterRemoteConflict() async throws {
        let vault = TestVault(), auth = try authFixture(), uid = uid
        let old = JSONValue.object(["playlists":.array([]), "favorites":.array([])])
        let concurrent = JSONValue.object(["playlists":.array([.object(["id":.string("remote"),"name":.string("En otro dispositivo"),"tracks":.array([])])]),"favorites":.array([.string("other")])])
        var writes = 0
        FixtureProtocol.handler = { req in
            switch req.url?.path {
            case "/auth/v1/token": return (200, auth)
            case "/me": return (200,.object(["id":.string(uid)]))
            case "/rest/v1/sonora_library":
                return (200,.array([.object(["data":old,"updated_at":.string("2026-12-17T00:00:00Z")])]))
            case "/rest/v1/rpc/noise_library_sync":
                writes += 1
                if writes == 1 { return (200,.object(["version":.string("2026-12-17T00:00:01Z"),"snapshot":concurrent])) }
                return (200,.object(["version":.string("2026-12-17T00:00:02Z")]))
            default: throw NoiseError.invalidResponse
            }
        }
        defer { FixtureProtocol.handler = nil }
        let cloud = try CloudClient(config: deployment, vault: vault, network: session())
        _ = try await cloud.signIn(email:"test@example.invalid",password:"fake")
        let result = try await cloud.flush([LibraryOperation(.favorite,target:uid,flag:true)])
        XCTAssertEqual(writes,2)
        XCTAssertEqual(result.playlists.first?.id,"remote")
        XCTAssertEqual(result.favorites, ["other",uid])
    }
    func testArtworkRenewsRejectedSignedURLOnce() async throws{
        let vault=TestVault(),auth=try authFixture(),uid=uid
        let worker=deployment.workerUrl,expires=Int(Date().timeIntervalSince1970+3600)
        let bytes=Data([0x89,0x50,0x4e,0x47]),signatures=TestSignatures()
        FixtureProtocol.handler={req in
            switch req.url?.path{
            case "/auth/v1/token":return (200,auth)
            case "/me":return (200,.object(["id":.string(uid)]))
            case "/sign":
                let attempt=signatures.next()
                return (200,.object(["url":.string(worker+"/audio?sig=fixture"+String(attempt)+"&expires="+String(expires))]))
            default:throw NoiseError.invalidResponse
            }
        }
        FixtureProtocol.imageHandler={request in
            let fresh=request.url?.absoluteString.contains("sig=fixture2")==true
            return fresh ? (200,bytes):(403,Data())
        }
        defer{FixtureProtocol.handler=nil;FixtureProtocol.imageHandler=nil}
        let cloud=try CloudClient(config:deployment,vault:vault,network:session())
        _=try await cloud.signIn(email:"test@example.invalid",password:"fake")
        let result=try await cloud.artwork("fixture.png")
        XCTAssertEqual(result,bytes)
        XCTAssertEqual(signatures.count,2)
    }
}

private final class TestSignatures:@unchecked Sendable{
    private let lock=NSLock()
    private var value=0
    var count:Int{lock.lock();defer{lock.unlock()};return value}
    func next()->Int{lock.lock();defer{lock.unlock()};value+=1;return value}
}
