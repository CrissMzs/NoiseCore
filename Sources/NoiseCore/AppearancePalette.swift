import Foundation

/// Values follow the HSL and contrast rules of Nøise's appearance.js.
public struct AppearancePalette:Sendable {
    public let background,panel,raised,soft,selected,line,text,muted,accent,onAccent:UInt32
    private static func channels(_ color:UInt32)->[Double] {
        [Double(color>>16 & 255),Double(color>>8 & 255),Double(color & 255)]
    }
    private static func pack(_ values:[Double])->UInt32 {
        values.reduce(UInt32(0)){($0 << 8) | UInt32(max(0,min(255,$1.rounded())))}
    }
    private static func mix(_ a:UInt32,_ b:UInt32,_ t:Double)->UInt32 {
        pack(zip(channels(a),channels(b)).map{$0.0*(1-t)+$0.1*t})
    }
    public static func contrast(_ a:UInt32,_ b:UInt32)->Double {
        func luminance(_ color:UInt32)->Double {
            let v:[Double]=channels(color).map { channel -> Double in
                let value:Double=channel/255.0
                if value<=0.04045{return value/12.92}
                let scaled:Double=(value+0.055)/1.055
                return pow(scaled,2.4)
            }
            return v[0]*0.2126+v[1]*0.7152+v[2]*0.0722
        }
        let x=luminance(a),y=luminance(b)
        return (max(x,y)+0.05)/(min(x,y)+0.05)
    }
    private static func hsl(_ color:UInt32)->(Double,Double,Double){
        let v=channels(color).map{$0/255}
        let r=v[0],g=v[1],b=v[2],hi=max(r,g,b),lo=min(r,g,b)
        let d=hi-lo,l=(hi+lo)/2
        guard d>0 else{return (0,0,l)}
        let h=hi==r ? (g-b)/d+(g<b ? 6:0) : hi==g ? (b-r)/d+2:(r-g)/d+4
        return (h,d/(1-abs(2*l-1)),l)
    }
    private static func rgb(_ h:Double,_ s:Double,_ l:Double)->UInt32{
        let c=(1-abs(2*l-1))*s,x=c*(1-abs(h.truncatingRemainder(dividingBy:2)-1)),m=l-c/2
        let sectors:[[Double]]=[[c,x,0],[x,c,0],[0,c,x],[0,x,c],[x,0,c],[c,0,x]]
        return pack(sectors[min(5,Int(h))].map{($0+m)*255})
    }
    public init(main:UInt32,secondary:UInt32?=nil,dark:Bool,oled:Bool=false,dynamic:Bool=false){
        var source=main
        if dynamic,Self.hsl(main).1<0.12,let secondary,Self.hsl(secondary).1>0.22{source=secondary}
        let (h,s,l)=Self.hsl(source),exact=oled && dynamic
        let sat=exact ? s:(s<0.12 ? 0.07:max(0.23,min(0.57,s*0.8)))
        let pastel=Self.rgb(h,sat,0.78)
        let base:UInt32=dark ? 0x16161c:0xffffff
        func tint(_ amount:Double)->UInt32{Self.mix(base,pastel,amount)}
        background=oled ? 0:tint(dark ? 0.045:0.085)
        panel=oled ? 0:(dark ? tint(0.09):base)
        raised=oled ? 0x101010:(dark ? tint(0.12):base)
        soft=oled ? 0x151515:tint(dark ? 0.14:0.20)
        selected=exact ? Self.mix(0,source,0.22):tint(dark ? 0.23:0.36)
        line=oled ? 0x292929:tint(dark ? 0.23:0.35)
        text=dark ? 0xf9f7fb:0x171521
        var light=exact ? l:(dark ? 0.73:0.45)
        var color=Self.rgb(h,sat,light)
        let surfaces=[background,panel,soft,selected]
        for _ in 0..<(exact ? 100:60){
            if surfaces.allSatisfy({Self.contrast(color,$0)>=4.5}){break}
            light=exact ? min(1,light+0.008):max(0.12,min(0.95,light+(dark ? 0.012 : -0.012)))
            color=Self.rgb(h,sat,light)
        }
        accent=color
        onAccent=Self.contrast(color,0xffffff)>=Self.contrast(color,0) ? 0xffffff:0
        muted=exact ? Self.mix(0xf2f2f2,color,0.24):Self.mix(dark ? text:0x54505e,pastel,dark ? 0.4:0.12)
    }
}
