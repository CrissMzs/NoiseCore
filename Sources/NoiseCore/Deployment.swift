import Foundation

public enum NoiseError: LocalizedError, Equatable {
    case invalidConfiguration(String), invalidResponse, unauthorized, noSession, changedAccount, remote(Int), missingAudio, conflict, invalidFile
    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let value): return value
        case .invalidResponse: return "La respuesta del servidor no es válida."
        case .unauthorized: return "La cuenta no tiene acceso o la sesión debe renovarse."
        case .noSession: return "Inicia sesión primero."
        case .changedAccount: return "La cuenta cambió durante la operación."
        case .remote(let code): return "El servicio respondió HTTP \(code)."
        case .missingAudio: return "No se encontró un archivo de audio disponible."
        case .conflict: return "La biblioteca cambió en otro dispositivo. Se conservarán los cambios pendientes."
        case .invalidFile: return "El archivo no es válido."
        }
    }
}

public struct Deployment: Codable, Equatable, Sendable {
    public var supabaseUrl: String
    public var supabaseKey: String
    public var workerUrl: String
    public var ownerId: String
    public init(supabaseUrl: String, supabaseKey: String, workerUrl: String, ownerId: String) {
        self.supabaseUrl = supabaseUrl; self.supabaseKey = supabaseKey
        self.workerUrl = workerUrl; self.ownerId = ownerId
    }
    public func validated() throws -> Deployment {
        let supabase = try Self.endpoint(supabaseUrl)
        let worker = try Self.endpoint(workerUrl)
        let key = supabaseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let publishable = key.range(of: "^sb_publishable_[A-Za-z0-9_-]+$", options: .regularExpression) != nil
        guard publishable || Self.claims(key)?["role"].string == "anon" else {
            throw NoiseError.invalidConfiguration("Usa una clave publishable o anon pública. Nunca service_role ni sb_secret.")
        }
        guard let id = UUID(uuidString: owner) else {
            throw NoiseError.invalidConfiguration("UUID del propietario inválido.")
        }
        return Deployment(supabaseUrl: supabase, supabaseKey: key, workerUrl: worker, ownerId: id.uuidString.lowercased())
    }
    public static func importJSON(_ data: Data) throws -> Deployment {
        guard data.count <= 16384 else { throw NoiseError.invalidFile }
        return try JSONDecoder().decode(Deployment.self, from: data).validated()
    }
    public static func endpoint(_ raw: String) throws -> String {
        let trim = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = URLComponents(string: trim), c.scheme?.lowercased() == "https",
              let host = c.host, !host.isEmpty, c.user == nil, c.password == nil,
              c.query == nil, c.fragment == nil, c.url != nil else {
            throw NoiseError.invalidConfiguration("Las URLs deben ser HTTPS y no contener credenciales ni parámetros.")
        }
        c.scheme = "https"
        c.host = host.lowercased()
        while c.path.hasSuffix("/") { c.path.removeLast() }
        guard let url = c.string else { throw NoiseError.invalidConfiguration("Endpoint inválido.") }
        return url
    }
    public static func claims(_ token: String) -> JSONValue? {
        let fields = token.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        var b = String(fields[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let data = Data(base64Encoded: b) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }
    public func url(_ path: String, worker: Bool, query: [URLQueryItem] = []) throws -> URL {
        guard path.hasPrefix("/"), !path.contains("?"), !path.contains("#"),
              var c = URLComponents(string: (worker ? workerUrl : supabaseUrl) + path) else { throw NoiseError.invalidResponse }
        if !query.isEmpty { c.queryItems = query }
        guard let u = c.url else { throw NoiseError.invalidResponse }; return u
    }
    public func validatesSignedURL(_ url: URL) -> Bool {
        guard let base = URLComponents(string: workerUrl), let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return c.scheme == "https" && c.host?.lowercased() == base.host?.lowercased() &&
            (c.port ?? 443) == (base.port ?? 443) && c.user == nil && c.password == nil &&
            c.path == "/audio" && c.fragment == nil &&
            c.queryItems?.contains(where: { $0.name == "sig" && !($0.value ?? "").isEmpty }) == true
    }
}
