import XCTest
@testable import NoiseCore
final class DNAReportTests:XCTestCase {
    func testDecisionSignals() throws {
        let song = Track(id:"a",title:"Luna",artist:"Noche",duration:20)
        let data:JSONValue = .object(["favorites":.array([.string("a"),.string("a")]),"rows":.array([
            .object(["id":.string("a"),"completed":.number(2),"skipped":.number(1)])])])
        let report = try DNAReport(data,catalog:[song])
        XCTAssertEqual(report.tracks.first?.evidence,8)
        XCTAssertEqual(report.tracks.first?.counts["favorite"],1)
        XCTAssertEqual(report.tracks.first?.counts["completed"],2)
        XCTAssertThrowsError(try DNAReport(.null,catalog:[]))
    }
}
