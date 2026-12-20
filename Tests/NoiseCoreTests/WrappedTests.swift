import XCTest
@testable import NoiseCore
final class WrappedTests:XCTestCase{
    private var calendar:Calendar{var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!;return c}
    private func date(_ day:Int)->Date{calendar.date(from:DateComponents(year:2026,month:12,day:day,hour:12))!}
    private func row(_ id:String,_ day:String,_ seconds:Double,_ plays:Int,_ loop:Int=0)->ListeningStat{
        let track=Track(id:id,title:id,artist:id, duration:180)
        var x=ListeningStat(device:"test",day:day,track:track);x.seconds=seconds;x.plays=plays;x.loopMax=loop;return x
    }
    func testMonthlyOrderingStreakAndCapsule(){
        let rows=[row("A","2026-12-24",900,1),row("B","2026-12-25",90,5,4),row("A","2026-12-26",200,1),row("outside","2026-11-30",99999,9),row("future","2026-12-31",99999,9)]
        let data=WrappedSummary(rows:rows,now:date(26),calendar:calendar)
        XCTAssertTrue(data.available);XCTAssertEqual(data.capsuleName,"Nøise Capsule Dic. 2026")
        XCTAssertEqual(data.seconds,1190);XCTAssertEqual(data.capsule.first?.id,"A");XCTAssertEqual(data.topSongs.first?.id,"B")
        XCTAssertEqual(data.obsession?.id,"A");XCTAssertEqual(data.longest,3);XCTAssertEqual(data.current,3);XCTAssertEqual(data.loop?.plays,4)
        XCTAssertEqual(data.personality.name,"Incondicional")
        XCTAssertFalse(WrappedSummary(rows:rows,now:date(12),calendar:calendar).available)
    }
    func testHeatmapUsesMonthlyPeakAndAlignment(){
        let rows=[row("A","2026-11-30",200,1),row("B","2026-12-01",25,1),row("C","2026-12-02",100,1)]
        let days=WrappedSummary.heatmap(rows:rows,now:date(2),calendar:calendar,length:3)
        XCTAssertEqual(days.map(\.level),[4,1,4])
        let weeks=WrappedSummary.heatmapCalendar(rows:rows,now:date(2),calendar:calendar,length:3)
        XCTAssertEqual(weeks.count,1);XCTAssertEqual(weeks[0][0]?.id,"2026-11-30");XCTAssertNil(weeks[0][3])
    }
    func testCapsuleSavesOnlyExplicitOperationAndDeduplicates(){
        var lib=LibrarySnapshot()
        XCTAssertTrue(lib.playlists.isEmpty)
        let op=LibraryOperation(.createCapsule,target:"id",text:"Nøise Capsule Dic. 2026",trackIDs:["a","a","b"])
        lib.apply(op);lib.apply(op)
        XCTAssertEqual(lib.playlists.count,1);XCTAssertEqual(lib.playlists.first?.trackIDs,["a","b"]);XCTAssertEqual(lib.playlists.first?.isPublic,false)
    }
}
