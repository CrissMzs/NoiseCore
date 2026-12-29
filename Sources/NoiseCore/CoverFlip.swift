import Foundation

/// Mirrors the ordinary PWA cover keyframes, including the edge-on swap.
public struct CoverFlipFrame:Equatable,Sendable{
    public var angle:Double,scale:Double,opacity:Double,blur:Double,brightness:Double,contentScale:Double,pulse:Double
    public static func sample(_ progress:Double,incoming:Bool,back:Bool,width:Double)->Self{
        let p=MixPlan.clamp(progress,0,1),sign:Double=back ? 1 : -1
        let soft=[0.24,0.68,0.32,1.0],turn=[0.42,0,0.78,0.66],landing=[0.20,0.20,0.50,1]
        let blur=max(0.6,min(10,width*0.032))
        func ease(_ t:Double,_ a:[Double])->Double{
            func cubic(_ u:Double,_ c1:Double,_ c2:Double)->Double{3*(1-u)*(1-u)*u*c1+3*(1-u)*u*u*c2+u*u*u}
            var lo=0.0,hi=1.0
            for _ in 0..<15{let m=(lo+hi)/2;if cubic(m,a[0],a[2])<t{lo=m}else{hi=m}}
            return cubic((lo+hi)/2,a[1],a[3])
        }
        func mix(_ a:Double,_ b:Double,_ start:Double,_ end:Double,_ curve:[Double]?=nil)->Double{
            if p<=start{return a};if p>=end{return b}
            let t=(p-start)/(end-start),f=curve.map{ease(t,$0)} ?? t
            return a+(b-a)*f
        }
        if incoming{
            return .init(angle:sign*mix(-90,0,0.42,0.68,landing),scale:p<0.68 ? mix(0.90,1.018,0.42,0.68,landing):mix(1.018,1,0.68,0.84,soft),opacity:p<0.42 ? 0:1,
                blur:p<0.62 ? mix(blur,blur*0.42,0.42,0.62,soft):mix(blur*0.42,0,0.62,0.88,landing),
                brightness:p<0.62 ? mix(1.04,1.06,0.42,0.62,soft):mix(1.06,1,0.62,0.88,landing),
                contentScale:p<0.62 ? mix(1.055,1.03,0.42,0.62,soft):mix(1.03,1,0.62,0.88,landing),
                pulse:p<0.54 ? mix(0,0.22,0.42,0.54):mix(0.22,0,0.54,0.84,soft))
        }
        return .init(angle:sign*mix(0,89.8,0.16,0.419,turn),scale:p<0.16 ? mix(1,0.86,0,0.16,soft):mix(0.86,0.90,0.16,0.419,turn),
            opacity:p<0.42 ? 1:0,blur:mix(0,blur*0.4,0.16,0.42),brightness:p<0.16 ? mix(1,0.82,0,0.16,soft):mix(0.82,0.88,0.16,0.42),contentScale:mix(1,1.035,0.16,0.42),pulse:0)
    }
}

/// Shared edges of the mix transition. The hold spans the audible PCM
/// overlap, while the entry/exit stay short even for long custom mixes.
public struct MixPresentationEdges:Equatable,Sendable{
    public let enter:Double,exit:Double
    public init(progress:Double,duration:Double,motion:Bool=true){
        let p=MixPlan.clamp(progress,0,1)
        let edge=min(0.24,0.65/max(0.1,duration))
        func smooth(_ x:Double)->Double{let t=MixPlan.clamp(x,0,1);return t*t*(3-2*t)}
        enter=motion ? smooth(p/edge):1
        exit=motion ? smooth((p-(1-edge))/edge):0
    }
}
