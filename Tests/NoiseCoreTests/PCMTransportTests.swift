import XCTest
import AVFoundation
@testable import NoiseCore
final class PCMTransportTests:XCTestCase {
    func testTransitionClockDoesNotRestartIncoming() throws {
        var p=MixPlan();p.inOffset=12;p.inRate=1.15;p.duration=7
        let frames=try TransitionFrames(plan:p,outDuration:90,inDuration:100,sampleRate:48000)
        let old=UUID(),new=UUID()
        let span=PCMClockSpan(first:1000,count:frames.frameCount,sampleRate:48000,mapping:.transition(outgoing:0,outgoingSegment:old,incoming:1,incomingSegment:new,frames:frames))
        let middle = span.position(at:1000+Int64(frames.boundaryFrame/2))
        XCTAssertEqual(middle.incomingIndex,1)
        XCTAssertEqual(middle.coverProgress,0.5,accuracy:0.0001)
        let elapsed=Double(frames.boundaryFrame/2)/48000
        XCTAssertEqual(try XCTUnwrap(middle.incomingSeconds),12+elapsed*1.15,accuracy:0.00001)
        XCTAssertEqual(middle.incomingRate,1.15,accuracy:0.00001)
        XCTAssertEqual(middle.transitionDuration,Double(frames.boundaryFrame)/48000,accuracy:0.00001)
        XCTAssertNil(span.position(at:1000+Int64(frames.boundaryFrame)).incomingIndex)
        XCTAssertEqual(span.position(at:999+Int64(frames.boundaryFrame)).segment,old)
        XCTAssertEqual(span.position(at:1000+Int64(frames.boundaryFrame)).segment,new)
        XCTAssertEqual(span.position(at:span.end).seconds,frames.incomingContinuation,accuracy:0.000001)
        let next=PCMClockSpan(first:span.end,count:1000,sampleRate:48000,mapping:.straight(index:1,segment:new,start:frames.incomingContinuation,duration:frames.inDuration))
        XCTAssertEqual(next.position(at:next.first).seconds,span.position(at:span.end).seconds,accuracy:0.000001)
    }
    func testIncomingLyricClockHonorsDelayedEntryAndHandoff()throws{
        var plan=MixPlan();plan.duration=8;plan.inOffset = -2;plan.inRate=1.2;plan.outRate=0.9
        let frames=try TransitionFrames(plan:plan,outDuration:60,inDuration:90,sampleRate:48000)
        let span=PCMClockSpan(first:0,count:frames.frameCount,sampleRate:48000,mapping:.transition(outgoing:0,outgoingSegment:UUID(),incoming:1,incomingSegment:UUID(),frames:frames))
        let before=span.position(at:48000)
        XCTAssertEqual(try XCTUnwrap(before.incomingSeconds),0,accuracy:0.00001)
        XCTAssertEqual(before.incomingDelayRemaining,1,accuracy:0.00001)
        let during=span.position(at:3*48000)
        XCTAssertEqual(try XCTUnwrap(during.incomingSeconds),1.2,accuracy:0.00001)
        XCTAssertEqual(during.incomingDelayRemaining,0)
        XCTAssertEqual(during.seconds,frames.window.outStart+3*0.9,accuracy:0.00001)
        let last=span.position(at:Int64(frames.boundaryFrame-1))
        let handoff=span.position(at:Int64(frames.boundaryFrame))
        XCTAssertEqual(try XCTUnwrap(last.incomingSeconds)+plan.inRate/48000,handoff.seconds,accuracy:0.0001)
        XCTAssertNil(handoff.incomingSeconds)
    }
    func testMixPresentationEdgesFollowAudioProgress(){
        let start=MixPresentationEdges(progress:0,duration:15)
        let middle=MixPresentationEdges(progress:0.5,duration:15)
        let end=MixPresentationEdges(progress:1,duration:15)
        XCTAssertEqual(start.enter,0);XCTAssertEqual(start.exit,0)
        XCTAssertEqual(middle.enter,1);XCTAssertEqual(middle.exit,0)
        XCTAssertEqual(end.enter,1);XCTAssertEqual(end.exit,1)
        XCTAssertEqual(MixPresentationEdges(progress:0.01,duration:15,motion:false),middle)
    }
    func testReaderChunkMatchesWholeRange() async throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".caf")
        defer{try? FileManager.default.removeItem(at:url)}
        let format=try XCTUnwrap(AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:44100,channels:1,interleaved:false))
        let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:22050))
        buffer.frameLength=22050
        for i in 0..<22050 {buffer.floatChannelData![0][i]=Float(sin(Double(i)*0.057)*0.5)}
        do{let file=try AVAudioFile(forWriting:url,settings:format.settings);try file.write(from:buffer)}
        let reader=try PCMFileReader(url:url)
        let allResult=try await reader.read(at:0.01,maxFrames:4800)
        let aResult=try await reader.read(at:0.01,maxFrames:2200)
        let bResult=try await reader.read(at:0.01+2200/48000.0,maxFrames:2600)
        let all=try XCTUnwrap(allResult),a=try XCTUnwrap(aResult),b=try XCTUnwrap(bResult)
        XCTAssertEqual(a.frames+b.frames,all.frames)
        for i in 0..<all.frames {
            let part=i<a.frames ? a.buffer.floatChannelData![0][i]:b.buffer.floatChannelData![0][i-a.frames]
            XCTAssertEqual(part,all.buffer.floatChannelData![1][i],accuracy:0.000002)
        }
        let end=try await reader.read(at:reader.duration,maxFrames:1000)
        XCTAssertNil(end)
    }
    func testEQPresetsAndBounds() {
        var eq=EqualizerState();eq.preset("Graves")
        XCTAssertTrue(eq.enabled);XCTAssertEqual(eq.bands.count,10)
        XCTAssertEqual(eq.bands[0].gain,5);XCTAssertEqual(eq.bands[9].type,.highshelf)
        eq.bands[0].gain=99;eq.bands[0].frequency=0;eq.master=12
        let p=eq.normalized();XCTAssertEqual(p.bands[0].gain,12);XCTAssertEqual(p.bands[0].frequency,20);XCTAssertEqual(p.master,6)
    }
    func testReusableWaveformOfSyntheticAudio() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".caf")
        defer{try? FileManager.default.removeItem(at:url)}
        let format=try XCTUnwrap(AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:8000,channels:1,interleaved:false))
        let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:16000))
        buffer.frameLength=16000
        for i in 0..<16000{buffer.floatChannelData![0][i]=i<8000 ? 0:0.5}
        do{let file=try AVAudioFile(forWriting:url,settings:format.settings);try file.write(from:buffer)}
        let envelope=try AudioWaveform.envelope(url)
        XCTAssertEqual(envelope.duration,2,accuracy:0.001)
        XCTAssertLessThanOrEqual(envelope.bins.count,24000)
        // The same cache supports many distinct marks without accessing disk.
        try FileManager.default.removeItem(at:url)
        let quiet=envelope.slice(start:0,length:0.8,count:180)
        let loud=envelope.slice(start:1.2,length:0.8,count:180)
        XCTAssertEqual(quiet.count,180);XCTAssertEqual(loud.count,180)
        XCTAssertTrue(quiet.allSatisfy{$0.peak==0})
        XCTAssertTrue(loud.allSatisfy{abs($0.peak-0.5)<0.01})
    }

    func testSequentialDecoderWindowRefillAndBackwardSeek()async throws{
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".caf")
        defer{try? FileManager.default.removeItem(at:url)}
        let rate=44100.0,count=100000
        let format=try XCTUnwrap(AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:rate,channels:1,interleaved:false))
        let buffer=try XCTUnwrap(AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)))
        buffer.frameLength=AVAudioFrameCount(count)
        for i in 0..<count{buffer.floatChannelData![0][i]=Float(sin(Double(i)*0.031)*0.4)}
        do{let file=try AVAudioFile(forWriting:url,settings:format.settings);try file.write(from:buffer)}
        let reader=try PCMFileReader(url:url)
        // Cross several decoder windows, then explicitly seek backwards.
        let starts=Array(stride(from:0,to:100000,by:8192))+[1000,37013,105000]
        for offset in starts{
            let result=try await reader.read(at:Double(offset)/48000,maxFrames:8192)
            let block=try XCTUnwrap(result)
            for i in stride(from:0,to:block.frames,by:31){
                let x=min(Double(count-1),Double(offset+i)*rate/48000)
                let j=Int(x),k=min(count-1,j+1),t=Float(x-Double(j))
                let expected=buffer.floatChannelData![0][j]*(1-t)+buffer.floatChannelData![0][k]*t
                XCTAssertEqual(block.buffer.floatChannelData![0][i],expected,accuracy:0.000002)
                XCTAssertEqual(block.buffer.floatChannelData![1][i],expected,accuracy:0.000002)
            }
        }
        let unity=try await reader.read(at:1000/rate,maxFrames:1024,outputRate:rate)
        let block=try XCTUnwrap(unity)
        for i in 0..<block.frames{XCTAssertEqual(block.buffer.floatChannelData![0][i],buffer.floatChannelData![0][1000+i],accuracy:0.000002)}
    }
}
