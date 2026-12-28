import Foundation
import XCTest
import NoiseCore
@testable import NoiseMac

final class ListeningStatsPresentationTests:XCTestCase{
    private func row(seconds:Double)->ListeningStat{
        var row=ListeningStat(device:"fixture",day:ListeningDay.key(Date()),track:Track(id:"fixture",title:"Fixture",artist:"Artist",duration:240))
        row.seconds=seconds
        return row
    }
    @MainActor
    func testBusyJournalPublishesFirstAndLatestSnapshots()async throws{
        let presentation=ListeningStatsPresentation()
        presentation.request(account:"A",rows:[row(seconds:100)])
        // All these updates arrive before the first worker can install its
        // result. They must not cancel or starve the first calculation.
        for seconds in 101...300 {
            presentation.request(account:"A",rows:[row(seconds:Double(seconds))])
        }
        for _ in 0..<200{
            if presentation.snapshot?.summaries[.today]?.seconds==300{break}
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertEqual(presentation.snapshot?.summaries[.today]?.seconds,300)
        XCTAssertEqual(presentation.snapshot?.summaries.count,4)
        XCTAssertEqual(presentation.snapshot?.wrapped.seconds,300)
        XCTAssertFalse(presentation.snapshot?.weeks.isEmpty ?? true)
        presentation.stop()
    }
    @MainActor
    func testAccountSwitchAndStopDiscardOldResults()async throws{
        let presentation=ListeningStatsPresentation()
        presentation.request(account:"A",rows:[row(seconds:100)])
        presentation.stop()
        presentation.request(account:"B",rows:[])
        for _ in 0..<200{
            if let result=presentation.snapshot{
                XCTAssertEqual(result.account,"B")
                break
            }
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertEqual(presentation.snapshot?.account,"B")
        XCTAssertEqual(presentation.snapshot?.summaries[.week]?.seconds,0)
        presentation.stop()
        XCTAssertNil(presentation.snapshot)
    }
}
