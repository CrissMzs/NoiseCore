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
