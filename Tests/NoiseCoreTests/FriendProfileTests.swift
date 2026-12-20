import XCTest
@testable import NoiseCore
final class FriendProfileTests:XCTestCase{
    func testCodeNormalizationRejectsWrongPrefixAndLength(){
        XCTAssertEqual(FriendCode.normalize(" snrf-0123 4567-abcd ef12 "),"SNRF01234567ABCDEF12")
        XCTAssertNil(FriendCode.normalize("SNRF0123"))
        XCTAssertNil(FriendCode.normalize("SNRF01234567ABCDEFGH"))
        XCTAssertNil(FriendCode.normalize(String(repeating:"A",count:1000)))
    }
    func testAvatarRequiresMatchingContentReferenceAndName()throws{
        let bytes=Data([0xff,0xd8,0xff,0xd9])
        let inline=try XCTUnwrap(PersonalCover.inline(bytes)),ref=PersonalCover.reference(bytes)
        let edit=try FriendProfileEdit(name:"  Nombre  ",avatar:inline)
        XCTAssertEqual(try edit.body(reference:ref)["p_name"].string,"Nombre")
        XCTAssertEqual(try edit.body(reference:ref)["p_avatar"].string,ref)
        XCTAssertThrowsError(try edit.body(reference:nil))
        XCTAssertThrowsError(try edit.body(reference:PersonalCover.reference(Data([1]))))
        XCTAssertThrowsError(try FriendProfileEdit(name:" ",avatar:nil))
        XCTAssertThrowsError(try FriendProfileEdit(name:String(repeating:"x",count:61),avatar:nil))
        XCTAssertThrowsError(try FriendProfileEdit(name:"X",avatar:"https://other.example"))
        XCTAssertEqual(try FriendProfileEdit(name:"X",avatar:nil).body(reference:nil)["p_avatar"],.null)
    }
    func testFriendshipSignalsCannotInvalidateUnrelatedAccount(){
        let uid=UUID().uuidString,peer=UUID().uuidString,other=UUID().uuidString
        let signal:JSONValue = .object(["payload":.object(["data":.object(["schema":.string("public"),"table":.string("noise_social_friendships"),"type":.string("UPDATE"),"record":.object(["user_a":.string(uid),"user_b":.string(peer)])])])])
        XCTAssertEqual(PhoenixInbox.profileSignal(signal,uid:uid),uid)
        XCTAssertEqual(PhoenixInbox.profileSignal(signal,uid:peer),peer)
        XCTAssertNil(PhoenixInbox.profileSignal(signal,uid:other))
    }
}
