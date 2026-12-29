import XCTest
@testable import NoiseCore
final class TelegramAuthorizationTests:XCTestCase {
    func testPhoneAndCodeTrimWhitespace(){
        XCTAssertEqual(TelegramAuthorizationPhase.phone.submission(" +521234567890 ")?.body["phone_number"],.string("+521234567890"))
        XCTAssertEqual(TelegramAuthorizationPhase.code.submission(" 12345 ")?.method,"checkAuthenticationCode")
    }
    func testPasswordIsNotTrimmedAndEmailCodeIsStructured(){
        XCTAssertEqual(TelegramAuthorizationPhase.password.submission(" pass ")?.body["password"],.string(" pass "))
        XCTAssertEqual(TelegramAuthorizationPhase.emailCode.submission(" 123456 ")?.body["code"],.object(["@type":.string("emailAddressAuthenticationCode"),"code":.string("123456")]))
    }
    func testCannotSubmitToReadyOrClosed(){
        for phase in [TelegramAuthorizationPhase.ready,.closed,.parameters,.registration,.otherDevice]{
            XCTAssertNil(phase.submission("secret"))
        }
        XCTAssertNil(TelegramAuthorizationPhase.code.submission(" "))
        XCTAssertNil(TelegramAuthorizationPhase.password.submission(String(repeating:"a",count:1025)))
    }
    func testBotUsernameRejectsLinksAndWhitespace(){
        XCTAssertEqual(TelegramValue.botUsername(" @SampleBot "),"samplebot")
        for invalid in ["https://t.me/SampleBot","name with space","@@SampleBot","a","bot/other","bötname"]{
            XCTAssertNil(TelegramValue.botUsername(invalid))
        }
    }
    func testBotIdentityRequiresMatchingPrivateChatBotAndUsername(){
        let chat:JSONValue = .object(["type":.object(["@type":.string("chatTypePrivate"),"user_id":.number(42)])])
        func user(_ id:Int,_ type:String,_ name:String)->JSONValue{
            .object(["id":.number(Double(id)),"type":.object(["@type":.string(type)]),"usernames":.object(["active_usernames":.array([.string(name)])])])
        }
        XCTAssertEqual(TelegramValue.verifiedBotID(chat:chat,user:user(42,"userTypeBot","SampleBot"),username:"@samplebot"),42)
        XCTAssertNil(TelegramValue.verifiedBotID(chat:chat,user:user(43,"userTypeBot","SampleBot"),username:"@samplebot"))
        XCTAssertNil(TelegramValue.verifiedBotID(chat:chat,user:user(42,"userTypeRegular","SampleBot"),username:"@samplebot"))
        XCTAssertNil(TelegramValue.verifiedBotID(chat:chat,user:user(42,"userTypeBot","DifferentBot"),username:"@samplebot"))
        XCTAssertNil(TelegramValue.verifiedBotID(chat:.object([:]),user:user(42,"userTypeBot","SampleBot"),username:"@samplebot"))
    }
}
