import Foundation

/// Shared wire contract. Only catalog identifiers and playback order are sent;
/// local files, credentials and audio URLs never leave the device.
public struct QueueState:Equatable,Sendable{
    public let ids:[String],index:Int,position:Double,shuffle:Bool,repeatMode:String
    public let originPlaylist:String?,originAlbum:String?
    public init?(_ snapshot:PlaybackSnapshot){
        guard snapshot.trackIDs.indices.contains(snapshot.index),
              UUID(uuidString:snapshot.trackIDs[snapshot.index]) != nil else{return nil}
        let valid=snapshot.trackIDs.indices.filter{UUID(uuidString:snapshot.trackIDs[$0]) != nil}
        guard let at=valid.firstIndex(of:snapshot.index)else{return nil}
        let low=max(0,at-4999),high=min(valid.count,low+5000)
        ids=valid[low..<high].map{snapshot.trackIDs[$0]};index=at-low
        position=MixPlan.clamp(snapshot.position,0,86400);shuffle=snapshot.shuffle
        repeatMode=["off","all","one"].contains(snapshot.repeatMode) ? snapshot.repeatMode:"off"
        originPlaylist=snapshot.originPlaylist;originAlbum=snapshot.originAlbum
    }
    public init?(_ raw:JSONValue){
        guard let rows=raw["track_ids"].array,(1...5000).contains(rows.count),
              let at=raw["index"].number,at.isFinite,at.rounded()==at,at>=0,at<Double(rows.count),
              let position=raw["position"].number,position.isFinite,(0...86400).contains(position),
              let shuffle=raw["shuffle"].bool,let repeatMode=raw["repeat"].string,
              ["off","all","one"].contains(repeatMode)else{return nil}
        let ids=rows.compactMap(\.string);guard ids.count==rows.count,ids.allSatisfy({UUID(uuidString:$0) != nil})else{return nil}
        self.ids=ids;index=Int(at);self.position=position;self.shuffle=shuffle;self.repeatMode=repeatMode
        originPlaylist=raw["origin_playlist"].string;originAlbum=raw["origin_album"].string
    }
    public var raw:JSONValue{
        var fields:[String:JSONValue]=["track_ids":.array(ids.map(JSONValue.string)),"index":.number(Double(index)),"position":.number(position),"shuffle":.bool(shuffle),"repeat":.string(repeatMode)]
        if let originPlaylist{fields["origin_playlist"] = .string(String(originPlaylist.prefix(128)))}
        if let originAlbum{fields["origin_album"] = .string(String(originAlbum.prefix(300)))}
        return .object(fields)
    }
    public var current:String{ids[index]}
    public func snapshot(volume:Double=1,position:Double?=nil,updatedMS:Double?=nil,preserving local:PlaybackSnapshot?=nil)->PlaybackSnapshot{
        var snapshot=PlaybackSnapshot(trackIDs:ids,index:index,position:position ?? self.position,shuffle:shuffle,repeatMode:repeatMode,volume:volume,originPlaylist:originPlaylist,originAlbum:originAlbum,queueUpdatedMS:updatedMS)
        // The deployed wire contract only contains IDs/order. Retain local
        // radio metadata for the exact same queue; never guess it remotely.
        if let local,local.trackIDs==ids,local.originPlaylist==originPlaylist,local.originAlbum==originAlbum{
            snapshot.automaticIDs=local.automaticIDs
            snapshot.autoplayAnchorID=local.automaticIDs?.contains(current)==true ? local.autoplayAnchorID:current
            snapshot.flowMode=local.flowMode;snapshot.djMode=local.djMode;snapshot.momentsMode=local.momentsMode
        }
        return snapshot
    }
    public func sameOrder(_ other:Self?)->Bool{
        guard let other else{return false}
        return ids==other.ids && index==other.index && shuffle==other.shuffle && repeatMode==other.repeatMode && originPlaylist==other.originPlaylist && originAlbum==other.originAlbum
    }
    public func changed(_ other:Self?)->Bool{!sameOrder(other) || abs(position-(other?.position ?? 0))>=10}
    public func aligned(to song:String,position:Double)->Self?{
        if current==song{return QueueState(snapshot(position:position))}
        let at=ids.indices.filter{ids[$0]==song}.min{abs($0-index)<abs($1-index)}
        guard let at else{return nil}
        var s=snapshot(position:position);s.index=at;return QueueState(s)
    }
}
public struct VisibleQueueRow:Identifiable,Sendable{
    public let id:Int,track:Track
    public init(id:Int,track:Track){self.id=id;self.track=track}
}
public struct QueueSyncResponse:Sendable{
    public let revision:Int, state:QueueState?, writer:String?, activeDevice:String?, conflict:Bool,updatedMS:Double
    public init(_ raw:JSONValue)throws{
        guard let n=raw["revision"].number,n.isFinite,n.rounded()==n,(0...Double(Int32.max)).contains(n)else{throw NoiseError.invalidResponse}
        revision=Int(n);state=QueueState(raw["state"]);writer=raw["writer"].string;activeDevice=raw["active_device"].string;conflict=raw["conflict"].bool ?? false;updatedMS=raw["updated_ms"].number ?? 0
    }
}

