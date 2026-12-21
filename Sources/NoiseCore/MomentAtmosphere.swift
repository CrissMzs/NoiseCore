import Foundation

public struct MomentRGB:Equatable,Sendable {
    public let red:Double,green:Double,blue:Double
    public init(_ r:Double,_ g:Double,_ b:Double){red=r/255;green=g/255;blue=b/255}
    private init(red:Double,green:Double,blue:Double){self.red=red;self.green=green;self.blue=blue}
    public func mix(_ other:Self,fraction:Double)->Self {
        Self(red:red+(other.red-red)*fraction,green:green+(other.green-green)*fraction,blue:blue+(other.blue-blue)*fraction)
    }
}
public struct MomentAtmosphere:Sendable {
    private struct Stop:Sendable {
        let minute:Int,name:String,top:MomentRGB,bottom:MomentRGB,accent:MomentRGB,haze:MomentRGB
        init(_ minute:Int,_ name:String,_ top:MomentRGB,_ bottom:MomentRGB,_ accent:MomentRGB,_ haze:MomentRGB){self.minute=minute;self.name=name;self.top=top;self.bottom=bottom;self.accent=accent;self.haze=haze}
    }
    // The continuous day of Nøise 4.2.12 (moment-visuals.js).
    private static let stops:[Stop]=[
        .init(0,"Noche profunda",.init(9,15,32),.init(22,37,63),.init(159,198,238),.init(115,138,193)),
        .init(120,"Luz de luna",.init(16,22,47),.init(40,48,84),.init(187,189,242),.init(141,150,219)),
        .init(270,"Antes del alba",.init(30,29,61),.init(100,62,105),.init(222,183,234),.init(183,128,184)),
        .init(330,"Hora azul",.init(42,61,110),.init(170,103,140),.init(199,211,255),.init(220,151,185)),
        .init(390,"Amanecer",.init(88,105,157),.init(246,153,113),.init(255,222,174),.init(255,175,144)),
        .init(450,"Luz dorada",.init(105,158,191),.init(246,208,161),.init(255,229,175),.init(247,200,150)),
        .init(540,"Mañana serena",.init(93,170,204),.init(204,225,212),.init(222,247,242),.init(176,211,221)),
        .init(660,"Cielo abierto",.init(66,137,195),.init(177,219,234),.init(211,242,255),.init(131,190,222)),
        .init(780,"Sol de mediodía",.init(51,126,189),.init(187,220,229),.init(255,238,185),.init(172,206,224)),
        .init(900,"Tarde tranquila",.init(88,135,176),.init(223,210,182),.init(255,222,174),.init(211,185,160)),
        .init(1020,"Hora dorada",.init(111,116,165),.init(248,166,111),.init(255,215,158),.init(255,152,103)),
        .init(1080,"Atardecer",.init(93,75,131),.init(224,109,113),.init(255,194,171),.init(246,119,145)),
        .init(1140,"Crepúsculo",.init(46,49,94),.init(144,78,123),.init(221,183,242),.init(203,123,191)),
        .init(1200,"Hora violeta",.init(28,32,69),.init(76,57,106),.init(205,187,249),.init(157,120,209)),
        .init(1320,"Cielo estrellado",.init(11,26,46),.init(33,60,82),.init(166,222,234),.init(108,163,191)),
        .init(1440,"Noche profunda",.init(9,15,32),.init(22,37,63),.init(159,198,238),.init(115,138,193))
    ]
    public let minute:Int,name:String,top:MomentRGB,bottom:MomentRGB,accent:MomentRGB,haze:MomentRGB
    public let day:Double,twilight:Double,stars:Double,sunOpacity:Double,moonOpacity:Double,sunX:Double,moonX:Double,elevation:Double,phase:Double,illumination:Double,phaseName:String
    public init(minute:Int,date:Date=Date(),calendar:Calendar = .current){
        let t=(minute%1440+1440)%1440
        self.minute=t
        let i=Self.stops.firstIndex(where:{$0.minute>t}) ?? Self.stops.count-1
        let a=Self.stops[max(0,i-1)],b=Self.stops[i]
        let f=Double(t-a.minute)/Double(max(1,b.minute-a.minute))
        name=a.name;top=a.top.mix(b.top,fraction:f);bottom=a.bottom.mix(b.bottom,fraction:f);accent=a.accent.mix(b.accent,fraction:f);haze=a.haze.mix(b.haze,fraction:f)
        func clamp(_ n:Double)->Double{max(0,min(1,n))}
        let angle=Double(t-360)/1440*2*Double.pi,e=sin(angle)
        elevation=e;day=clamp((e+0.07)/0.45);twilight=clamp(1-abs(e)*3.8);stars=clamp((-e+0.04)/0.35)
        sunX=(200-165*cos(angle))/400;moonX=1-sunX
        let noon=calendar.date(bySettingHour:12,minute:0,second:0,of:date) ?? date
        let cycle=29.530588,age=(noon.timeIntervalSince1970-947182440)/86400
        let lunar=((age.truncatingRemainder(dividingBy:cycle))+cycle).truncatingRemainder(dividingBy:cycle)/cycle
        phase=lunar;illumination=(1-cos(lunar*2*Double.pi))/2
        let names=["Luna nueva","Luna creciente","Cuarto creciente","Gibosa creciente","Luna llena","Gibosa menguante","Cuarto menguante","Luna menguante"]
        phaseName=names[Int(floor(lunar*8+0.5))%8]
        sunOpacity=clamp((e+0.12)/0.25)
        moonOpacity=clamp((-e+0.12)/0.28)*min(1,illumination*6+0.03)
    }
}
