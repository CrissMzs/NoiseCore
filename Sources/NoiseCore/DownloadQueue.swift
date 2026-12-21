import Foundation

public enum AudioQuality:String,Codable,CaseIterable,Identifiable,Sendable {
    case low="48",standard="96",high="128"
    public var id:String{rawValue}
    public var label:String{rawValue+" kbps"}
    public func source(for track:Track)->String?{track.sources[rawValue] ?? track.source}
}
public struct OfflinePreferences:Codable,Equatable,Sendable {
    public var downloadQuality:AudioQuality = .standard
    public var streamQuality:AudioQuality = .high
    public var lowConsumption=true
    public var adaptive:Bool?
    public func capacity(memoryPressure:Bool,thermalPressure:Bool,lowPower:Bool) -> Int {
        guard adaptive != false else { return concurrency }
        if memoryPressure || thermalPressure { return 1 }
        return lowPower ? min(concurrency,2) : concurrency
    }
    public var offlineOnly=false
    public init(){}
    public var concurrency:Int{lowConsumption ? 2:3}
}

/// Durable queue: signed URLs are deliberately never persisted. The source
/// identifier is pinned per job, so changing quality does not strand an active
/// transfer or mislabel which file was downloaded.
public struct DownloadJob:Codable,Identifiable,Equatable,Sendable {
    public enum Phase:String,Codable,Sendable{case pending,active,failed}
    public var track:Track
    public var source:String
    public var phase:Phase = .pending
    public var automatic:Bool?
    public var attempts=0
    public var retryAt:Date?
    public var error:String?
    public var id:String{track.id}
    public init(track:Track,source:String,automatic:Bool=false){self.track=track.withoutEphemeralCover();self.source=source;self.automatic=automatic}
}
public struct DownloadQueue:Codable,Equatable,Sendable {
    public private(set) var jobs:[DownloadJob]=[]
    public private(set) var paused=false
    public init(){}
    public mutating func enqueue(_ tracks:[Track],quality:AudioQuality,have:Set<String>,automatic:Bool=false)->Int{
        var seen=Set(jobs.map(\.id)).union(have)
        var count=0
        if !automatic{
            // Explicitly downloading an already queued automatic track
            // promotes it to manual, so disabling a rule cannot cancel it.
            let ids=Set(tracks.map(\.id))
            for i in jobs.indices where ids.contains(jobs[i].id) && jobs[i].automatic==true{jobs[i].automatic=false;count+=1}
        }
        for track in tracks where !track.isLocal && !track.id.isEmpty {
            guard let source=quality.source(for:track),!source.isEmpty,seen.insert(track.id).inserted else{continue}
            jobs.append(DownloadJob(track:track,source:source,automatic:automatic));count+=1
        }
        return count
    }
    public mutating func restored(){
        for index in jobs.indices where jobs[index].phase == .active{jobs[index].phase = .pending}
        var seen=Set<String>();jobs=jobs.filter{seen.insert($0.id).inserted}
    }
    public mutating func setPaused(_ value:Bool){
        paused=value
        if value{restored()}
    }
    public mutating func begin(capacity:Int,excluding:Set<String>=[],now:Date=Date())->[DownloadJob]{
        guard !paused,capacity>0 else{return []}
        var result:[DownloadJob]=[]
        for index in jobs.indices where result.count<capacity {
            guard jobs[index].phase == .pending,!excluding.contains(jobs[index].id),jobs[index].retryAt.map({$0<=now}) != false else{continue}
            jobs[index].phase = .active;jobs[index].retryAt=nil;jobs[index].error=nil
            result.append(jobs[index])
        }
        return result
    }
    public mutating func cancel(_ id:String){jobs.removeAll{$0.id==id}}
    public mutating func markPending(_ id:String){
        guard let i=jobs.firstIndex(where:{$0.id==id && $0.phase == .active})else{return}
        jobs[i].phase = .pending
    }
    public mutating func failure(_ id:String,message:String,retryable:Bool,now:Date=Date()){
        guard let index=jobs.firstIndex(where:{$0.id==id && $0.phase == .active})else{return}
        var job=jobs.remove(at:index);job.attempts+=1;job.error=String(message.prefix(180))
        if retryable,job.attempts<3{
            job.phase = .pending;job.retryAt=now.addingTimeInterval(Double(job.attempts*job.attempts)*8)
        }else{job.phase = .failed;job.retryAt=nil}
        jobs.append(job)
    }
    public mutating func retry(_ id:String){
        guard let index=jobs.firstIndex(where:{$0.id==id && $0.phase == .failed})else{return}
        jobs[index].phase = .pending;jobs[index].attempts=0;jobs[index].retryAt=nil;jobs[index].error=nil
    }
    public mutating func removeCompleted(_ ids:Set<String>){jobs.removeAll{ids.contains($0.id)}}
}
