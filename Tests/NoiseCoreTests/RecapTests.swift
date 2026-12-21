import XCTest
@testable import NoiseCore
final class RecapTests:XCTestCase{
    func testOffsetNeverRepeatsPreviousSlot(){
        XCTAssertEqual(WrappedSummary.recapStart(duration:200,previous:0,random:0),1)
        XCTAssertEqual(WrappedSummary.recapStart(duration:200,previous:99,random:1),98)
        XCTAssertEqual(WrappedSummary.recapStart(duration:0,previous:nil),0)
        XCTAssertEqual(WrappedSummary.recapStart(duration:0.4,previous:0,random:0),0.1)
    }
}
