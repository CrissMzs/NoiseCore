import XCTest
@testable import NoiseCore
final class ChatReferenceTests:XCTestCase {
    func testCompatibleReferences(){
        let id=UUID().uuidString.lowercased()
        XCTAssertEqual(ChatReference("t-"+id),.song(id))
        XCTAssertEqual(ChatReference("P-"+id),.profile(id))
        XCTAssertEqual(ChatReference("SNR-1234-5678-9ABC-DEFG")?.code,"SNR-1234-5678-9ABC-DEFG")
        XCTAssertNil(ChatReference("https://example.org/T-"+id))
        XCTAssertNil(ChatReference("T-local-1"))
        XCTAssertNil(ChatReference("123456789ABCDEFG"))
    }
}
