import Foundation
import Security
import Darwin

public struct TelegramCredentials:Codable,Sendable {
    public let apiID:Int32,apiHash:String,databaseKey:String
    public init(apiID:Int32,apiHash:String,databaseKey:String)throws {
        guard apiID>0,apiHash.range(of:"^[a-fA-F0-9]{32}$",options:.regularExpression) != nil,
              let key=Data(base64Encoded:databaseKey),key.count==32 else { throw NoiseError.invalidConfiguration("API ID o API hash de Telegram no válido.") }
        self.apiID=apiID;self.apiHash=apiHash;self.databaseKey=databaseKey
    }
    public static func create(apiID:Int32,apiHash:String)throws -> Self {
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,32,&bytes)==errSecSuccess else { throw NoiseError.invalidConfiguration("No se pudo crear la clave local.") }
        return try Self(apiID:apiID,apiHash:apiHash,databaseKey:Data(bytes).base64EncodedString())
    }
}

public struct TelegramVault:Sendable {
    private let keychain:AIServiceVault
    public init(scope:String) { keychain=AIServiceVault(telegramScope:scope) }
    public func read()throws->TelegramCredentials? {
        guard let value=try keychain.read(),let data=value.data(using:.utf8) else{return nil}
        let saved=try JSONDecoder().decode(TelegramCredentials.self,from:data)
        return try TelegramCredentials(apiID:saved.apiID,apiHash:saved.apiHash,databaseKey:saved.databaseKey)
    }
    public func save(_ value:TelegramCredentials)throws { try keychain.save(String(decoding:try JSONEncoder().encode(value),as:UTF8.self)) }
    public func remove()throws { try keychain.remove() }
}
public struct TelegramFailure:LocalizedError,Sendable {
    public let code:Int
    public let message:String
    public var errorDescription:String? {
        if code==429 { return "Telegram limitó temporalmente las consultas. Espera antes de volver a intentarlo." }
        // Never expose raw server messages that could echo credentials or phone numbers.
        return "Telegram: "+message+" (\(code))."
    }
    public init(code:Int,message:String="No se pudo completar la operación") { self.code=code;self.message=message }
}
/// Only authentication methods required by a previously registered account.
public enum TelegramAuthorizationPhase:String,Sendable {
    case parameters="authorizationStateWaitTdlibParameters",phone="authorizationStateWaitPhoneNumber"
    case code="authorizationStateWaitCode",password="authorizationStateWaitPassword"
    case email="authorizationStateWaitEmailAddress",emailCode="authorizationStateWaitEmailCode"
    case ready="authorizationStateReady",closed="authorizationStateClosed",closing="authorizationStateClosing"
    case loggingOut="authorizationStateLoggingOut",registration="authorizationStateWaitRegistration"
    case otherDevice="authorizationStateWaitOtherDeviceConfirmation"
    public func submission(_ value:String)->(method:String,body:[String:JSONValue])? {
        guard !value.isEmpty,value.utf8.count<=1024 else{return nil}
        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard self == .password || !trimmed.isEmpty else{return nil}
        switch self {
        case .phone:return ("setAuthenticationPhoneNumber",["phone_number":.string(trimmed)])
        case .code:return ("checkAuthenticationCode",["code":.string(trimmed)])
        case .password:return ("checkAuthenticationPassword",["password":.string(value)])
        case .email:return ("setAuthenticationEmailAddress",["email_address":.string(trimmed)])
        case .emailCode:return ("checkAuthenticationEmailCode",["code":.object(["@type":.string("emailAddressAuthenticationCode"),"code":.string(trimmed)])])
        default:return nil
        }
    }
}
public struct TelegramAudio:Identifiable,Equatable,Sendable {
    public let id:Int64,fileID:Int32,title:String,artist:String,name:String,size:Int64,duration:Double
    public init?(_ message:JSONValue,allowOutgoing:Bool=false) {
        guard let id=TelegramValue.integer(message["id"]),id>0,allowOutgoing || message["is_outgoing"].bool != true else{return nil}
        let content=message["content"],type=content["@type"].string ?? ""
        let media=type=="messageAudio" ? content["audio"]:content["document"]
        let ext=URL(fileURLWithPath:media["file_name"].string ?? "").pathExtension.lowercased()
        guard type=="messageAudio" || (type=="messageDocument" && ["mp3","m4a","wav","flac","aac","ogg","opus","aiff","caf"].contains(ext)),
              let file=TelegramValue.integer(media[type=="messageAudio" ? "audio":"document"]["id"]),file>0,file<=Int64(Int32.max) else{return nil}
        let info=media[type=="messageAudio" ? "audio":"document"]
        let size=max(TelegramValue.integer(info["size"]) ?? 0,TelegramValue.integer(info["expected_size"]) ?? 0)
        guard (1...512*1024*1024).contains(size) else{return nil}
        self.id=id;fileID=Int32(file);self.size=size
        name=String((media["file_name"].string ?? "audio").prefix(200))
        title=String((media["title"].string.flatMap{$0.isEmpty ? nil:$0} ?? URL(fileURLWithPath:name).deletingPathExtension().lastPathComponent).prefix(200))
        artist=String((media["performer"].string ?? "").prefix(200))
        duration=media["duration"].number ?? 0
    }
}
public struct TelegramCallback:Identifiable,Equatable,Sendable {
    public let message:Int64,label:String,data:String
    public var id:String { String(message)+"|"+data }
    public static func from(_ row:JSONValue)->[Self] {
        guard let id=TelegramValue.integer(row["id"]),row["reply_markup"]["@type"].string=="replyMarkupInlineKeyboard" else{return []}
        return (row["reply_markup"]["rows"].array ?? []).flatMap{$0.array ?? []}.compactMap { button in
            guard button["type"]["@type"].string=="inlineKeyboardButtonTypeCallback",let bytes=button["type"]["data"].string,
                  bytes.count<=4096,Data(base64Encoded:bytes) != nil,let text=button["text"].string,!text.isEmpty else{return nil}
            return Self(message:id,label:String(text.prefix(100)),data:bytes)
        }
    }
}
public enum TelegramValue {
    public static func integer(_ value:JSONValue)->Int64? {
        if let string=value.string { return Int64(string) }
        guard let n=value.number,n.isFinite,n.rounded()==n,abs(n)<9_007_199_254_740_992 else{return nil}
        return Int64(n)
    }
    /// Public identity only; no chat messages or files are requested.
    public static func botUsername(_ raw:String)->String? {
        var value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if value.hasPrefix("@"){value.removeFirst()}
        guard value.range(of:"^[A-Za-z0-9_]{5,32}$",options:.regularExpression) != nil else{return nil}
        return value.lowercased()
    }
    public static func verifiedBotID(chat:JSONValue,user:JSONValue,username:String)->Int64? {
        let type=chat["type"]
        guard let expected=botUsername(username),type["@type"].string=="chatTypePrivate",
              let id=integer(type["user_id"]),id>0,integer(user["id"])==id,
              user["type"]["@type"].string=="userTypeBot" else{return nil}
        let names=(user["usernames"]["active_usernames"].array ?? []).compactMap(\.string) + [user["username"].string].compactMap{$0}
        return names.contains(where:{$0.lowercased()==expected}) ? id:nil
    }
    public static func link(_ raw:String)->String? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.hasPrefix("spotify:") {
            let parts=text.split(separator:":").map(String.init)
            if parts.count==3 {return link("https://open.spotify.com/"+parts[1]+"/"+parts[2])}
        }
        guard let u=URLComponents(string:text),u.scheme=="https",u.user==nil,u.password==nil,u.port==nil,
              let host=u.host?.lowercased(),["open.spotify.com","www.deezer.com","deezer.com"].contains(host) else{return nil}
        var parts=u.path.split(separator:"/").map(String.init)
        if host != "open.spotify.com",parts.count==3,parts[0].count==2 {parts.removeFirst()}
        guard parts.count==2,["track","album","playlist"].contains(parts[0]) else{return nil}
        let pattern=host=="open.spotify.com" ? "^[a-zA-Z0-9]{22}$":"^[0-9]{1,20}$"
        guard parts[1].range(of:pattern,options:.regularExpression) != nil else{return nil}
        return "https://"+(host=="open.spotify.com" ? host:"www.deezer.com")+"/"+parts.joined(separator:"/")
    }
}
public extension StoreItem {
    var telegramLink:String? {
        guard kind != .artist else{return nil}
        return TelegramValue.link((id.hasPrefix("s") ? "https://open.spotify.com/":"https://www.deezer.com/")+kind.rawValue+"/"+remoteID)
    }
}

