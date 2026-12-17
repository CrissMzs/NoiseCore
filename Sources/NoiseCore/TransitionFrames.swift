import Foundation

/// A sample-indexed mapping from output clock to source positions. The
/// incoming lane is never restarted at handoff; its phase is a function of
/// the same frame counter throughout the rate-return envelope.
public struct TransitionFrames: Sendable {
    public struct Frame: Equatable, Sendable {
        public var outgoingPosition: Double?
        public var incomingPosition: Double?
        public var outgoingGain: Float
        public var incomingGain: Float
        public var outgoingBass: Double
        public var incomingBass: Double
    }
    public let plan: MixPlan
    public let window: MixPlan.Window
    public let sampleRate: Double
    public let outDuration: Double
    public let inDuration: Double
    public let recovery: Double
    public static let deClick = 0.018
    public init(plan: MixPlan, outDuration: Double, inDuration: Double, sampleRate: Double) throws {
        guard outDuration.isFinite, outDuration > 0, inDuration.isFinite, inDuration > 0,
              sampleRate.isFinite, (8000...192000).contains(sampleRate) else { throw NoiseError.invalidFile }
        self.plan = plan; self.outDuration = outDuration; self.inDuration = inDuration; self.sampleRate = sampleRate
        window = plan.window(outDuration: outDuration, inDuration: inDuration)
        recovery = plan.inRate == 1 ? 0 : 2
    }
    public var frameCount: Int { Int(((window.duration + max(recovery, Self.deClick)) * sampleRate).rounded(.up)) }
    public var boundaryFrame: Int { Int((window.duration * sampleRate).rounded(.up)) }
    public var incomingContinuation: Double {
        let time = Double(frameCount)/sampleRate
        return min(inDuration, window.inStart + MixPlan.sourceElapsed(rate: plan.inRate, hold: max(0, window.duration-window.inDelay), recovery: recovery, elapsed: max(0,time-window.inDelay)))
    }
    public func at(_ frame: Int) -> Frame {
        let time = Double(max(0,frame))/sampleRate
        let progress = min(1, time/max(0.000001,window.duration))
        let handoff = min(1,max(0,(time-window.duration)/Self.deClick))
        let outgoingSource = window.outStart+time*plan.outRate
        let incomingSource = window.inStart+MixPlan.sourceElapsed(rate: plan.inRate, hold: max(0, window.duration-window.inDelay), recovery: recovery, elapsed: max(0,time-window.inDelay))
        let outValid = outgoingSource < outDuration && time < window.duration+Self.deClick
        let inValid = time >= window.inDelay && incomingSource < inDuration
        let outGain = MixPlan.curveValue(plan.outVolume, at: progress) * (1-handoff)
        let initialIn = MixPlan.curveValue(plan.inVolume, at: progress)
        let inGain = initialIn+(1-initialIn)*handoff
        return Frame(outgoingPosition: outValid ? outgoingSource : nil,
                     incomingPosition: inValid ? incomingSource : nil,
                     outgoingGain: outValid ? Float(outGain) : 0,
                     incomingGain: inValid ? Float(inGain) : 0,
                     outgoingBass: MixPlan.curveValue(plan.outBass, at: progress),
                     incomingBass: MixPlan.curveValue(plan.inBass, at: progress))
    }
}
