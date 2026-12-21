import Foundation

public struct HomeLayout: Codable, Equatable, Sendable {
    public static let modules = ["recommendations","moments","discovery","recent","added","playlists","library"]
    public static let labels = ["recommendations":"Recomendaciones","moments":"Nøise Moments","discovery":"Nøise Flow y DJ","recent":"Recientes","added":"Añadido recientemente","playlists":"Tus playlists","library":"Tu biblioteca"]
    public var order: [String]
    public var hidden: Set<String>
    public init(order: [String] = [], hidden: Set<String> = []) {
        var seen = Set<String>()
        self.order = (order + Self.modules).filter { Self.modules.contains($0) && seen.insert($0).inserted }
        self.hidden = hidden.intersection(Self.modules)
    }
    public var visible: [String] { order.filter { !hidden.contains($0) } }
    public mutating func move(_ key: String, by delta: Int) {
        guard let from = order.firstIndex(of:key), order.indices.contains(from+delta) else { return }
        order.swapAt(from,from+delta)
    }
}

public struct HomePicks: Sendable {
    public let feature: String?
    public let recommend: String?
    public let forgotten: String?
    public init(ids: [String], rows: [ListeningStat], today: Date = Date(), scope: String) {
        let day = ListeningDay.key(today)
        let cutoff = ListeningDay.key(Calendar.current.date(byAdding:.day,value:-30,to:today) ?? today)
        let allowed = Set(ids)
        var last = [String:String]()
        var scores = [String:(plays:Int,seconds:Double)]()
        for row in rows where allowed.contains(row.id) {
            if row.seconds > 0 && row.day <= day { last[row.id] = max(last[row.id] ?? "",row.day) }
            if row.plays > 0 || row.seconds > 0 {
                scores[row.id,default:(0,0)].plays += row.plays
                scores[row.id,default:(0,0)].seconds += row.seconds
            }
        }
        let top = scores.keys.sorted { a,b in
            guard let x = scores[a], let y = scores[b] else { return a < b }
            if x.plays != y.plays { return x.plays > y.plays }
            if x.seconds != y.seconds { return x.seconds > y.seconds }
            return a < b
        }
        let pool = ids.filter { (last[$0] ?? "9999") <= cutoff }.sorted { (last[$0] ?? "") < (last[$1] ?? "") }
        func pick(_ list:[String], _ key:String) -> String? {
            guard !list.isEmpty else { return nil }
            let seed = Int(OfflineStore.digest(scope + day + key).prefix(8),radix:16) ?? 0
            return list[seed % list.count]
        }
        feature = pick(Array(top.prefix(10)),"top")
        recommend = pick(ids,"recommend")
        forgotten = pick(Array(pool.prefix(30)),"forgotten")
    }
}
