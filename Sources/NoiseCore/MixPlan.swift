import Foundation

/// Neutral representation of the 4.2.12 mix format, in source seconds.
public struct MixPoint: Codable, Equatable, Sendable {
    public var t: Double
    public var v: Double
    public init(t: Double, v: Double) { self.t = t; self.v = v }
}
public struct MixPlan: Codable, Equatable, Sendable {
    public var duration: Double
    public var outRate: Double
    public var inRate: Double
    public var outOffset: Double
    public var inOffset: Double
    public var outVolume: [MixPoint], inVolume: [MixPoint], outBass: [MixPoint], inBass: [MixPoint]
    public init(_ raw: JSONValue = .null) {
        let requested=raw["duration"].number ?? 6
        duration = Self.clamp(requested == 0 ? 6:requested, 1, 25)
        outRate = Self.rate(raw["outRate"].number ?? 1); inRate = Self.rate(raw["inRate"].number ?? 1)
        outOffset = Self.offset(raw["outOffset"].number ?? 0, min: -32)
        inOffset = Self.offset(raw["inOffset"].number ?? 0, min: -25)
        outVolume = Self.curve(raw["outVolume"], kind: "outVolume")
        inVolume = Self.curve(raw["inVolume"], kind: "inVolume")
        outBass = Self.curve(raw["outBass"], kind: "outBass")
        inBass = Self.curve(raw["inBass"], kind: "inBass")
    }
    public static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(hi, max(lo, v.isFinite ? v : lo)) }
    static func rate(_ v: Double) -> Double { (clamp(v == 0 ? 1 : v, 0.75, 1.25) * 100).rounded() / 100 }
    static func offset(_ v: Double, min: Double) -> Double { (clamp(v, min, 9_007_199_254) * 1e6).rounded() / 1e6 }
    private static func curve(_ value: JSONValue, kind: String) -> [MixPoint] {
        let typed=(value.array ?? []).prefix(256).compactMap{p -> MixPoint? in
            guard let t=p["t"].number,let v=p["v"].number else{return nil}
            return MixPoint(t:t,v:v)
        }
        return normalizedCurve(typed,kind:kind)
    }
    static func normalizedCurve(_ values:[MixPoint],kind:String)->[MixPoint] {
        let bass = kind.hasSuffix("Bass"), outgoing = kind.hasPrefix("out")
        var points: [Double: Double] = bass ? [0: 0, 1: 0] : [0: outgoing ? 1 : 0, 1: outgoing ? 0 : 1]
        for p in values.prefix(256) {
            let t=p.t,v=p.v
            guard t.isFinite,v.isFinite else{continue}
            let time = (clamp(t, 0, 1) * 1e6).rounded() / 1e6
            if points.count >= 24 && points[time] == nil { continue }
            points[time] = clamp(v, bass ? -18 : 0, bass ? 6 : 1)
        }
        if bass { if outgoing { points[0] = 0 }; points[1] = 0 }
        return points.sorted { $0.key < $1.key }.map { MixPoint(t: $0.key, v: $0.value) }
    }
    public static func curveValue(_ points: [MixPoint], at time: Double) -> Double {
        guard let first = points.first else { return 0 }
        if time <= first.t { return first.v }
        for (a,b) in zip(points, points.dropFirst()) where time <= b.t {
            return a.v + (b.v - a.v) * (time - a.t) / max(0.000001, b.t - a.t)
        }
        return points.last?.v ?? 0
    }
    public struct Window: Equatable, Sendable {
        public var duration: Double, outOffset: Double, inOffset: Double, outStart: Double, outLength: Double, inDelay: Double, inStart: Double
    }
    public func window(outDuration: Double, inDuration: Double) -> Window {
        let out = outDuration.isFinite ? max(0, outDuration) : max(0, duration * outRate + max(0, outOffset))
        let incoming = inDuration.isFinite && inDuration > 0 ? inDuration : Double.infinity
        let recovery = inRate == 1 ? 0 : inRate + 1
        let length = min(duration, out / outRate, incoming / inRate)
        let span = length * outRate
        let o = Self.clamp(outOffset, -max(0, length - 0.25) * outRate, max(0, out - span))
        let i = Self.clamp(inOffset, -max(0, length - 0.25), max(0, incoming - length * inRate - recovery))
        let start = max(0, out - span - o)
        return Window(duration: length, outOffset: o, inOffset: i, outStart: start, outLength: min(length, (out-start) / outRate), inDelay: max(0, -i), inStart: max(0, i))
    }
    public func incomingFloor(_ w: Window) -> Double {
        w.inStart + max(5, max(0, w.duration-w.inDelay)*inRate + (inRate == 1 ? 0 : inRate+1))
    }
    public func canFollow(previous: MixPlan, previousDuration: Double, currentDuration: Double, nextDuration: Double) -> Bool {
        window(outDuration: currentDuration, inDuration: nextDuration).outStart + 1e-5 >= previous.incomingFloor(previous.window(outDuration: previousDuration, inDuration: currentDuration))
    }
    public static func sourceElapsed(rate: Double, hold: Double, recovery: Double, elapsed: Double) -> Double {
        let t = max(0, elapsed), h = max(0, hold), r = max(0, recovery), x = min(r, max(0, t-h))
        return min(t,h)*rate + (r > 0 ? rate*x+(1-rate)*x*x/(2*r) : 0) + max(0,t-h-r)
    }
}

