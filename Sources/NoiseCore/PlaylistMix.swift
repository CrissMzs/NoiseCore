import Foundation

/// The JSON boundary shared with js/playlist-mix.js. Pair identity is a
/// serialized two-element array, never a delimiter joined from track IDs.
public struct PlaylistMix: Equatable, Sendable {
    public var enabled: Bool
    public var pairs: [String: MixPlan]
    public static func key(_ from: String, _ to: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(data: (try? encoder.encode([from,to])) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
    }
    public static func ids(_ key: String) -> [String]? {
        guard let ids = try? JSONDecoder().decode([String].self, from: Data(key.utf8)), ids.count == 2 else { return nil }
        return ids
    }
    public init(raw: JSONValue, tracks: [String]) {
        enabled = raw["enabled"].bool == true; pairs = [:]
        let valid = Set(tracks)
        for (key, value) in (raw["pairs"].object ?? [:]).sorted(by: {$0.key < $1.key}).prefix(1000) {
            guard let ids = Self.ids(key), ids.allSatisfy({valid.contains($0)}) else {continue}
            pairs[Self.key(ids[0],ids[1])] = MixPlan(value)
        }
    }
    public func plan(_ from: String, _ to: String) -> MixPlan { pairs[Self.key(from,to)] ?? MixPlan() }
    public func playbackPlan(from:String,to:String,tracks:[String])->MixPlan? {
        guard enabled,from != to,tracks.contains(from),tracks.contains(to) else{return nil}
        return plan(from,to)
    }
    public var raw: JSONValue { .object(["enabled":.bool(enabled), "pairs":.object(pairs.mapValues(\.raw))]) }
}
public extension Playlist { var mix: PlaylistMix { PlaylistMix(raw: raw["mix"], tracks: trackIDs) } }
public extension MixPlan {
    enum Lane: String, CaseIterable, Identifiable, Sendable {
        case outVolume, inVolume, outBass, inBass
        public var id: String {rawValue}
        public var bass: Bool {self == .outBass || self == .inBass}
        public var outgoing: Bool {self == .outVolume || self == .outBass}
        public var label: String {
            switch self {case .outVolume:return "Volumen de salida";case .inVolume:return "Volumen de entrada";case .outBass:return "Bajos de salida";case .inBass:return "Bajos de entrada"}
        }
    }
    var raw: JSONValue {
        func curve(_ points: [MixPoint]) -> JSONValue { .array(points.map { .object(["t":.number($0.t),"v":.number($0.v)]) }) }
        return .object(["duration":.number(duration),"outRate":.number(outRate),"inRate":.number(inRate),"outOffset":.number(outOffset),"inOffset":.number(inOffset),
                        "outVolume":curve(outVolume),"inVolume":curve(inVolume),"outBass":curve(outBass),"inBass":curve(inBass)])
    }
    func points(_ lane: Lane) -> [MixPoint] {
        switch lane {case .outVolume:return outVolume;case .inVolume:return inVolume;case .outBass:return outBass;case .inBass:return inBass}
    }
    mutating func replace(_ lane: Lane, with points: [MixPoint]) {
        switch lane {case .outVolume:outVolume=points;case .inVolume:inVolume=points;case .outBass:outBass=points;case .inBass:inBass=points}
        self=MixPlan(raw)
    }
    @discardableResult mutating func setPoint(_ lane: Lane, time: Double, value: Double, old: Double? = nil) -> Bool {
        guard time.isFinite,value.isFinite else{return false}
        let t=(Self.clamp(time,0,1)*1e6).rounded()/1e6
        var rows=points(lane).filter {p in p.t != t && !(old != nil && old! > 0 && old! < 1 && p.t == old!)}
        guard rows.count<24 else{return false}
        rows.append(MixPoint(t:t,v:value))
        replace(lane,with:rows);return true
    }
    mutating func clearInterior(_ lane: Lane) {replace(lane,with:points(lane).filter{$0.t==0 || $0.t==1})}
    mutating func removePoint(_ lane: Lane, time: Double) {guard time>0,time<1 else{return};replace(lane,with:points(lane).filter{$0.t != time})}
    mutating func copyVolumeToBass(outgoing: Bool) {
        let volume=points(outgoing ? .outVolume:.inVolume)
        replace(outgoing ? .outBass:.inBass,with:volume.map{MixPoint(t:$0.t,v:($0.v-1)*18)})
    }
    func constrained(outDuration: Double, inDuration: Double, outgoingFloor: Double = 0, followingStart: Double = .infinity) throws -> MixPlan {
        guard outDuration.isFinite,outDuration>0,inDuration.isFinite,inDuration>0 else{throw ConstraintError.unknownDuration}
        var mix=MixPlan(raw), w=mix.window(outDuration:outDuration,inDuration:inDuration)
        let outMin=max(0,outgoingFloor)
        let maxOut=max(0,outDuration-min(0.25,w.duration)*mix.outRate)
        guard outMin<=maxOut+1e-6 else{throw ConstraintError.crossesAnotherTransition}
        if w.outStart<outMin {
            mix.outOffset=outDuration-w.duration*mix.outRate-outMin
            mix=MixPlan(mix.raw);w=mix.window(outDuration:outDuration,inDuration:inDuration)
        }
        if mix.incomingFloor(w)>followingStart+1e-6 {
            var zero=w;zero.inStart=0
            let earliest=mix.incomingFloor(zero)
            guard earliest<=followingStart+1e-6 else{throw ConstraintError.crossesAnotherTransition}
            mix.inOffset=min(w.inOffset,max(0,followingStart-earliest))
            mix=MixPlan(mix.raw);w=mix.window(outDuration:outDuration,inDuration:inDuration)
        }
        guard w.outStart+1e-5>=outMin,mix.incomingFloor(w)<=followingStart+1e-5 else{throw ConstraintError.crossesAnotherTransition}
        mix.outOffset=w.outOffset;mix.inOffset=w.inOffset
        return MixPlan(mix.raw)
    }
    static func parseTime(_ input: String) -> Double? {
        let parts=input.trimmingCharacters(in:.whitespacesAndNewlines).split(separator:":",omittingEmptySubsequences:false)
        guard (1...3).contains(parts.count),parts.allSatisfy({$0.range(of:"^\\d+(?:\\.\\d+)?$",options:.regularExpression) != nil}) else{return nil}
        let ns=parts.compactMap {Double($0)}
        guard ns.count==parts.count,ns.allSatisfy(\.isFinite),ns.dropFirst().allSatisfy({$0<60}) else{return nil}
        let seconds=ns.reduce(0){$0*60+$1}
        return seconds.isFinite ? seconds:nil
    }
    static func label(_ seconds: Double) -> String {
        let cs=Int((Self.clamp(seconds,0,1_000_000)*100).rounded())
        return String(format:"%d:%02d.%02d",cs/6000,(cs%6000)/100,cs%100)
    }
}
