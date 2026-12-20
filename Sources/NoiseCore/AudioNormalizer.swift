import Foundation

/// The PWA's adaptive RMS target. It uses the measured signal rather than
/// scanning an entire file; quiet passages do not trigger gain pumping.
public struct AudioNormalizer:Sendable{
    public private(set) var energy:Double=0
    public private(set) var gain:Double=1
    public private(set) var target:Double=1
    public init(){}
    public mutating func measure(rms:Double,peak:Double){
        guard rms.isFinite,peak.isFinite,rms>=0.012,peak>=0 else{return}
        energy=energy>0 ? energy*0.85+rms*0.15:rms
        target=max(0.25,min(1.41,0.126/energy,0.89/max(peak,0.001)))
    }
    /// Equivalent to setTargetAtTime with a 250 ms time constant.
    public mutating func advance(seconds:Double){
        guard seconds.isFinite,seconds>0 else{return}
        gain=target+(gain-target)*exp(-seconds/0.25)
    }
    public var decibels:Float{Float(20*log10(max(0.001,gain)))}
    public mutating func resetEnergy(){energy=0;target=1}
    public mutating func reset(){self=Self()}
}