public extension MixPlan {
    enum ConstraintError: LocalizedError {
        case unknownDuration, pointOutsideDuration, crossesAnotherTransition, movesSourceMark
        public var errorDescription: String? {
            switch self {
            case .unknownDuration: return "Espera a conocer la duración de ambos audios."
            case .pointOutsideDuration: return "Hay puntos fuera de la nueva duración."
            case .crossesAnotherTransition: return "Las marcas se cruzan con otra mezcla."
            case .movesSourceMark: return "Esa duración movería el inicio de un audio o excedería sus límites."
            }
        }
    }
    /// Changing duration preserves source marks and the absolute second of each
    /// internal automation point, exactly as the current web mix editor does.
    func resized(to requested: Double, outDuration: Double, inDuration: Double,
                 outgoingFloor: Double = 0, followingStart: Double = .infinity) throws -> MixPlan {
        guard outDuration.isFinite, outDuration > 0, inDuration.isFinite, inDuration > 0 else { throw ConstraintError.unknownDuration }
        let length = Self.clamp(requested, 1, 25)
        if abs(length-duration) < 1e-6 { return self }
        let before = window(outDuration: outDuration, inDuration: inDuration)
        var next = self
        next.duration = length
        next.outOffset = outDuration-before.outStart-length*outRate
        next.inOffset = before.inOffset
        func resize(_ points: [MixPoint]) throws -> [MixPoint] {
            try points.map { p in
                if p.t == 0 || p.t == 1 { return p }
                guard p.t * duration < length-0.00001 else { throw ConstraintError.pointOutsideDuration }
                return MixPoint(t: (p.t*duration/length*1e6).rounded()/1e6, v: p.v)
            }
        }
        next.outVolume = try resize(outVolume); next.inVolume = try resize(inVolume)
        next.outBass = try resize(outBass); next.inBass = try resize(inBass)
        let after = next.window(outDuration: outDuration, inDuration: inDuration)
        guard after.outStart + 1e-5 >= outgoingFloor, next.incomingFloor(after) <= followingStart + 1e-5 else { throw ConstraintError.crossesAnotherTransition }
        guard abs(after.duration-length) < 1e-5, abs(after.outStart-before.outStart) < 1e-5,
              abs(after.inStart-before.inStart) < 1e-5, abs(after.inDelay-before.inDelay) < 1e-5 else { throw ConstraintError.movesSourceMark }
        return next
    }
}
