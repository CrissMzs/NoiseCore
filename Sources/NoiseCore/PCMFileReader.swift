import Foundation
import AVFoundation

/// Ownership of the buffer is handed from the decode actor to the scheduler.
/// After creation its samples and frameLength are immutable.
public struct PCMBlock: @unchecked Sendable {
    public let buffer: AVAudioPCMBuffer
    public var frames: Int {Int(buffer.frameLength)}
    public init(_ buffer: AVAudioPCMBuffer){self.buffer=buffer}
}

/// Bounded, sample-addressed decoder for local PCM/MP3/AAC/FLAC supported by
/// AVAudioFile. The output format is fixed stereo float; each request reads
/// only its source interval (plus an interpolation sample).
public actor PCMFileReader {
    public nonisolated let sampleRate:Double
    public nonisolated let duration:Double
    private let file:AVAudioFile
    public init(url:URL) throws {
        guard url.isFileURL else{throw NoiseError.invalidFile}
        file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        sampleRate=file.processingFormat.sampleRate
        guard (8000...192000).contains(sampleRate),(1...2).contains(file.processingFormat.channelCount),file.length>0 else{throw NoiseError.invalidFile}
        duration=Double(file.length)/sampleRate
    }
    public func read(at seconds:Double,maxFrames:Int,outputRate:Double=48000) throws -> PCMBlock? {
        try Task.checkCancellation()
        guard seconds.isFinite,seconds>=0,maxFrames>0,maxFrames<=65536,(8000...192000).contains(outputRate) else{throw NoiseError.invalidFile}
        if seconds>=duration{return nil}
        let remaining=(duration-seconds)*outputRate
        let frames=min(maxFrames,max(0,Int(min(Double(maxFrames),remaining.rounded(.up)))))
        guard frames>0,let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:outputRate,channels:2,interleaved:false),
              let output=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames)),
              let out=output.floatChannelData else{throw NoiseError.invalidFile}
        let start=seconds*sampleRate, step=sampleRate/outputRate
        let first=Int64(start.rounded(.down)), end=min(file.length, Int64((start+Double(frames-1)*step).rounded(.down))+2)
        let n=end-first
        guard n>0,n<=Int64(UInt32.max),let input=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(n)) else{throw NoiseError.invalidFile}
        file.framePosition=first;try file.read(into:input,frameCount:AVAudioFrameCount(n))
        guard input.frameLength>0,let samples=input.floatChannelData else{throw NoiseError.invalidFile}
        let channels=Int(file.processingFormat.channelCount),maxIndex=Int(input.frameLength)-1
        for i in 0..<frames {
            let source=min(Double(maxIndex),max(0,start-Double(first)+Double(i)*step))
            let j=Int(source),k=min(maxIndex,j+1),t=Float(source-Double(j))
            for channel in 0..<2 {
                let data=samples[min(channel,channels-1)]
                out[channel][i]=data[j]*(1-t)+data[k]*t
            }
        }
        output.frameLength=AVAudioFrameCount(frames)
        return PCMBlock(output)
    }
}
/// A render timeline, not the wall clock, controls what song is presented.
/// Source positions use the same map as the PCM renderer during a handoff.
public struct PCMClockSpan: Sendable {
    public struct Position:Equatable,Sendable {
        public var index:Int
        public var segment:UUID
        public var seconds:Double
        public var duration:Double
        public var rate:Double
        public var incomingIndex:Int?
        public var coverProgress:Double = 0
        public init(index:Int,segment:UUID,seconds:Double,duration:Double,rate:Double=1){self.index=index;self.segment=segment;self.seconds=seconds;self.duration=duration;self.rate=rate}
    }
    public enum Mapping:Sendable {
        case straight(index:Int,segment:UUID,start:Double,duration:Double)
        case transition(outgoing:Int,outgoingSegment:UUID,incoming:Int,incomingSegment:UUID,frames:TransitionFrames)
    }
    public let first:Int64
    public let count:Int
    public let sampleRate:Double
    public let mapping:Mapping
    public init(first:Int64,count:Int,sampleRate:Double,mapping:Mapping){self.first=first;self.count=count;self.sampleRate=sampleRate;self.mapping=mapping}
    public var end:Int64{first+Int64(count)}
    public func position(at outputFrame:Int64)->Position {
        let relative=Int(max(0,min(Int64(count),outputFrame-first))),elapsed=Double(relative)/sampleRate
        switch mapping {
        case let .straight(index,segment,start,duration):
            return Position(index:index,segment:segment,seconds:min(duration,start+elapsed),duration:duration)
        case let .transition(outgoing,outgoingSegment,incoming,incomingSegment,frames):
            if relative<frames.boundaryFrame {
                var current = Position(index:outgoing,segment:outgoingSegment,seconds:min(frames.outDuration,frames.window.outStart+elapsed*frames.plan.outRate),duration:frames.outDuration,rate:frames.plan.outRate)
                current.incomingIndex = incoming
                current.coverProgress = Double(relative) / Double(max(1,frames.boundaryFrame))
                return current
            }
            let source=frames.window.inStart+MixPlan.sourceElapsed(rate:frames.plan.inRate,hold:max(0,frames.window.duration-frames.window.inDelay),recovery:frames.recovery,elapsed:max(0,elapsed-frames.window.inDelay))
            let recoveryProgress=frames.recovery>0 ? MixPlan.clamp((elapsed-frames.window.duration)/frames.recovery,0,1):1
            let rate=frames.plan.inRate+(1-frames.plan.inRate)*recoveryProgress
            return Position(index:incoming,segment:incomingSegment,seconds:min(frames.inDuration,source),duration:frames.inDuration,rate:rate)
        }
    }
}

/// Reads both sources at the same transport position. If the derived file is
/// absent, corrupt or short, the original block remains available.
public actor VocalMixer {
    private var current:URL?
    private var reader:PCMFileReader?
    private var lastDry:Float = 1
    public init() {}
    public func block(_ original: PCMBlock, backing:URL?, voice:Double, at seconds:Double, rate:Double) async -> PCMBlock {
        guard let backing else { current=nil; reader=nil; lastDry=1; return original }
        if current != backing {
            current = backing
            reader = try? PCMFileReader(url:backing)
            lastDry = 1
        }
        guard let reader, let instrumental = try? await reader.read(at:seconds,maxFrames:original.frames,outputRate:rate),
              let music = instrumental.buffer.floatChannelData, let dry = original.buffer.floatChannelData else { return original }
        let level = Float(min(1,max(0,voice)))
        let ramp = max(1,Int(rate*0.015))
        for i in 0..<min(original.frames,instrumental.frames) {
            let t = min(1,Float(i+1)/Float(ramp))
            let amount = lastDry+(level-lastDry)*t
            for channel in 0..<2 { dry[channel][i] = amount*dry[channel][i] + (1-amount)*music[channel][i] }
        }
        lastDry = level
        return original
    }
}
