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
}
