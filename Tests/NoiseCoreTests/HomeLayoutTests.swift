import XCTest
@testable import NoiseCore

final class HomeLayoutTests: XCTestCase {
    func testOrderAndVisibility() {
        var layout = HomeLayout(order:["added","added","unknown"],hidden:["library","unknown"])
        XCTAssertEqual(layout.order.count,7)
        XCTAssertEqual(layout.visible.count,6)
        layout.move("added",by:1)
        XCTAssertEqual(layout.visible[1],"added")
    }
    func testForgottenExcludesRecentAndMissing() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = try XCTUnwrap(formatter.date(from:"2026-12-21"))
        func row(_ id:String,_ day:String) throws -> ListeningStat {
            try XCTUnwrap(ListeningStat(raw:.object(["id":.string(id),"day":.string(day),"device":.string("test"),"seconds":.number(30)])))
        }
        let stats = try [row("a","2026-11-21"),row("b","2026-10-01"),row("b","2026-11-22"),row("c","2026-09-01")]
        let picks = HomePicks(ids:["a","b"],rows:stats,today:today,scope:"test")
        XCTAssertEqual(picks.forgotten,"a")
        XCTAssertNotEqual(picks.feature,"c")
    }
}
