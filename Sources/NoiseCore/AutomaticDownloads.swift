import Foundation

/// Rules are local to a deployment and account, never written to the shared
/// library. A removal suppresses only this installation's automatic work.
public struct AutomaticDownloads:Codable,Equatable,Sendable{
    public var all=false
    public private(set) var rules:Set<String>=[]
    public private(set) var skipped:Set<String>=[]
    public init(){}
    public var enabled:Bool{all || !rules.isEmpty}
    public static func validRule(_ rule:String)->Bool{
        rule=="favorites" || (rule.hasPrefix("playlist:") && rule.count>9) || (rule.hasPrefix("album:") && rule.count>6) || (rule.hasPrefix("artist:") && rule.count>7)
    }
    public mutating func setRule(_ rule:String,enabled:Bool){
        guard Self.validRule(rule) else{return}
        if enabled{rules.insert(rule);skipped=[]}else{rules.remove(rule)}
    }
    public mutating func setAll(_ value:Bool){all=value;if value{skipped=[]}}
    public mutating func skip(_ id:String){skipped.insert(id)}
    public mutating func allow(_ id:String){skipped.remove(id)}
    public mutating func reset(){skipped=[]}
    public func wanted(catalog:[Track],favorites:Set<String>,playlistTracks:Set<String>=[])->[Track]{
        guard enabled || !playlistTracks.isEmpty else{return []}
        let albums=Set(rules.filter{$0.hasPrefix("album:")}.map{String($0.dropFirst(6))})
        let artists=Set(rules.filter{$0.hasPrefix("artist:")}.map{String($0.dropFirst(7))})
        let likes=rules.contains("favorites")
        var seen=Set<String>()
        return catalog.filter{track in
            guard track.visible != false,!track.isLocal,track.source != nil,seen.insert(track.id).inserted else{return false}
            return all || playlistTracks.contains(track.id) || (likes && favorites.contains(track.id)) || albums.contains(track.albumKey) ||
                (!artists.isEmpty && ([track.artist]+(track.artists ?? [])).contains{artists.contains($0.folded)})
        }
    }
    /// Only automatic jobs may be cancelled on rule removal. Explicit manual
    /// transfers and already downloaded audio must survive.
    public func reconcile(queue:inout DownloadQueue,wanted:[Track],have:Set<String>,quality:AudioQuality,canFeed:Bool)->Set<String>{
        let wantedIDs=Set(wanted.map(\.id)).subtracting(skipped)
        let removed=Set(queue.jobs.filter{$0.automatic==true && !wantedIDs.contains($0.id)}.map(\.id))
        for id in removed{queue.cancel(id)}
        guard canFeed,(enabled || !wantedIDs.isEmpty),!queue.paused,!queue.jobs.contains(where:{$0.automatic==true && $0.phase == .failed}) else{return removed}
        let existing=Set(queue.jobs.map(\.id)).union(have)
        let capacity=max(0,6-queue.jobs.filter{$0.phase != .failed}.count)
        let next=Array(wanted.lazy.filter{!existing.contains($0.id) && wantedIDs.contains($0.id)}.prefix(capacity))
        _=queue.enqueue(next,quality:quality,have:have,automatic:true)
        return removed
    }
}
