import Foundation

public enum ModerationPermission:String,CaseIterable,Codable,Sendable {
    case approve,deleteTracks="delete_tracks",addUsers="add_users",deleteUsers="delete_users",manualUpload="manual_upload"
    public var label:String{switch self{case .approve:"Aprobar";case .deleteTracks:"Eliminar canciones de R2";case .addUsers:"Añadir usuario";case .deleteUsers:"Eliminar usuario";case .manualUpload:"Añadir música"}}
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

public struct ManagedUser:Identifiable,Equatable,Sendable{
    public let id:String,name:String,email:String,role:String
    public let admin:Bool,active:Bool
    public let permissions:Set<ModerationPermission>
    public init?(raw:JSONValue){
        guard let id=raw["id"].string,UUID(uuidString:id) != nil,let active=raw["active"].bool,let admin=raw["admin"].bool else{return nil}
        self.id=id;self.active=active;self.admin=admin
        email=raw["email"].string ?? "";name=raw["name"].string ?? email;role=raw["role"].string ?? "collaborator"
        permissions=Set((raw["permissions"].array ?? []).compactMap{$0.string.flatMap(ModerationPermission.init(rawValue:))})
    }
    public func editable(by directory:ApprovalDirectory,me:String)->Bool{directory.admin && !admin && id != me}
    public func deletable(by directory:ApprovalDirectory,me:String)->Bool{
        !admin && id != me && directory.allows(.deleteUsers) && (role != "moderator" || directory.admin)
    }
}
public struct ManagedUsersPage:Sendable{
    public let users:[ManagedUser],nextPage:Int?
    public init(raw:JSONValue,current:Int)throws{
        guard let rows=raw["users"].array else{throw NoiseError.invalidResponse}
        users=rows.compactMap{ManagedUser(raw:$0)}
        if let number=raw["nextPage"].number,number.isFinite,number.rounded()==number,number>Double(current),number<=10000{nextPage=Int(number)}else{nextPage=nil}
    }
}
public enum ManagedUserAction:Sendable{
    case create(name:String,email:String,password:String)
    case activate(ManagedUser),suspend(ManagedUser),delete(ManagedUser),password(ManagedUser,String)
    case permissions(ManagedUser,moderator:Bool,Set<ModerationPermission>)
    public func permitted(by directory:ApprovalDirectory,me:String)->Bool{
        switch self{
        case .create:return directory.allows(.addUsers)
        case .delete(let user):return user.deletable(by:directory,me:me)
        case .activate(let u),.suspend(let u),.password(let u,_),.permissions(let u,_,_):return u.editable(by:directory,me:me)
        }
    }
    public static func validPassword(_ password:String)->Bool{(12...72).contains(password.utf8.count)}
    public func request()throws->(method:String,body:JSONValue){
        var value:[String:JSONValue]=[:]
        var method="PUT"
        switch self{
        case .create(let name,let email,let password):
            let n=name.trimmingCharacters(in:.whitespacesAndNewlines),e=email.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !n.isEmpty,n.count<=80,e.count<=254,e.contains("@"),Self.validPassword(password)else{throw NoiseError.invalidResponse}
            method="POST";value=["name":.string(n),"email":.string(e),"password":.string(password)]
        case .activate(let user):value=["id":.string(user.id),"action":.string("activate")]
        case .suspend(let user):value=["id":.string(user.id),"action":.string("suspend")]
        case .delete(let user):value=["id":.string(user.id),"action":.string("delete")]
        case .password(let user,let password):
            guard Self.validPassword(password)else{throw NoiseError.invalidResponse}
            value=["id":.string(user.id),"action":.string("password"),"password":.string(password)]
        case .permissions(let user,let moderator,let permissions):
            value=["id":.string(user.id),"action":.string("permissions"),"role":.string(moderator ? "moderator":"collaborator"),"permissions":.array((moderator ? permissions.map(\.rawValue).sorted():[]).map(JSONValue.string))]
        }
        return (method,.object(value))
    }
}
