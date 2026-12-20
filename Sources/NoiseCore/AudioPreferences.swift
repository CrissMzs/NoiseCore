import Foundation

public struct EqualizerState: Codable, Equatable, Sendable {
    public enum BandType:String,Codable,Sendable {case lowshelf,peaking,highshelf}
    public struct Band:Codable,Equatable,Sendable {
        public var frequency:Double,gain:Double,q:Double
        public var type:BandType
        public var enabled:Bool
    }
    public static let frequencies:[Double]=[32,64,125,250,500,1000,2000,4000,8000,16000]
    public static let presets:[String:[Double]]=["Plano":[0,0,0,0,0,0,0,0,0,0],"Graves":[5,4,3,1,0,0,0,0,0,0],"Vocal":[-3,-2,-1,0,1,3,3,1,0,-1],"Agudos":[0,0,0,0,0,0,1,2,4,4],"Suave":[1,2,1,0,-1,0,1,0,-2,-3]]
    public var enabled=false
    public var master:Double=0
    public var bands:[Band]=EqualizerState.frequencies.enumerated().map {i,f in Band(frequency:f,gain:0,q:1,type:i<2 ? .lowshelf:i>=8 ? .highshelf:.peaking,enabled:true)}
    public init(){}
    public func normalized()->EqualizerState {
        var result=EqualizerState();result.enabled=enabled;result.master=MixPlan.clamp(master,-12,6)
        for i in result.bands.indices where bands.indices.contains(i) {
            let b=bands[i];result.bands[i].frequency=MixPlan.clamp(b.frequency,20,20000);result.bands[i].gain=MixPlan.clamp(b.gain,-12,12);result.bands[i].q=MixPlan.clamp(b.q,0.1,10);result.bands[i].enabled=b.enabled
        }
        return result
    }
    public mutating func preset(_ name:String){
        guard let gains=Self.presets[name] else{return}
        self=EqualizerState();enabled=true
        for i in bands.indices{bands[i].gain=gains[i]}
    }
}
public struct NativeAudioPreferences:Codable,Equatable,Sendable {
    public var crossfade:Double=0
    public var gapless=false
    public var normalization=false
    public var equalizer=EqualizerState()
    public init(){}
    private enum CodingKeys:String,CodingKey{case crossfade,gapless,normalization,equalizer}
    public init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self)
        crossfade=try c.decodeIfPresent(Double.self,forKey:.crossfade) ?? 0
        gapless=try c.decodeIfPresent(Bool.self,forKey:.gapless) ?? false
        normalization=try c.decodeIfPresent(Bool.self,forKey:.normalization) ?? false
        equalizer=try c.decodeIfPresent(EqualizerState.self,forKey:.equalizer) ?? EqualizerState()
    }
    public var normalized:NativeAudioPreferences {
        var p=self;p.crossfade=MixPlan.clamp(crossfade,0,12).rounded();p.equalizer=equalizer.normalized();return p
    }
}
