import XCTest
@testable import NoiseCore
final class MomentTests:XCTestCase{
    private var calendar:Calendar{var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!;return c}
    private func date(_ day:Int,_ hour:Int=8)->Date{calendar.date(from:DateComponents(year:2026,month:12,day:day,hour:hour))!}
    func testMomentRequiresThreeDaysAndFiveMinutes(){
        let root=Track(id:"a",title:"A",artist:"Artist",duration:180)
        let rows=(1...3).map{MomentRow(id:"a",day:"2026-12-0\($0)",slot:1,seconds:100)}
        let summary=MomentSelection(catalog:[root],daily:[],hourly:rows,now:date(4),calendar:calendar)
        XCTAssertTrue(summary.ready);XCTAssertEqual(summary.tracks.map(\.id),["a"])
        XCTAssertFalse(MomentSelection(catalog:[root],daily:[],hourly:Array(rows.prefix(2)),now:date(4),calendar:calendar).ready)
        XCTAssertFalse(MomentSelection(catalog:[root],daily:[],hourly:rows,now:date(4,22),calendar:calendar).ready)
    }
    func testCumulativeDeviceAckKeepsConcurrentCharge(){
        let root=Track(id:"a",title:"A",artist:"Artist",duration:180)
        var journal=MomentJournal()
        let d=ListeningDelta(track:root,day:"2026-12-03",seconds:12,local:true,plays:1,loopMax:0,decision:nil,entry:UUID(),at:date(3))
        journal.record(d,calendar:calendar);let sent=journal.patch
        journal.record(d,calendar:calendar)
        journal.acknowledge(sent:sent,others:[MomentRow(id:"a",day:"2026-12-03",slot:1,seconds:50)],now:date(3),calendar:calendar)
        XCTAssertEqual(journal.patch.first?.seconds,24);XCTAssertEqual(journal.rows.first?.seconds,74)
        journal.acknowledge(sent:journal.patch,others:[MomentRow(id:"a",day:"2026-12-03",slot:1,seconds:50)],now:date(3),calendar:calendar)
        XCTAssertTrue(journal.patch.isEmpty);XCTAssertEqual(journal.rows.first?.seconds,74)
    }
}
