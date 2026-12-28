import AVFoundation
import Foundation
import Accelerate

/// Bounded, non-blocking mailbox between the audio tap and the main actor.
/// No network requests, file reads, actor hops or allocations per sample.
final class PCMAudioMeter:@unchecked Sendable{
    private let lock=NSLock()
    private var enabled=false
    private var visual:(rms:Double,peak:Double)?
    func latestAmplitude()->Double {
        guard lock.try() else{return 0}
        defer{lock.unlock()}
        return visual?.rms ?? 0
    }
    private var sample:(rms:Double,peak:Double)?
    func setEnabled(_ value:Bool){
        lock.lock();enabled=value;sample=nil;visual=nil;lock.unlock()
    }
    func capture(_ buffer:AVAudioPCMBuffer){
        guard lock.try() else{return}
        let active=enabled
        lock.unlock()
        guard active,let channels=buffer.floatChannelData,buffer.frameLength>0 else{return}
        let frames=vDSP_Length(buffer.frameLength),count=Int(buffer.format.channelCount)
        guard count>0 else{return}
        var squares:Float=0,peak:Float=0
        for channel in 0..<count{
            var mean:Float=0,maximum:Float=0
            vDSP_measqv(channels[channel],1,&mean,frames)
            vDSP_maxmgv(channels[channel],1,&maximum,frames)
            squares+=mean;peak=max(peak,maximum)
        }
        let rms=sqrt(Double(squares)/Double(count)),magnitude=Double(peak)
        guard rms.isFinite,magnitude.isFinite,lock.try() else{return}
        if enabled{sample=(rms,magnitude);visual=(rms,magnitude)}
        lock.unlock()
    }
    func read()->(rms:Double,peak:Double)?{
        lock.lock();defer{lock.unlock()};let value=sample;sample=nil;return value
    }
}
