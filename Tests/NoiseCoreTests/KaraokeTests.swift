import XCTest
@testable import NoiseCore

final class KaraokeTests:XCTestCase {
    func testStereoRoundTripAndSilentPrediction() throws {
        let tone = (0..<8192).map { Float(sin(Double($0)*Double.pi/32)) }
        let stereo = [tone,tone.map { -$0 }]
        let silent = try KaraokeDSP.separate(stereo) { input in
            XCTAssertEqual(input.count,4*2048*256)
            return input
        }
        XCTAssertLessThan(silent.flatMap { $0 }.map { abs($0) }.max() ?? 1,0.001)
        let music = try KaraokeDSP.separate(stereo) { [Float](repeating:0,count:$0.count) }
        XCTAssertEqual(music,stereo)
    }
}
