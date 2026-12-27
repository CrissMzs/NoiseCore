import XCTest
import AVFoundation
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
    func testRejectsNonFiniteInference() throws {
        let input=Array(repeating:Array(repeating:Float(0.1),count:4096),count:2)
        XCTAssertThrowsError(try KaraokeDSP.separate(input){tensor in
            var output=tensor;output[0] = .nan;return output
        })
    }
    func testInvalidModelIsNotInstalled() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:url)}
        XCTAssertFalse(KaraokeEngine.modelAvailable(at:url))
        try Data([0,1,2]).write(to:url)
        XCTAssertFalse(KaraokeEngine.modelAvailable(at:url))
    }
    func testBackingMustMatchActualDuration() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let format=try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:44100,channels:2))
        func create(_ name:String,frames:Int)throws->URL{
            let url=folder.appendingPathComponent(name+".caf")
            let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)))
            buffer.frameLength=AVAudioFrameCount(frames)
            let channels=try XCTUnwrap(buffer.floatChannelData)
            for c in 0..<2{for i in 0..<frames{channels[c][i]=0}}
            let file=try AVAudioFile(forWriting:url,settings:format.settings);try file.write(from:buffer)
            return url
        }
        let source=try create("source",frames:22050),good=try create("good",frames:22050),short=try create("short",frames:4410)
        XCTAssertTrue(KaraokeEngine.validBacking(good,for:source))
        XCTAssertFalse(KaraokeEngine.validBacking(short,for:source))
        XCTAssertFalse(KaraokeEngine.validBacking(source,for:source))
    }
    /// Real ONNX and the pinned model, with an artificial test signal only.
    func testRuntimeModelSmoke() async throws {
        guard ProcessInfo.processInfo.environment["NOISE_K_SMOKE"]=="1" else{throw XCTSkip("Requires bundled ONNX runtime (optional integration test)")}
        XCTAssertTrue(KaraokeEngine.runtimeAvailable)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let model=folder.appendingPathComponent("model.onnx"),source=folder.appendingPathComponent("source.caf"),destination=folder.appendingPathComponent("out.caf")
        try await KaraokeEngine.install(to:model)
        XCTAssertTrue(KaraokeEngine.modelAvailable(at:model))
        let format=try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate:44100,channels:2))
        let count=8192
        let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)))
        buffer.frameLength=AVAudioFrameCount(count)
        let data=try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<count{let sample=Float(sin(Double(i)*2*Double.pi*440/44100))*0.05;data[0][i]=sample;data[1][i]=sample}
        do{let file=try AVAudioFile(forWriting:source,settings:format.settings);try file.write(from:buffer)}
        try await KaraokeEngine.render(source:source,model:model,destination:destination){_ in}
        let file=try AVAudioFile(forReading:destination,commonFormat:.pcmFormatFloat32,interleaved:false)
        XCTAssertEqual(file.length,Int64(count))
        let result=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(count)))
        try file.read(into:result)
        let samples=try XCTUnwrap(result.floatChannelData)
        for c in 0..<2{XCTAssertTrue(UnsafeBufferPointer(start:samples[c],count:count).allSatisfy{$0.isFinite})}
    }

}
