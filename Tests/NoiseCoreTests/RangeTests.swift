import XCTest
@testable import NoiseCore
final class RangeTests:XCTestCase {
    func testValidAndTruncatedChunks(){
        XCTAssertEqual(AudioRange("bytes 10-19/20",offset:10,bytes:10)?.total,20)
        XCTAssertNil(AudioRange("bytes 10-19/20",offset:10,bytes:9))
        XCTAssertNil(AudioRange("bytes 10-19/20",offset:9,bytes:10))
        XCTAssertNil(AudioRange("bytes 10-20/20",offset:10,bytes:11))
        XCTAssertNil(AudioRange("bytes 10-19/*",offset:10,bytes:10))
        XCTAssertNil(AudioRange("bytes */20",offset:10,bytes:10))
    }
}
