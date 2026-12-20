import Foundation
import XCTest
@testable import NoiseCore
final class AudioNormalizerTests:XCTestCase{
    func testTargetAndSmoothing(){
        var n=AudioNormalizer()
        n.measure(rms:0.252,peak:0.5)
        XCTAssertEqual(n.target,0.5,accuracy:0.00001)
        n.advance(seconds:0.25)
        XCTAssertEqual(n.gain,0.5+0.5*exp(-1),accuracy:0.00001)
        n.measure(rms:0.126,peak:0.95)
        XCTAssertEqual(n.energy,0.252*0.85+0.126*0.15,accuracy:0.00001)
        let old=n.target;n.measure(rms:0.001,peak:0.01)
        XCTAssertEqual(n.target,old)
    }
    func testBoundsAndReset(){
        var n=AudioNormalizer()
        n.measure(rms:0.02,peak:0.05);XCTAssertEqual(n.target,1.41)
        n.reset();n.measure(rms:0.8,peak:1);XCTAssertEqual(n.target,0.25)
        n.reset();n.measure(rms:0.02,peak:0.99);XCTAssertEqual(n.target,0.89/0.99,accuracy:0.00001)
        n.advance(seconds:100);XCTAssertEqual(n.gain,n.target,accuracy:0.00001)
        n.reset();XCTAssertEqual(n.gain,1);XCTAssertEqual(n.energy,0)
    }
    func testOldPreferencesDecodeWithoutReset(){
        let old=Data(#"{"crossfade":5,"gapless":true}"#.utf8)
        var p=try! JSONDecoder().decode(NativeAudioPreferences.self,from:old)
        XCTAssertFalse(p.normalization);XCTAssertTrue(p.gapless);XCTAssertEqual(p.crossfade,5)
        p.normalization=true
        XCTAssertEqual(try JSONDecoder().decode(NativeAudioPreferences.self,from:JSONEncoder().encode(p)),p)
    }
}
