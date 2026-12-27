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
        XCTAssertEqual(data.seconds,1190);XCTAssertEqual(data.capsule.first?.id,"B");XCTAssertEqual(data.topSongs.first?.id,"B")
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

extension WrappedTests{
    func testAnnualPreviewAndRelease(){
        let cal=AnnualWindow.calendar
        let preview=cal.date(from:DateComponents(year:2026,month:12,day:26,hour:12))!
        XCTAssertFalse(AnnualWindow.visible(preview))
        XCTAssertTrue(AnnualWindow.visible(preview,preview:true))
        let w=AnnualWindow(now:preview,forcePreview:true)
        XCTAssertEqual(w.year,2027);XCTAssertEqual(w.start,"2026-12-01");XCTAssertEqual(w.through,"2026-12-26")
        let next=cal.date(from:DateComponents(year:2027,month:12,day:1,hour:12))!
        XCTAssertTrue(AnnualWindow.visible(next))
        let result=AnnualWrapped(rows:[row("old","2026-11-30",90,2),row("a","2026-12-01",60,1),row("b","2027-11-30",90,2),row("future","2027-12-01",999,9)],now:next)
        XCTAssertEqual(result.recap.seconds,150);XCTAssertEqual(result.recap.capsule.first?.id,"b");XCTAssertEqual(result.months.count,12)
    }
    func testRetentionKeepsNextCycleAndJanFirst(){
        let cal=AnnualWindow.calendar
        let first=cal.date(from:DateComponents(year:2028,month:1,day:1,hour:12))!
        let second=cal.date(from:DateComponents(year:2028,month:1,day:2,hour:12))!
        XCTAssertEqual(AnnualWindow.cutoff(first),"2026-12-01")
        XCTAssertEqual(AnnualWindow.cutoff(second),"2027-12-01")
        var journal=ListeningJournal();journal.rows=[row("past","2027-11-30",1,1),row("new","2027-12-01",1,1)]
        journal.retainCurrentCycles(now:second);XCTAssertEqual(journal.rows.map(\.id),["new"])
    }
    func testMonthlyOpensSevenDaysBeforeMonthEnd(){
        XCTAssertTrue(WrappedSummary(rows:[],now:date(24),calendar:calendar).available)
        XCTAssertFalse(WrappedSummary(rows:[],now:date(23),calendar:calendar).available)
    }
}
