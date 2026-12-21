import Foundation

public struct KaraokeQueue: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Identifiable, Equatable {
        public let id:String
        public let title:String
        public var failed:Bool
    }
    public private(set) var jobs:[Entry] = []
    public var paused = false
    public init() {}
    public var next:Entry? { paused ? nil : jobs.first { !$0.failed } }
    @discardableResult
    public mutating func add(_ song:Track) -> Bool {
        guard !song.id.isEmpty, song.duration.isFinite, song.duration>0, song.duration <= 360, jobs.count < 30, !jobs.contains(where:{$0.id==song.id}) else { return false }
        jobs.append(Entry(id:song.id,title:song.title,failed:false))
        return true
    }
    public mutating func remove(_ id:String) { jobs.removeAll { $0.id==id } }
    public mutating func mark(_ id:String,failed:Bool) {
        if let i=jobs.firstIndex(where:{$0.id==id}) { jobs[i].failed=failed }
    }
}
