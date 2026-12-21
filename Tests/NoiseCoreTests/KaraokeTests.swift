import XCTest
@testable import NoiseCore

final class KaraokeTests:XCTestCase {
    func testQueueResumesWithoutPersistingPaths() throws {
        var queue=KaraokeQueue()
        for i in 0...30 {
            let track=Track(id:String(i),title:"Test",artist:"A",duration:150,localPath:"/private/audio.mp3")
            XCTAssertEqual(queue.add(track),i<30)
            XCTAssertFalse(queue.add(track))
        }
        queue.mark("0",failed:true)
        queue.paused=true
        let data=try JSONEncoder().encode(queue)
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("private"))
        var restored=try JSONDecoder().decode(KaraokeQueue.self,from:data)
        XCTAssertNil(restored.next)
        restored.paused=false
        XCTAssertEqual(restored.next?.id,"1")
        restored.mark("0",failed:false)
        XCTAssertEqual(restored.next?.id,"0")
    }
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
