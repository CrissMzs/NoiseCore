import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Checks public, read-only deployment endpoints before credentials are saved.
public enum DeploymentVerifier {
    private struct AuthSettings: Decodable { let external: [String: Bool] }
    private struct WorkerHealth: Decodable { let ready: Bool; let version: String }

    public static func verify(_ candidate: Deployment, network: URLSession? = nil) async throws -> Deployment {
        let config = try candidate.validated()
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 12
        settings.timeoutIntervalForResource = 18
        let session = network ?? URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil)
        defer { if network == nil { session.finishTasksAndInvalidate() } }
        var auth = URLRequest(url: try config.url("/auth/v1/settings", worker: false))
        auth.setValue(config.supabaseKey, forHTTPHeaderField: "apikey")
        auth.setValue("application/json", forHTTPHeaderField: "Accept")
        var health = URLRequest(url: try config.url("/health", worker: true))
        health.setValue("application/json", forHTTPHeaderField: "Accept")
        let authRequest = auth, healthRequest = health
        async let authData = fetch(authRequest, service: "Supabase", session: session)
        async let healthData = fetch(healthRequest, service: "Worker R2", session: session)
        let rawAuth = try await authData
        guard (try? JSONDecoder().decode(AuthSettings.self, from: rawAuth)) != nil else {
            throw NoiseError.invalidConfiguration("Supabase no devolvió una configuración de autenticación válida.")
        }
        let rawHealth = try await healthData
        guard let status = try? JSONDecoder().decode(WorkerHealth.self, from: rawHealth),
              status.ready, !status.version.isEmpty else {
            throw NoiseError.invalidConfiguration("El Worker R2 no está listo o no devolvió un estado válido.")
        }
        return config
    }

    private static func fetch(_ request: URLRequest, service: String, session: URLSession) async throws -> Data {
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw NoiseError.invalidConfiguration("\(service) no respondió: \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw NoiseError.invalidConfiguration("\(service) devolvió una respuesta inesperada.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NoiseError.invalidConfiguration("\(service) respondió HTTP \(http.statusCode). Revisa sus credenciales y configuración.")
        }
        return data
    }
}
