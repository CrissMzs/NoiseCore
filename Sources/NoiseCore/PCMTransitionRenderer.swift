import AVFoundation
import Foundation

/// Preparatory DSP for a future AVAudioEngine dual-deck transport.
/// Reads only the source ranges needed by one transition; generates stereo
/// float PCM with one shared output sample clock. Not wired to the current
/// AVPlayer UI until the file/stream handoff is verified on macOS.
public enum PCMTransitionRenderer {
    public struct Prepared {
        public let audio: AVAudioPCMBuffer
        public let boundaryFrame: AVAudioFramePosition
        public let outgoingStart: Double
        public let incomingContinuation: Double
    }

    public static func prepare(outgoing: URL, incoming: URL, plan: MixPlan,
                               sampleRate: Double = 48000) throws -> Prepared {
        let a = try AVAudioFile(forReading: outgoing, commonFormat: .pcmFormatFloat32, interleaved: false)
        let b = try AVAudioFile(forReading: incoming, commonFormat: .pcmFormatFloat32, interleaved: false)
        let aRate = a.processingFormat.sampleRate, bRate = b.processingFormat.sampleRate
        guard (8000...192000).contains(aRate), (8000...192000).contains(bRate),
              (1...2).contains(a.processingFormat.channelCount), (1...2).contains(b.processingFormat.channelCount) else { throw NoiseError.invalidFile }
        let mapping = try TransitionFrames(plan: plan, outDuration: Double(a.length)/aRate,
                                           inDuration: Double(b.length)/bRate, sampleRate: sampleRate)
        let aStart = mapping.window.outStart
        let aEnd = min(mapping.outDuration, aStart+(mapping.window.duration+TransitionFrames.deClick)*plan.outRate)
        let bStart = mapping.window.inStart
        let bEnd = min(mapping.inDuration,mapping.incomingContinuation)
        let aa = try read(a, start: aStart, end: aEnd)
        let bb = try read(b, start: bStart, end: bEnd)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(mapping.frameCount)),
              let channels = output.floatChannelData else { throw NoiseError.invalidFile }
        output.frameLength = AVAudioFrameCount(mapping.frameCount)
        var aFilters = [LowShelf(), LowShelf()], bFilters = [LowShelf(), LowShelf()]
        for i in 0..<mapping.frameCount {
            let state = mapping.at(i)
            for ch in 0..<2 {
                let rawA = state.outgoingPosition.map { aa.sample(at: $0, channel: ch) } ?? 0
                let rawB = state.incomingPosition.map { bb.sample(at: $0, channel: ch) } ?? 0
                let sampleA = aFilters[ch].process(rawA, gain: state.outgoingBass, rate: sampleRate)
                let sampleB = bFilters[ch].process(rawB, gain: state.incomingBass, rate: sampleRate)
                channels[ch][i] = sampleA*state.outgoingGain + sampleB*state.incomingGain
            }
        }
        return Prepared(audio: output, boundaryFrame: AVAudioFramePosition(mapping.boundaryFrame),
                        outgoingStart: aStart, incomingContinuation: mapping.incomingContinuation)
    }

    private struct Source {
        let buffer: AVAudioPCMBuffer
        let firstFrame: Int64
        func sample(at time: Double, channel: Int) -> Float {
            let frame = time*buffer.format.sampleRate-Double(firstFrame)
            guard frame >= 0, frame < Double(buffer.frameLength), let channels = buffer.floatChannelData else { return 0 }
            let sourceChannel = min(channel, Int(buffer.format.channelCount)-1)
            let i = Int(frame), j = min(i+1, Int(buffer.frameLength)-1), fraction = Float(frame-Double(i))
            return channels[sourceChannel][i]*(1-fraction)+channels[sourceChannel][j]*fraction
        }
    }
    private static func read(_ file: AVAudioFile, start: Double, end: Double) throws -> Source {
        let rate = file.processingFormat.sampleRate
        let first = max(0, Int64((start*rate).rounded(.down)))
        let last = min(file.length, Int64((end*rate).rounded(.up))+2)
        let count = max(1,last-first)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(count)) else { throw NoiseError.invalidFile }
        file.framePosition = min(first,file.length)
        try file.read(into: buffer, frameCount: AVAudioFrameCount(count))
        return Source(buffer: buffer, firstFrame: first)
    }
    /// RBJ low-shelf at the web engine's 160 Hz. Coefficients are interpolated
    /// by the per-sample curve; tiny dB changes reuse the previous coefficients.
    private struct LowShelf {
        var x1: Double = 0, x2: Double = 0, y1: Double = 0, y2: Double = 0
        var b0: Double = 1, b1: Double = 0, b2: Double = 0, a1: Double = 0, a2: Double = 0
        var lastGain: Double = .infinity
        mutating func process(_ input: Float, gain: Double, rate: Double) -> Float {
            if abs(gain-lastGain) >= 0.025 || (gain == 0 && lastGain != 0) {
                let a = pow(10,gain/40), w = 2*Double.pi*160/rate, c = cos(w), s = sin(w)
                let alpha = s/sqrt(2), k = 2*sqrt(a)*alpha
                let den = (a+1)+(a-1)*c+k
                b0 = a*((a+1)-(a-1)*c+k)/den
                b1 = 2*a*((a-1)-(a+1)*c)/den
                b2 = a*((a+1)-(a-1)*c-k)/den
                a1 = -2*((a-1)+(a+1)*c)/den
                a2 = ((a+1)+(a-1)*c-k)/den
                lastGain = gain
            }
            let x = Double(input), y = b0*x+b1*x1+b2*x2-a1*y1-a2*y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return Float(y.isFinite ? y : 0)
        }
    }
}
