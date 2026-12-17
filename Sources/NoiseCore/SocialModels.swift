import Foundation

public struct SocialPerson: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isFriend: Bool
    public var avatar: String?
    public init?(json: JSONValue) {
        guard let uid = json["user_id"].string, UUID(uuidString: uid) != nil,
              let name = json["display_name"].string, !name.isEmpty else { return nil }
        self.id = uid; self.name = name; isFriend = json["is_friend"].bool ?? false
        avatar = json["avatar"].string
    }
}
public struct SocialDirectory: Codable, Equatable, Sendable {
    public var profile: SocialPerson
    public var code: String
    public var people: [SocialPerson]
    public init(_ json: JSONValue, uid: String) throws {
        guard let profile = SocialPerson(json: json["profile"]), profile.id == uid,
              let rows = json["people"].array else { throw NoiseError.invalidResponse }
        self.profile = profile
        code = json["code"].string ?? ""
        people = rows.compactMap(SocialPerson.init(json:)).filter { $0.id != uid }
    }
    public var friends: [SocialPerson] { people.filter(\.isFriend) }
}
public struct ChatMessage: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var ts: Int64
    public var from: String
    public var to: String
    public var text: String
    public var ref: String
    public var key: String { from + ":" + id }
    public init?(json: JSONValue, uid: String, peer: String) {
        guard let id = json["id"].string, UUID(uuidString: id) != nil,
              let stamp = json["ts"].number, stamp.isFinite, stamp >= 0, stamp < 9_999_999_999_999, stamp.rounded() == stamp,
              let from = json["from"].string, let to = json["to"].string,
              (from == uid && to == peer) || (from == peer && to == uid),
              let text = json["text"].string, text.utf8.count <= 600,
              let ref = json["ref"].string, ref.utf8.count <= 128,
              !text.isEmpty || !ref.isEmpty else { return nil }
        self.id = id; ts = Int64(stamp); self.from = from; self.to = to; self.text = text; self.ref = ref
    }
    public static func merge(_ old: [ChatMessage], _ new: [ChatMessage], limit: Int = 240) -> [ChatMessage] {
        let byKey = Dictionary((old+new).map { ($0.key,$0) },uniquingKeysWith: { _,new in new })
        return Array(byKey.values.sorted { ($0.ts,$0.id) < ($1.ts,$1.id) }.suffix(max(0,limit)))
    }
}
public struct ChatPage: Sendable {
    public var messages: [ChatMessage]
    public var cursor: String?
    public init(_ json: JSONValue, uid: String, peer: String) throws {
        guard let rows = json["messages"].array else { throw NoiseError.invalidResponse }
        messages = rows.compactMap { ChatMessage(json: $0, uid: uid, peer: peer) }
        cursor = json["cursor"].string
    }
}
public struct PendingChat: Codable, Equatable, Sendable {
    public var id: String
    public var ts: Int64
    public var text: String
    public var ref: String
    public init(text: String, ref: String = "", now: Date = Date()) throws {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.utf8.count <= 600, !clean.isEmpty || !ref.isEmpty, ref.utf8.count <= 128 else { throw NoiseError.invalidFile }
        id = UUID().uuidString.lowercased(); ts = Int64(now.timeIntervalSince1970*1000)
        self.text = clean; self.ref = ref
    }
    public func canRetry(now: Date = Date()) -> Bool { abs(now.timeIntervalSince1970*1000 - Double(ts)) < 590_000 }
    public var body: JSONValue { .object(["id":.string(id),"ts":.number(Double(ts)),"text":.string(text),"ref":.string(ref)]) }
}
