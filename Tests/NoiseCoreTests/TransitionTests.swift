import XCTest
import AVFoundation
@testable import NoiseCore

final class TransitionTests: XCTestCase {
    func testResizeKeepsAbsoluteMarksAndAutomation() throws {
        let original = MixPlan(.object([
            "duration": .number(6), "outOffset": .number(20), "inOffset": .number(34),
            "outVolume": .array([.object(["t": .number(0.5),"v": .number(0.7)])])
        ]))
        let next = try original.resized(to: 9, outDuration: 180, inDuration: 180)
        XCTAssertEqual(next.window(outDuration: 180, inDuration: 180).outStart, 154, accuracy: 1e-5)
        XCTAssertEqual(next.window(outDuration: 180, inDuration: 180).inStart, 34, accuracy: 1e-5)
        XCTAssertEqual(next.outVolume[1].t*next.duration, 3, accuracy: 1e-5)
        XCTAssertThrowsError(try original.resized(to: 2, outDuration: 180, inDuration: 180))
    }
    func testIncomingPositionContinuousAcrossHandoff() throws {
        let plan = MixPlan(.object(["duration": .number(5),"inOffset": .number(34),"inRate": .number(1.15)]))
        let render = try TransitionFrames(plan: plan, outDuration: 180, inDuration: 180, sampleRate: 48000)
        let before = try XCTUnwrap(render.at(render.boundaryFrame-1).incomingPosition)
        let after = try XCTUnwrap(render.at(render.boundaryFrame).incomingPosition)
        XCTAssertEqual(after-before, 1.15/48000, accuracy: 1e-8)
        XCTAssertEqual(render.incomingContinuation, 41.9, accuracy: 1e-5)
    }
    func testNegativeIncomingDelayDoesNotSeekOrStartEarly() throws {
        let plan = MixPlan(.object(["duration": .number(5),"inOffset": .number(-1)]))
        let render = try TransitionFrames(plan: plan, outDuration: 180, inDuration: 180, sampleRate: 48000)
        XCTAssertNil(render.at(47999).incomingPosition)
        XCTAssertEqual(render.at(48000).incomingPosition, 0)
    }
    func testNativePCMPreparation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        func write(_ name: String, value: Float) throws -> URL {
            let path = directory.appendingPathComponent(name).appendingPathExtension("caf")
            let file = try AVAudioFile(forWriting: path, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 144000))
            pcm.frameLength = pcm.frameCapacity
            for i in 0..<Int(pcm.frameLength) { pcm.floatChannelData![0][i] = value }
            try file.write(from: pcm)
            return path
        }
        let a = try write("a", value: 0.5), b = try write("b", value: 0.25)
        let rendered = try PCMTransitionRenderer.prepare(outgoing: a, incoming: b, plan: MixPlan(.object(["duration": .number(1)])))
        XCTAssertEqual(rendered.audio.format.channelCount, 2)
        XCTAssertEqual(rendered.boundaryFrame, 48000)
        XCTAssertEqual(rendered.audio.floatChannelData![0][0], 0.5, accuracy: 0.001)
        XCTAssertEqual(rendered.audio.floatChannelData![0][24000], 0.375, accuracy: 0.001)
    }
}
