import Foundation
import XCTest
@testable import NoiseCore

final class DeploymentVerifierTests: XCTestCase {
    private func config(worker: String = "https://worker.example.com") -> Deployment {
        Deployment(supabaseUrl: "https://database.example.com", supabaseKey: "sb_publishable_test_key",
                   workerUrl: worker, ownerId: "00000000-0000-4000-8000-000000000001")
    }

    func testPublicEndpointsValidateAndConfigurationSurvivesReopen() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [DeploymentProbeProtocol.self]
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        let candidate = config()
        let verified = try await DeploymentVerifier.verify(candidate, network: session)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try OfflineStore(root: root).write(verified, name: "deployment")
        XCTAssertEqual(try OfflineStore(root: root).read(Deployment.self, name: "deployment"), candidate)
    }

    func testUnreadyWorkerRejected() async throws {
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [DeploymentProbeProtocol.self]
        let session = URLSession(configuration: settings)
        defer { session.invalidateAndCancel() }
        do {
            _ = try await DeploymentVerifier.verify(config(worker: "https://bad.example.com"), network: session)
            XCTFail("An unready Worker must not validate")
        } catch let error as NoiseError {
            XCTAssertTrue(error.localizedDescription.contains("Worker"))
        }
    }
}
private final class DeploymentProbeProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let answer: String
        let code: Int
        if url.path == "/auth/v1/settings", request.value(forHTTPHeaderField: "apikey") == "sb_publishable_test_key" {
            answer = "{\"external\":{\"email\":true}}"; code = 200
        } else if url.path == "/health", request.value(forHTTPHeaderField: "apikey") == nil {
            answer = url.host == "bad.example.com" ? "{\"ready\":false,\"version\":\"test\"}" : "{\"ready\":true,\"version\":\"test\"}"
            code = 200
        } else { answer = "{}"; code = 400 }
        guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
