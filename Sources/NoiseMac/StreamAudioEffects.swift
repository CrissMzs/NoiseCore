import AVFoundation
import NoiseCore
import NoiseStreamDSP

/// AVPlayer audio tap for progressive remote files, or local formats that
/// require the AVPlayer fallback. DSP settings are sent without rebuilding
/// the player item or seeking; playback is always available if a tap fails.
@MainActor
final class StreamAudioEffects {
    private let state:OpaquePointer
    init?(){
        guard let state=NoiseStreamDSPCreate() else{return nil}
        self.state=state
    }
    deinit{NoiseStreamDSPRelease(state)}
    func configure(_ preferences:NativeAudioPreferences,visual:Bool){
        #if os(macOS)
        // No EQ coefficient mapping or gain in the macOS render graph.
        var disabled=NoiseStreamBand(frequency:1000,gain:0,q:1,type:1,enabled:false)
        NoiseStreamDSPConfigure(state,false,0,&disabled,0,preferences.normalization,visual)
        #else
        let eq=preferences.equalizer.normalized()
        let bands=eq.bands.map{band in
            let type:Int32
            switch band.type{case .lowshelf:type=0;case .peaking:type=1;case .highshelf:type=2}
            return NoiseStreamBand(frequency:Float(band.frequency),gain:Float(band.gain),q:Float(band.q),type:type,enabled:band.enabled)
        }
        bands.withUnsafeBufferPointer{buffer in
            guard let base=buffer.baseAddress else{return}
            NoiseStreamDSPConfigure(state,eq.enabled,Float(eq.master),base,Int32(buffer.count),preferences.normalization,visual)
        }
        #endif
    }
    func mix(track:AVAssetTrack)->AVAudioMix?{
        guard let tap=NoiseStreamDSPCreateTap(state) else{return nil}
        let parameters=AVMutableAudioMixInputParameters(track:track)
        parameters.audioTapProcessor=tap
        let mix=AVMutableAudioMix();mix.inputParameters=[parameters]
        return mix
    }
    var amplitude:Double{Double(NoiseStreamDSPAmplitude(state))}
}
