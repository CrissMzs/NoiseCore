import AVFoundation
import Foundation

public struct WaveformBin: Equatable, Sendable {
    public var peak: Float
    public var rms: Float
    public var low: Float
}
/// Decode representative short windows. Memory is bounded independently of
/// source duration; no simulated waveform is shown if a file is unavailable.
public enum AudioWaveform {
    /// A bounded, reusable overview. Moving a transition samples this in
    /// memory instead of reopening or seeking through the compressed file.
    public struct Envelope: Sendable {
        public let duration:Double
        public let bins:[WaveformBin]
        public func slice(start:Double,length:Double,count:Int=180)->[WaveformBin] {
            guard duration>0,!bins.isEmpty,start.isFinite,length.isFinite,length>0,(1...512).contains(count) else{return []}
            return (0..<count).map{ i in
                let t=start+length*(Double(i)+0.5)/Double(count)
                let index=Int(min(Double(bins.count-1),max(0,t/duration*Double(bins.count))))
                return bins[index]
            }
        }
    }
    public static func envelope(_ url:URL) throws -> Envelope {
        guard url.isFileURL else{throw NoiseError.invalidFile}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        let rate=file.processingFormat.sampleRate
        guard file.length>0,rate.isFinite,rate>0,file.processingFormat.channelCount>0,
              let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:16384) else{throw NoiseError.invalidFile}
        let duration=Double(file.length)/rate
        let n=Int(min(24000,max(1,ceil(duration*45))))
        var peaks=[Float](repeating:0,count:n),squares=peaks,lows=peaks
        var counts=[Int](repeating:0,count:n)
        var offset:Int64=0,previous:Float=0
        let step=max(1,Int(rate/12000))
        while offset<file.length {
            try Task.checkCancellation()
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(Int64(buffer.frameCapacity),file.length-offset)))
            guard let channels=buffer.floatChannelData,buffer.frameLength>0 else{break}
            let other=channels[min(1,Int(buffer.format.channelCount)-1)]
            for j in stride(from:0,to:Int(buffer.frameLength),by:step) {
                let index=min(n-1,Int(Double(offset+Int64(j))/Double(file.length)*Double(n)))
                let sample=(channels[0][j]+other[j])*0.5
                peaks[index]=max(peaks[index],abs(sample));squares[index]+=sample*sample
                previous+=(sample-previous)*0.08;lows[index]+=previous*previous;counts[index]+=1
            }
            offset+=Int64(buffer.frameLength)
        }
        return Envelope(duration:duration,bins:(0..<n).map{ i in
            WaveformBin(peak:peaks[i],rms:sqrt(squares[i]/Float(max(1,counts[i]))),low:sqrt(lows[i]/Float(max(1,counts[i]))))
        })
    }
    public static func read(_ url: URL, count: Int = 110, start:Double=0, length:Double?=nil) throws -> [WaveformBin] {
        guard url.isFileURL,(1...512).contains(count),start.isFinite,length?.isFinite != false else{throw NoiseError.invalidFile}
        let file=try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
        guard file.length>0, file.processingFormat.channelCount>0 else{throw NoiseError.invalidFile}
        let capacity:AVAudioFrameCount=2048
        guard let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:capacity) else{throw NoiseError.invalidFile}
        let rate=file.processingFormat.sampleRate
        let lower=Int64(max(0,min(Double(file.length-1),start.isFinite ? start*rate:0)))
        let upper=Int64(max(Double(lower+1),min(Double(file.length),length.map{Double(lower)+max(0,$0)*rate} ?? Double(file.length))))
        let range=upper-lower
        var result:[WaveformBin]=[]
        for i in 0..<count {
            try Task.checkCancellation()
            let first=lower+range*Int64(i)/Int64(count)
            let end=lower+range*Int64(i+1)/Int64(count)
            let span=max(1,end-first), n=AVAudioFrameCount(min(Int64(capacity),span))
            file.framePosition=min(file.length-1,first+max(0,(span-Int64(n))/2))
            try file.read(into:buffer,frameCount:n)
            guard let channels=buffer.floatChannelData else{throw NoiseError.invalidFile}
            var peak:Float=0, rms:Float=0, low:Float=0, previous:Float=0
            let actual=Int(buffer.frameLength), ch=Int(buffer.format.channelCount)
            for j in 0..<actual {
                let sample=(channels[0][j]+channels[min(1,ch-1)][j])*0.5
                peak=max(peak,abs(sample));rms+=sample*sample
                previous+=(sample-previous)*0.08;low+=previous*previous
            }
            result.append(WaveformBin(peak:peak,rms:sqrt(rms/Float(max(1,actual))),low:sqrt(low/Float(max(1,actual)))))
        }
        return result
    }
}
