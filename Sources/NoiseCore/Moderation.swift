import Foundation

public enum ModerationPermission:String,CaseIterable,Codable,Sendable {
    case approve,deleteTracks="delete_tracks",addUsers="add_users",deleteUsers="delete_users"
    public var label:String{switch self{case .approve:"Aprobar";case .deleteTracks:"Eliminar canciones de R2";case .addUsers:"Añadir usuario";case .deleteUsers:"Eliminar usuario"}}
}
public enum ReviewDecision:String,Codable,Sendable {case approve,reject}
public struct ApprovalItem:Identifiable,Sendable,Equatable{
    public let trackID:String,uploader:String,title:String,artist:String,album:String,albumArtist:String
    public let duration:Double
    public let locked:ReviewDecision?
    public var id:String{uploader+"|"+trackID}
    public var group:String{OfflineStore.digest(uploader+"|"+album.folded+"|"+albumArtist.folded)}
    public init?(raw:JSONValue){
        guard let trackID=raw["id"].string,UUID(uuidString:trackID) != nil,
              let uploader=raw["uploadedBy"].string,UUID(uuidString:uploader) != nil,
              let title=raw["title"].string,let artist=raw["artist"].string else{return nil}
        self.trackID=trackID;self.uploader=uploader;self.title=title;self.artist=artist
        album=raw["album"].string ?? "";albumArtist=raw["albumArtist"].string ?? artist
        duration=max(0,raw["duration"].number ?? 0)
        if let decision=raw["decision"].string,!decision.isEmpty{
            guard let parsed=ReviewDecision(rawValue:decision)else{return nil};locked=parsed
        }else{locked=nil}
    }
    public func allows(_ decision:ReviewDecision)->Bool{locked==nil || locked==decision}
}
public struct ApprovalDirectory:Sendable,Equatable {
    public let admin:Bool,role:String,permissions:Set<ModerationPermission>
    public var items:[ApprovalItem]
    public init(admin:Bool,role:String,permissions:Set<ModerationPermission>,items:[ApprovalItem]){
        self.admin=admin;self.role=role;self.permissions=permissions;self.items=items
    }
    public func allows(_ permission:ModerationPermission)->Bool{admin || role=="moderator" && permissions.contains(permission)}
    public func permits(_ decision:ReviewDecision)->Bool{allows(.approve) && (decision != .reject || allows(.deleteTracks))}
    public var groups:[[ApprovalItem]]{
        var order:[String]=[],groups:[String:[ApprovalItem]]=[:],seen=Set<String>()
        for item in items where seen.insert(item.id).inserted{
            if groups[item.group]==nil{order.append(item.group)}
            groups[item.group,default:[]].append(item)
        }
        return order.compactMap{groups[$0]}
    }
}
