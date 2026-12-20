import Foundation

public enum FriendCode{
    public static func normalize(_ raw:String)->String?{
        guard raw.utf8.count<=128 else{return nil}
        let code=raw.uppercased().filter{!$0.isWhitespace && $0 != "-"}
        guard code.range(of:"^SNRF[A-F0-9]{16}$",options:.regularExpression) != nil else{return nil}
        return code
    }
}
public struct FriendProfileEdit:Sendable{
    public let name:String,avatar:String?
    public init(name:String,avatar:String?)throws{
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty,clean.utf16.count<=60,avatar.map(PersonalCover.valid) != false else{throw NoiseError.invalidFile}
        self.name=clean;self.avatar=avatar
    }
    public func body(reference:String?)throws->JSONValue{
        let expected=avatar.map{value in PersonalCover.bytes(value).map(PersonalCover.reference) ?? value}
        guard expected==reference,reference.map(PersonalCover.validReference) != false else{throw NoiseError.invalidFile}
        return .object(["p_name":.string(name),"p_avatar":reference.map(JSONValue.string) ?? .null])
    }
}
