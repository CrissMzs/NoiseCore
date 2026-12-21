import Foundation

public enum ChatReference:Sendable,Equatable {
    case song(String),profile(String),playlist(String)
    public init?(_ raw:String) {
        guard raw.utf8.count<=128 else{return nil}
        let code=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if code.uppercased().hasPrefix("SNR-"),let normalized=PlaylistShareCode.normalize(code){
            self = .playlist(normalized);return
        }
        let id=String(code.dropFirst(2)).lowercased()
        guard UUID(uuidString:id) != nil else{return nil}
        switch code.prefix(2).uppercased(){
        case "P-":self = .profile(id)
        case "T-":self = .song(id)
        default:return nil
        }
    }
    public var code:String{
        switch self{case .song(let id):return "T-"+id.lowercased()
        case .profile(let id):return "P-"+id.lowercased()
        case .playlist(let id):return id}
    }
}

/// A PWA reference link is a public identifier, not an access grant.
public struct MusicReference:Sendable,Equatable {
    public let reference:ChatReference
    public let position:Double?
    public init?(_ raw:String,base:URL) {
        if let code=ChatReference(raw){reference=code;position=nil;return}
        guard let url=URLComponents(string:raw.trimmingCharacters(in:.whitespacesAndNewlines)),let root=URLComponents(url:base,resolvingAgainstBaseURL:false),
              url.scheme=="https",url.host==root.host,url.port==root.port,url.user==nil,url.password==nil else{return nil}
        let path=root.path.hasSuffix("/") ? root.path:root.path+"/"
        guard url.path.hasPrefix(path) else{return nil}
        let suffix=String(url.path.dropFirst(path.count)).trimmingCharacters(in:CharacterSet(charactersIn:"/"))
        guard !suffix.contains("/"),let code=ChatReference(url.queryItems?.first(where:{$0.name=="noise-link"})?.value ?? suffix) else{return nil}
        reference=code
        if case .song=code,let at=url.queryItems?.first(where:{$0.name=="noise-at"})?.value,at.range(of:"^[0-9]{1,7}(?:[.][0-9]{1,2})?$",options:.regularExpression) != nil {position=Double(at)}
        else {position=nil}
    }
}
