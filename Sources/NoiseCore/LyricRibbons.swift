#if canImport(SwiftUI)
import SwiftUI

/// Two translucent ribbons matching the native app's own web lyric visualizer.
/// The caller supplies the real audio amplitude; the view never opens audio.
public struct LyricRibbons: View {
    public let active: Bool
    public let color: Color
    public let amplitude: () -> Double
    @State private var phase = 0.0
    @State private var energy = 0.0
    @State private var previous: Date?
    public init(active: Bool, color: Color, amplitude: @escaping () -> Double) {
        self.active = active; self.color = color; self.amplitude = amplitude
    }
    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0/30, paused: !active)) { clock in
            Canvas { context, size in
                for layer in [1, 0] {
                    let p = layer == 0 ? phase : phase*0.8+0.4
                    let e = energy * 0.5
                    let a = min(layer == 0 ? 27.0 : 24.0, (layer == 0 ? 12.0 : 8.0)+e*30)
                    func point(_ i: Int, lower: Bool) -> CGPoint {
                        let t = Double(i)/80
                        let l = Double(layer)
                        let y = (layer == 0 ? 49.0 : 53.0) + sin(t * .pi*3.15+p+l*1.6)*a + sin(t * .pi*4.2-p*0.42+l*0.9)*a*0.13
                        let swell = 0.5+0.5*sin(t * .pi*3-p*0.6+l*2.1)
                        let depth = lower ? 1.2 + ((layer == 0 ? 9.5 : 7.5)+e*3.8)*swell : 0
                        return CGPoint(x: size.width * CGFloat(t), y: size.height * CGFloat((y + depth) / 100.0))
                    }
                    var line = Path()
                    line.move(to: point(0,lower:false))
                    for i in 1...80 { line.addLine(to:point(i,lower:false)) }
                    var fill = line
                    for i in (0...80).reversed(){fill.addLine(to:point(i,lower:true))}
                    fill.closeSubpath()
                    context.fill(fill,with:.linearGradient(Gradient(colors:[color.opacity(layer == 0 ? 0.56:0.23),color.opacity(0.10)]),startPoint:.zero,endPoint:CGPoint(x:0,y:size.height)))
                    if layer == 0 { context.stroke(line,with:.color(color.opacity(0.60+energy*0.40)),lineWidth:1.2) }
                }
            }.onChange(of:clock.date){_,date in
                guard active else{return}
                let dt=min(0.1,max(0.001,previous.map{date.timeIntervalSince($0)} ?? 0.033))
                previous=date
                let raw=amplitude()
                let target=raw.isFinite ? min(1,max(0,raw*5.5)):0
                energy += (target-energy)*(1-exp(-dt/(target>energy ? 0.048:0.155)))
                phase = (phase+dt*3*(0.75*energy+2.45*energy*energy)).truncatingRemainder(dividingBy:.pi*200)
            }
        }
        .onChange(of:active){_,value in if !value{energy=0;previous=nil}}
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
#endif
