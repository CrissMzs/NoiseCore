import XCTest
@testable import NoiseCore
final class ModerationTests:XCTestCase{
    func row(_ id:String=UUID().uuidString,user:String,decision:String?=nil)->ApprovalItem{
        ApprovalItem(raw:.object(["id":.string(id),"uploadedBy":.string(user),"title":.string("Song"),"album":.string("Album"),"artist":.string("Artist"),"decision":decision.map(JSONValue.string) ?? .null]))!
    }
    func testPermissionsAndLockedAction(){
        let user=UUID().uuidString,item=row(user:user,decision:"approve")
        XCTAssertTrue(item.allows(.approve));XCTAssertFalse(item.allows(.reject))
        var dir=ApprovalDirectory(admin:false,role:"moderator",permissions:[.approve],items:[item])
        XCTAssertTrue(dir.permits(.approve));XCTAssertFalse(dir.permits(.reject))
        dir=ApprovalDirectory(admin:false,role:"collaborator",permissions:[.approve,.deleteTracks],items:[item])
        XCTAssertFalse(dir.permits(.approve));XCTAssertFalse(dir.permits(.reject))
        dir=ApprovalDirectory(admin:true,role:"collaborator",permissions:[],items:[item])
        XCTAssertTrue(dir.permits(.reject))
    }
    func testGroupByUploaderAndDeduplicate(){
        let a=UUID().uuidString,b=UUID().uuidString
        let one=row(user:a),two=row(user:a),other=row(user:b)
        let dir=ApprovalDirectory(admin:false,role:"collaborator",permissions:[],items:[one,one,two,other])
        XCTAssertEqual(dir.groups.map(\.count),[2,1])
        XCTAssertNotEqual(one.group,other.group)
    }
}

extension ModerationTests{
    func testManagedUserActionsRequireOwnerOrScopedPermission()throws{
        let owner=UUID().uuidString,moderator=UUID().uuidString,colleague=UUID().uuidString
        func user(_ id:String,role:String,admin:Bool=false)->ManagedUser{
            ManagedUser(raw:.object(["id":.string(id),"name":.string(role),"active":.bool(true),"admin":.bool(admin),"role":.string(role)]))!
        }
        let mod=user(moderator,role:"moderator"),other=user(colleague,role:"collaborator"),admin=user(owner,role:"owner",admin:true)
        let access=ApprovalDirectory(admin:false,role:"moderator",permissions:[.deleteUsers,.addUsers],items:[])
        XCTAssertTrue(ManagedUserAction.delete(other).permitted(by:access,me:moderator))
        XCTAssertFalse(ManagedUserAction.delete(mod).permitted(by:access,me:moderator))
        XCTAssertFalse(ManagedUserAction.delete(admin).permitted(by:access,me:moderator))
        XCTAssertFalse(ManagedUserAction.suspend(other).permitted(by:access,me:moderator))
        let full=ApprovalDirectory(admin:true,role:"owner",permissions:[],items:[])
        let action=ManagedUserAction.permissions(mod,moderator:false,[.approve,.deleteTracks])
        XCTAssertTrue(action.permitted(by:full,me:owner))
        let request=try action.request()
        XCTAssertEqual(request.body["permissions"].array,[])
        XCTAssertEqual(request.body["role"].string,"collaborator")
        XCTAssertThrowsError(try ManagedUserAction.password(other,"short").request())
    }
}