/// Read before write; CAS is enforced by the server. Receiving a remote queue
/// never starts audio or touches the locally cached library. One poll per scope.
@MainActor
public final class QueueReplica{
    public private(set) var remote:QueueState?
    public private(set) var remoteUpdatedMS:Double=0
    private var revision:Int?
    private var lastLocal:QueueState?
    private var lastWritable:Bool?
    private var pendingRecovery=false
    private var lastRoom:String?
    private var nextPoll=Date.distantPast
    private var epoch=UUID()
    private var inFlight:UUID?
    public init(){}
    public func reset(preferRemote:Bool=false){epoch=UUID();inFlight=nil;remote=nil;remoteUpdatedMS=0;revision=nil;lastLocal=nil;lastWritable=preferRemote ? false:nil;pendingRecovery=false;lastRoom=nil;nextPoll = .distantPast}
    public func didRestore(_ state:QueueState){lastLocal=state;pendingRecovery=false}
    public func wake(){nextPoll = .distantPast}
    public func isPollDue(room:String?)->Bool{room != lastRoom || Date()>=nextPoll}
    public func poll(client:CloudClient,uid:String,device:String,room:String?,local:QueueState?,writable:Bool,playing:Bool,localUpdatedMS:Double?=nil,validateLocal:(@MainActor ()->Bool)?=nil)async->QueueState?{
        if room != lastRoom{reset();lastRoom=room}
        guard Date()>=nextPoll,inFlight==nil else{return nil}
        let flight=UUID();inFlight=flight
        defer{if inFlight==flight{inFlight=nil}}
        nextPoll=Date().addingTimeInterval(room==nil ? 5:3)
        let token=epoch,wasReadOnly=lastWritable == false,previous=(wasReadOnly && writable) ? nil:revision,baseline=lastLocal
        lastWritable=writable
        do{
            let result=try await client.queueSync(device:device,room:room,expectedUID:uid)
            guard token==epoch,!Task.isCancelled else{return nil}
            remote=result.state;remoteUpdatedMS=result.updatedMS;revision=result.revision
            // A slow read cannot publish a stale queue after the user skips,
            // reorders, switches accounts or hands playback to another device.
            if validateLocal?()==false{return nil}
            let allowed=writable && (result.activeDevice==nil || result.activeDevice==device)
            let changed=local.map{$0.changed(baseline)} ?? false
            let edited=local.map{!$0.sameOrder(baseline)} ?? false
            let locallyNewer = !wasReadOnly && previous==nil && room==nil && (localUpdatedMS ?? 0)>0 && (localUpdatedMS ?? 0)>result.updatedMS
            let publish=allowed && local != nil && (room != nil || playing || result.state==nil || locallyNewer || (previous != nil && changed && (!pendingRecovery || edited) && (previous==result.revision || edited)))
            if publish,let local,local.changed(result.state){
                let answer=try await client.queueSync(device:device,room:room,state:local,revision:result.revision,expectedUID:uid)
                guard token==epoch,!Task.isCancelled else{return nil}
                revision=answer.revision;remote=answer.state;remoteUpdatedMS=answer.updatedMS;lastLocal=local;pendingRecovery=answer.conflict
                if validateLocal?()==false{return nil}
                return answer.conflict ? answer.state:nil
            }
            lastLocal=local
            if (previous != result.revision && (result.writer != device || previous==nil)) || pendingRecovery {
                pendingRecovery=room==nil && allowed && !playing && result.state != nil
                return result.state
            }
        }catch{if token==epoch{nextPoll=Date().addingTimeInterval(10)}}
        return nil
    }
}
