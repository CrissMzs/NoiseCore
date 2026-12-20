import Foundation

public enum ShareMode:String,Codable,Sendable,CaseIterable{
    case single,both
    public var title:String{self == .single ? "Escucha en mi dispositivo":"Escucha en ambos"}
}
public enum ShareAction:String,Sendable{
    case snapshot,heartbeat,create,invite,accept,decline,remove,mode,end,leave,abandon,publish,prepare,ready,started,blocked,command,ack
    case partyEnable="party_enable",partyDisable="party_disable",partyDuration="party_duration",partyClose="party_close",partyPropose="party_propose",partyVote="party_vote"
}
public struct ShareRequest:Sendable{
    public let action:ShareAction,args:[String:JSONValue]
    public init(_ action:ShareAction,_ args:[String:JSONValue]=[:]){self.action=action;self.args=args}
    public func body(roster:String)throws->JSONValue{
        let allowed:Set<String>
        switch action{
        case .snapshot:allowed=[]
        case .create:allowed=["p_mode"]
        case .invite,.remove:allowed=["p_room","p_user"]
        case .mode:allowed=["p_room","p_mode"]
        case .publish,.prepare:allowed=["p_room","p_track","p_entry","p_position","p_playing","p_duration"]
        case .ready,.started,.blocked:allowed=["p_room","p_generation"]
        case .command:allowed=["p_room","p_command","p_position","p_track"]
        case .ack:allowed=["p_room","p_command","p_playing"]
        case .partyEnable,.partyDisable:allowed=["p_room","p_duration"]
        case .partyDuration:allowed=["p_room","p_entry","p_duration"]
        case .partyClose:allowed=["p_room","p_entry"]
        case .partyPropose,.partyVote:allowed=["p_room","p_entry","p_track"]
        case .accept,.decline,.end,.leave:allowed=["p_room","p_user"]
        default:allowed=["p_room"]
        }
        guard Set(args.keys).isSubset(of:allowed),roster.utf8.count<=32_768 else{throw NoiseError.invalidFile}
        if action != .snapshot && action != .create{
            guard let room=args["p_room"]?.string,UUID(uuidString:room) != nil else{throw NoiseError.invalidFile}
        }
        for key in ["p_user","p_track"]{
            if let v=args[key],v != .null{
                guard let id=v.string,UUID(uuidString:id) != nil else{throw NoiseError.invalidFile}
            }
        }
        if let v=args["p_entry"],v != .null{guard let s=v.string,!s.isEmpty,s.utf8.count<=250 else{throw NoiseError.invalidFile}}
        if let v=args["p_mode"]{guard let mode=v.string,ShareMode(rawValue:mode) != nil else{throw NoiseError.invalidFile}}
        if let v=args["p_generation"]{guard let n=v.number,n.isFinite,n>=0,n<=9_000_000_000_000,n.rounded()==n else{throw NoiseError.invalidFile}}
        for key in ["p_position","p_duration"]{
            if let v=args[key]{guard let n=v.number,n.isFinite,n>=0,n<=86400 else{throw NoiseError.invalidFile}}
        }
        if let v=args["p_playing"]{guard v.bool != nil else{throw NoiseError.invalidFile}}
        if action == .command{
            guard let type=args["p_command"]?.string,["select","toggle","play","pause","next","prev","seek"].contains(type)else{throw NoiseError.invalidFile}
        }
        if action == .ack{guard let id=args["p_command"]?.string,!id.isEmpty,id.utf8.count<=250 else{throw NoiseError.invalidFile}}
        var body=args;body["p_action"] = .string(action.rawValue);body["p_roster"] = .string(roster)
        return .object(body)
    }
    public static func transport(_ action:ShareAction,room:String,transport:DeviceTransport)->ShareRequest{
        ShareRequest(action,["p_room":.string(room),"p_track":transport.track.map(JSONValue.string) ?? .null,
                             "p_entry":transport.entry.map(JSONValue.string) ?? .null,"p_position":.number(transport.position),
                             "p_playing":.bool(transport.playing),"p_duration":.number(transport.duration)])
    }
    public static func barrier(_ action:ShareAction,room:ShareRoom)->ShareRequest{
        .init(action,["p_room":.string(room.id),"p_generation":.number(room.generation)])
    }
}
public struct ShareMember:Identifiable,Equatable,Sendable{
    public let id:String,name:String,avatar:String?,status:String
    public init?(_ raw:JSONValue){
        guard let id=raw["user_id"].string,UUID(uuidString:id) != nil,let status=raw["status"].string,["joined","invited"].contains(status)else{return nil}
        self.id=id;self.status=status;name=String((raw["display_name"].string ?? "Amigo").prefix(60));avatar=raw["avatar"].string.flatMap{PersonalCover.valid($0) ? $0:nil}
    }
}
public struct ShareInvite:Identifiable,Equatable,Sendable{
    public let id:String,host:String,name:String
    public init?(_ raw:JSONValue){
        guard let id=raw["id"].string,UUID(uuidString:id) != nil,let host=raw["host"].string,UUID(uuidString:host) != nil else{return nil}
        self.id=id;self.host=host;name=String((raw["name"].string ?? "Amigo").prefix(60))
    }
}
public struct ShareParty:Sendable,Equatable{
    public struct Proposal:Sendable,Equatable{
        public let track:String,at:Double
        public init?(_ raw:JSONValue){
            guard let track=raw["track"].string,UUID(uuidString:track) != nil else{return nil}
            self.track=track;at=raw["at"].number.flatMap{$0.isFinite ? $0:nil} ?? 0
        }
    }
    public struct Candidate:Identifiable,Equatable,Sendable{
        public let id:String,users:[String],votes:Int,at:Double
    }
    public let round:String,entry:String,track:String,duration:Double,closed:Bool,winner:String?
    public let proposals:[String:Proposal],votes:[String:String]
    public init?(_ raw:JSONValue){
        guard let round=raw["round"].string,!round.isEmpty,round.utf8.count<=250,
              let entry=raw["entry"].string,!entry.isEmpty,entry.utf8.count<=250,
              let track=raw["track"].string,UUID(uuidString:track) != nil else{return nil}
        self.round=round;self.entry=entry;self.track=track;duration=MixPlan.clamp(raw["duration"].number ?? 0,0,86400)
        closed=raw["closed"].bool ?? false;winner=raw["winner"].string.flatMap{UUID(uuidString:$0) != nil ? $0:nil}
        proposals=(raw["proposals"].object ?? [:]).filter{UUID(uuidString:$0.key) != nil}.compactMapValues(Proposal.init)
        votes=(raw["votes"].object ?? [:]).filter{UUID(uuidString:$0.key) != nil}.compactMapValues{$0.string.flatMap{UUID(uuidString:$0) != nil ? $0:nil}}
    }
    public var candidates:[Candidate]{
        var grouped:[String:[String]]=[:],counts:[String:Int]=[:]
        for (user,proposal) in proposals{grouped[proposal.track,default:[]].append(user)}
        for track in votes.values{counts[track,default:0]+=1}
        var rows:[Candidate]=[]
        for (id,users) in grouped{
            let at=users.compactMap{proposals[$0]?.at}.min() ?? 0
            rows.append(Candidate(id:id,users:users.sorted(),votes:counts[id] ?? 0,at:at))
        }
        return rows.sorted{a,b in a.at==b.at ? a.id<b.id:a.at<b.at}
    }
    public func remaining(position:Double)->Double{max(0,duration-20-position)}
}
public struct ShareRoom:Sendable{
    public let id:String,host:String,mode:ShareMode,phase:String,generation:Double,trackID:String?,entry:String?
    public let position:Double,duration:Double,playing:Bool,updatedMS:Double,startMS:Double?
    public let readyCount:Int,startedCount:Int,joinedCount:Int
    public let party:ShareParty?,command:DeviceSessionState.Command?,pendingCommand:String?,commandResult:String?,commandOK:Bool?
    public var key:String{id+":"+String(generation)}
    public var waiting:Bool{mode == .both && (phase=="preparing" || phase=="scheduled" && startedCount<joinedCount)}
    public init(_ raw:JSONValue)throws{
        guard let id=raw["id"].string,UUID(uuidString:id) != nil,let host=raw["host"].string,UUID(uuidString:host) != nil,
              let modeName=raw["mode"].string,let mode=ShareMode(rawValue:modeName),
              let phase=raw["phase"].string,!phase.isEmpty,
              let generation=raw["generation"].number,generation.isFinite,generation>=0,generation.rounded()==generation,
              let updated=raw["updated_ms"].number,updated.isFinite else{throw NoiseError.invalidResponse}
        self.id=id;self.host=host;self.mode=mode;self.phase=phase;self.generation=generation
        trackID=raw["track_id"].string.flatMap{UUID(uuidString:$0) != nil ? $0:nil}
        entry=raw["entry_id"].string.flatMap{!$0.isEmpty && $0.utf8.count<=250 ? $0:nil}
        position=MixPlan.clamp(raw["position"].number ?? 0,0,86400)
        duration=MixPlan.clamp(raw["duration"].number ?? 0,0,86400);playing=raw["playing"].bool ?? false
        updatedMS=updated;startMS=raw["start_ms"].number.flatMap{$0.isFinite ? $0:nil}
        if mode == .both && phase=="scheduled" && startMS==nil{throw NoiseError.invalidResponse}
        func count(_ key:String)->Int{Int(MixPlan.clamp(raw[key].number ?? 0,0,8))}
        readyCount=count("ready_count");startedCount=count("started_count");joinedCount=count("joined_count")
        party=ShareParty(raw["party"]);command=DeviceSessionState.Command(raw["command"]);pendingCommand=raw["pending_command"].string
        commandResult=raw["command_result"]["id"].string;commandOK=raw["command_result"]["ok"].bool
    }
}
public struct ShareSnapshot:Sendable{
    public let room:ShareRoom?,roster:String,members:[ShareMember],invites:[ShareInvite],serverMS:Double,receivedUptime:Double,partyError:String?
    public init(_ raw:JSONValue,previous:ShareSnapshot?=nil,receivedUptime:Double=ProcessInfo.processInfo.systemUptime)throws{
        guard raw.object != nil,let serverMS=raw["server_ms"].number,serverMS.isFinite,receivedUptime.isFinite else{throw NoiseError.invalidResponse}
        self.serverMS=serverMS;self.receivedUptime=receivedUptime
        if raw["room"] == .null{room=nil}else{room=try ShareRoom(raw["room"])}
        roster=raw["roster"].string ?? ""
        if let rows=raw["members"].array{members=Array(rows.prefix(8).compactMap(ShareMember.init))}
        else if previous?.roster==roster && previous?.room?.id==room?.id{members=previous?.members ?? []}
        else{members=[]}
        invites=Array((raw["invites"].array ?? []).prefix(64).compactMap(ShareInvite.init));partyError=raw["party_error"].string
    }
    public func serverNow(uptime:Double=ProcessInfo.processInfo.systemUptime)->Double{serverMS+max(0,uptime-receivedUptime)*1000}
    public func position(uptime:Double=ProcessInfo.processInfo.systemUptime)->Double{
        guard let room else{return 0}
        let elapsed=room.playing ? max(0,(serverNow(uptime:uptime)-(room.startMS ?? room.updatedMS))/1000):0
        return MixPlan.clamp(room.position+elapsed,0,room.duration>0 ? room.duration:86400)
    }
    public func secondsToStart(uptime:Double=ProcessInfo.processInfo.systemUptime)->Double?{room?.startMS.map{($0-serverNow(uptime:uptime))/1000}}
    public func leaseExpired(uptime:Double=ProcessInfo.processInfo.systemUptime)->Bool{uptime-receivedUptime>=90}
}
public struct SharePublishedTransport:Sendable{
    public let transport:DeviceTransport,uptime:Double
    public init(_ transport:DeviceTransport,uptime:Double){self.transport=transport;self.uptime=uptime}
    public static func changed(_ next:DeviceTransport,previous:SharePublishedTransport?,uptime:Double,seek:Bool)->Bool{
        guard let previous else{return true}
        let last=previous.transport
        if next.track != last.track || next.entry != last.entry || next.playing != last.playing{return true}
        let expected=last.position+(last.playing ? max(0,uptime-previous.uptime):0)
        return seek && abs(next.position-expected)>1.5
    }
}
public struct ShareAbandon:Codable,Sendable{public let room:String,uid:String;public init(room:String,uid:String){self.room=room;self.uid=uid}}