/// Native TDLib JSON interface. The actor is the only receiver of the process-wide
/// event queue; request extra IDs route overlapping asynchronous calls safely.
private final class TDLibrary:@unchecked Sendable {
    typealias Create=@convention(c) ()->Int32
    typealias Send=@convention(c) (Int32,UnsafePointer<CChar>)->Void
    typealias Receive=@convention(c) (Double)->UnsafePointer<CChar>?
    typealias Execute=@convention(c) (UnsafePointer<CChar>)->UnsafePointer<CChar>?
    let handle:UnsafeMutableRawPointer,create:Create,send:Send,receive:Receive,execute:Execute
    init()throws {
        #if os(iOS)
        let paths=[Bundle.main.privateFrameworksURL?.appendingPathComponent("NoiseTDLib.framework/NoiseTDLib").path].compactMap{$0}
        let missing="TDLib para iOS no está incorporado. Prepara el framework nativo antes de compilar."
        #else
        let paths=[Bundle.main.privateFrameworksURL?.appendingPathComponent("libtdjson.dylib").path,"/opt/homebrew/opt/tdlib/lib/libtdjson.dylib"].compactMap{$0}
        let missing="TDLib no está instalado. Usa el paquete macOS de Nøise."
        #endif
        guard let handle=paths.lazy.compactMap({dlopen($0,RTLD_NOW|RTLD_LOCAL)}).first else {throw NoiseError.invalidConfiguration(missing)}
        guard let c=dlsym(handle,"td_create_client_id"),let s=dlsym(handle,"td_send"),let r=dlsym(handle,"td_receive"),let e=dlsym(handle,"td_execute") else {
            dlclose(handle);throw NoiseError.invalidConfiguration("La versión instalada de TDLib no es compatible.")
        }
        self.handle=handle;create=unsafeBitCast(c,to:Create.self);send=unsafeBitCast(s,to:Send.self);receive=unsafeBitCast(r,to:Receive.self);execute=unsafeBitCast(e,to:Execute.self)
        _ = "{\"@type\":\"setLogVerbosityLevel\",\"new_verbosity_level\":0}".withCString{execute($0)}
    }
}
public actor TelegramClient {
    public static let shared=TelegramClient()
    private var library:TDLibrary?
    private var client:Int32?
    private var session:UUID?
    private var replies:[String:JSONValue]=[:]
    private var waiting=Set<String>()
    private var closed=Set<Int32>()
    private var authState:JSONValue?
    private var closing=false
    private init(){}
    private func send(_ type:String,fields:[String:JSONValue],client:Int32,extra:String?=nil)throws {
        guard let library else{throw NoiseError.invalidResponse}
        var value=fields;value["@type"] = .string(type)
        if let extra {value["@extra"] = .string(extra)}
        let json=String(decoding:try JSONEncoder().encode(JSONValue.object(value)),as:UTF8.self)
        json.withCString{library.send(client,$0)}
    }
    private func collect() {
        guard let library else{return}
        for _ in 0..<48 {
            guard let pointer=library.receive(0) else{break}
            let string=String(cString:pointer)
            guard string.utf8.count<=8*1024*1024,let value=try? JSONDecoder().decode(JSONValue.self,from:Data(string.utf8)),
                  let raw=TelegramValue.integer(value["@client_id"]),raw>0,raw<=Int64(Int32.max) else{continue}
            let id=Int32(raw)
            if value["@type"].string=="updateAuthorizationState" {
                let state=value["authorization_state"]
                if id==client,state["@type"].string=="authorizationStateClosed" {closed.insert(id)}
                if id==client {authState=state}
            }
            guard id==client,let extra=value["@extra"].string,waiting.contains(extra) else{continue}
            replies[extra]=value
        }
    }
    public func begin()async throws->UUID {
        guard !closing else {throw TelegramFailure(code:409,message:"Espera a que se cierre la conexión anterior")}
        if library==nil {library=try TDLibrary()}
        if let active=session {try await close(active)}
        guard let library else{throw NoiseError.invalidResponse}
        let id=library.create();guard id>0 else{throw NoiseError.invalidResponse}
        let key=UUID();client=id;session=key;authState=nil;closed.removeAll()
        return key
    }
    public func close(_ key:UUID)async throws {
        guard key==session,let id=client else{return}
        guard !closing else{return}
        closing=true;defer{closing=false}
        session=nil;waiting=[];replies=[:];authState=nil
        collect()
        if !closed.contains(id){try send("close",fields:[:],client:id)}
        let deadline=Date().addingTimeInterval(12)
        while !closed.contains(id),Date()<deadline {
            collect()
            _ = await Task.detached { try? await Task.sleep(for:.milliseconds(75)) }.value
        }
        guard closed.remove(id) != nil else{
            client=id;session=key;throw TelegramFailure(code:408,message:"El cliente todavía se está cerrando")
        }
        if client==id{client=nil}
    }
    public func request(_ key:UUID,_ type:String,_ fields:[String:JSONValue]=[:],timeout:Double=35)async throws->JSONValue {
        guard session==key,let id=client else{throw NoiseError.changedAccount}
        let extra=UUID().uuidString
        waiting.insert(extra);defer{waiting.remove(extra);replies.removeValue(forKey:extra)}
        try send(type,fields:fields,client:id,extra:extra)
        let deadline=Date().addingTimeInterval(timeout)
        while Date()<deadline {
            try Task.checkCancellation()
            guard session==key else{throw NoiseError.changedAccount}
            collect()
            if let response=replies.removeValue(forKey:extra) {
                if response["@type"].string=="error"{throw TelegramFailure(code:Int(response["code"].number ?? 400))}
                return response
            }
            try await Task.sleep(for:.milliseconds(90))
        }
        throw TelegramFailure(code:408,message:"La operación excedió el tiempo de espera")
    }
    public func isIdle()->Bool {client==nil && !closing}
    public func authorization(_ key:UUID)async throws->JSONValue {
        try await request(key,"getAuthorizationState")
    }
    public func initialize(_ key:UUID,credentials:TelegramCredentials,directory:URL)async throws {
        let database=directory.appendingPathComponent("database"),files=directory.appendingPathComponent("files")
        for path in [database,files] {try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        #if os(iOS)
        let deviceModel="Nøise para iOS"
        #else
        let deviceModel="Nøise para Mac"
        #endif
        _ = try await request(key,"setTdlibParameters",[
            "use_test_dc":.bool(false),"database_directory":.string(database.path),"files_directory":.string(files.path),
            "database_encryption_key":.string(credentials.databaseKey),"use_file_database":.bool(true),"use_chat_info_database":.bool(true),
            "use_message_database":.bool(false),"use_secret_chats":.bool(false),"api_id":.number(Double(credentials.apiID)),
            "api_hash":.string(credentials.apiHash),"system_language_code":.string("es"),"device_model":.string(deviceModel),
            "system_version":.string(ProcessInfo.processInfo.operatingSystemVersionString),"application_version":.string(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1")
        ])
    }
}
