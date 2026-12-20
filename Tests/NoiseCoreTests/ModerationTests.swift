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
