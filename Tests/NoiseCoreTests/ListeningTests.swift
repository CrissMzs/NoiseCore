import XCTest
@testable import NoiseCore
final class ListeningTests:XCTestCase {
    let track=Track(id:"a",title:"Song",artist:"Artist",duration:100,sources:["128":"r2:a"])
    let date=Date(timeIntervalSince1970:1720000000)
    func testCoverageNotSeekOrPause() {
        var t=ListeningTracker(),events:[ListeningDelta]=[]
        let id=UUID()
        events+=t.sample(track:track,entry:id,position:0,duration:100,local:true,clock:1,date:date)
        for i in 1...10{events+=t.sample(track:track,entry:id,position:Double(i),duration:100,local:true,clock:1+Double(i),date:date)}
        events+=t.boundary(.seek,at:date)
        events+=t.sample(track:track,entry:id,position:99,duration:100,local:true,clock:12,date:date)
        events+=t.sample(track:track,entry:id,position:100,duration:100,local:true,clock:13,date:date)
        events+=t.boundary(.switchTrack,at:date)
        XCTAssertEqual(events.reduce(0){$0+$1.seconds},11,accuracy:0.001)
        XCTAssertEqual(events.compactMap(\.decision),[.skipped])
        XCTAssertEqual(events.reduce(0){$0+$1.plays},0)
    }
    func testCompleteAndLoopCount() {
        var t=ListeningTracker(),events:[ListeningDelta]=[]
        for _ in 0..<2{
            let id=UUID()
            for i in 0...100{events+=t.sample(track:track,entry:id,position:Double(i),duration:100,local:false,clock:Double(i)+1,date:date)}
            events+=t.boundary(.ended,at:date)
        }
        XCTAssertEqual(events.compactMap(\.decision),[.completed,.completed])
        XCTAssertEqual(events.reduce(0){$0+$1.plays},2)
        XCTAssertEqual(events.map(\.loopMax).max(),2)
    }
    func testCASDoesNotClearNewListenOrSendOtherDevice() {
        var journal=ListeningJournal()
        let d=ListeningDelta(track:track,day:"2026-12-17",seconds:5,local:true,plays:1,loopMax:1,decision:nil,entry:UUID(),at:date)
        journal.record(d);let sent=journal.patch
        journal.record(d);journal.acknowledge(sent:sent,version:"one")
        XCTAssertEqual(journal.patch.first?.seconds,10)
        let other=ListeningStat(device:"other-device",day:d.day,track:track)
        journal.integrate(snapshot:sent+[other],version:"two")
        XCTAssertEqual(journal.rows.count,2);XCTAssertEqual(journal.patch.count,1)
        XCTAssertEqual(journal.patch.first?.seconds,10)
        let sent2=journal.patch;journal.acknowledge(sent:sent2,version:"three")
        XCTAssertTrue(journal.dirty.isEmpty)
    }
    func testSessionsRevealAtTwentyLocalTime() {
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let start=calendar.date(from:.init(year:2026,month:12,day:17,hour:19,minute:50))!
        let day=ListeningDay.key(start,calendar:calendar)
        var sessions=ListeningSessions()
        let d=ListeningDelta(track:track,day:day,seconds:5,local:true,plays:1,loopMax:1,decision:nil,entry:UUID(),at:start)
        sessions.record(d)
        XCTAssertTrue(sessions.visible(now:start,calendar:calendar).isEmpty)
        XCTAssertEqual(sessions.visible(now:start.addingTimeInterval(600),calendar:calendar).first?.seconds,5)
    }
    func testGlobalStreakCrossesMonthAndDeduplicatesDevices(){
        var calendar=Calendar(identifier:.gregorian)
        calendar.timeZone=TimeZone(secondsFromGMT:0)!
        let now=calendar.date(from:.init(year:2026,month:12,day:2,hour:12))!
        func row(_ day:String,_ device:String="a",seconds:Double=20)->ListeningStat{
            var value=ListeningStat(device:device,day:day,track:track)
            value.seconds=seconds;return value
        }
        let rows=[row("2026-11-29"),row("2026-11-30"),row("2026-12-01"),row("2026-12-01","b"),row("2026-12-02",seconds:0),row("2026-12-03")]
        XCTAssertEqual(GlobalListeningStreak.current(rows,now:now,calendar:calendar),3)
        XCTAssertEqual(GlobalListeningStreak.current(rows,now:now.addingTimeInterval(86400*3),calendar:calendar),0)
        XCTAssertEqual(WrappedSummary.streakTier(2),"off")
        XCTAssertEqual(WrappedSummary.streakTier(3),"lit")
        XCTAssertEqual(WrappedSummary.streakTier(11),"strong")
        XCTAssertEqual(WrappedSummary.streakTier(51),"purple")
    }
}
