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
