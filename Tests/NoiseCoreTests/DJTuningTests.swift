import XCTest
@testable import NoiseCore
final class DJTuningTests:XCTestCase {
    func testCommentaryTiming(){
        let now=Date(),entry=UUID()
        var notes=DJCommentary(now:now)
        XCTAssertFalse(notes.observe(entry:entry,position:11,now:now){"early"})
        XCTAssertFalse(notes.observe(entry:entry,position:12,now:now){"first"})
        XCTAssertFalse(notes.observe(entry:entry,position:30,now:now){"repeat"})
        XCTAssertFalse(notes.observe(entry:UUID(),position:12,now:now.addingTimeInterval(120)){"second"})
        XCTAssertTrue(notes.observe(entry:UUID(),position:12,now:now.addingTimeInterval(121)){"third"})
        XCTAssertEqual(notes.notes,["third"])
    }
    func testTuning(){
        var tuning=DJTuning();tuning.variety=120;tuning.discovery = -1;tuning.nodeFreedom = .nan
        XCTAssertEqual(tuning.normalized.variety,100)
        XCTAssertEqual(tuning.normalized.discovery,0)
        XCTAssertEqual(tuning.normalized.nodeFreedom,65)
    }
}
