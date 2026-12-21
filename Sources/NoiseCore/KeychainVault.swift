import Foundation
import Security

public struct KeychainVault: SessionVault {
    private let scope: String
    public init(config: Deployment) { scope = config.supabaseUrl + "|" + config.workerUrl + "|" + config.ownerId }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.crissmzs.noisecore.auth", kSecAttrAccount as String: scope] }
    public func read() throws -> AuthSession? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw VaultError(status: status) }
        return try JSONDecoder().decode(AuthSession.self, from: data)
    }
    public func save(_ session: AuthSession) throws {
        let data = try JSONEncoder().encode(session)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var q = query; q[kSecValueData as String] = data
            let add = SecItemAdd(q as CFDictionary, nil)
            guard add == errSecSuccess else { throw VaultError(status: add) }
        } else if status != errSecSuccess { throw VaultError(status: status) }
    }
    public func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError(status: status) }
    }
}
private struct VaultError: LocalizedError { var status: OSStatus; var errorDescription: String? { "No se pudo acceder al llavero de macOS (\(status))." } }


/// The authenticated relay returns a sealed credential. Keep even this opaque
/// value in the macOS keychain, scoped to deployment, member and provider.
public struct AIServiceVault:Sendable{
    private var service="com.crissmzs.noisecore.ai"
    init(telegramScope:String){service="com.crissmzs.noisecore.telegram";scope=telegramScope}
    init(spotifyScope:String){service="com.crissmzs.noisecore.spotify";scope=spotifyScope}
    private let scope:String
    public init(config:Deployment,member:String,provider:DJProvider){scope=config.supabaseUrl+"|"+config.workerUrl+"|"+member+"|"+provider.rawValue}
    private var query:[String:Any]{[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:scope]}
    public func read()throws->String?{
        var q=query;q[kSecReturnData as String]=true;q[kSecMatchLimit as String]=kSecMatchLimitOne
        var result:CFTypeRef?;let status=SecItemCopyMatching(q as CFDictionary,&result)
        if status==errSecItemNotFound{return nil}
        guard status==errSecSuccess,let data=result as? Data,let text=String(data:data,encoding:.utf8)else{throw VaultError(status:status)}
        return text
    }
    public func save(_ text:String)throws{
        let data=Data(text.utf8),status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status==errSecItemNotFound{
            var q=query;q[kSecValueData as String]=data
            let added=SecItemAdd(q as CFDictionary,nil);guard added==errSecSuccess else{throw VaultError(status:added)}
        }else if status != errSecSuccess{throw VaultError(status:status)}
    }
    public func remove()throws{let status=SecItemDelete(query as CFDictionary);guard status==errSecSuccess || status==errSecItemNotFound else{throw VaultError(status:status)}}
}
