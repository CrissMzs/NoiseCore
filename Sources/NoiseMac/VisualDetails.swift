import SwiftUI
import AppKit
import NoiseCore

/// Subtle feedback for cards, with hover state confined to each visible card.
struct NoiseCardSurface:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduce:Bool{systemReduce || disableMotion}
    func makeBody(configuration:Configuration)->some View {
        Feedback(configuration:configuration,reduce:reduce)
    }
    private struct Feedback:View {
        let configuration:Configuration
        let reduce:Bool
        @State private var hover=false
        var body:some View {
            configuration.label
                .scaleEffect(reduce ? 1 : configuration.isPressed ? 0.98 : hover ? 1.015 : 1)
                .brightness(configuration.isPressed ? -0.035 : hover ? 0.025 : 0)
                .animation(reduce ? nil : .spring(response:0.24,dampingFraction:0.82),value:configuration.isPressed)
                .animation(reduce ? nil : .easeOut(duration:0.17),value:hover)
                .onHover { hover=$0 }
        }
    }
}

@MainActor
struct HeroAtmosphere:View {
    @ObservedObject var model:AppModel
    let track:Track
    @State private var artwork:NSImage?
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var tones:[UInt32]=[]
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduce:Bool{systemReduce || disableMotion}
    var body:some View {
        GeometryReader { proxy in
            ZStack {
                Color(hex:0x111019)
                if let artwork {
                    Image(nsImage:artwork).resizable().scaledToFill()
                        .frame(width:proxy.size.width,height:proxy.size.height)
                        .clipped().blur(radius:36).scaleEffect(1.22)
                        .opacity(0.53)
                }
                LinearGradient(colors:[.black.opacity(0.58),.black.opacity(0.18),.black.opacity(0.58)],
                    startPoint:.leading,endPoint:.trailing)
                RadialGradient(colors:[tones.first.map {Color(hex:$0).opacity(0.42)} ?? model.color.opacity(0.38),.clear],
                    center:.topTrailing,startRadius:0,endRadius:max(proxy.size.width*0.7,200))
            }.frame(width:proxy.size.width,height:proxy.size.height).clipped()
        }.allowsHitTesting(false).accessibilityHidden(true)
            .task(id:track.id+"|"+(model.account?.id ?? "")+"|"+String(model.isOffline)+"|"+String(visualsActive)) {
                guard visualsActive else{artwork=nil;tones=[];return}
                let image=await model.artwork(track,maxPixel:512)
                guard !Task.isCancelled else { return }
                let palette:[UInt32]
                if let image,let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) {
                    palette=await CoverColors.dominant(cg)
                } else { palette=[] }
                guard !Task.isCancelled else { return }
                withAnimation(reduce ? nil : .easeOut(duration:0.36)) { artwork=image;tones=palette }
            }
    }
}

/// The wave marks on the PWA's redesigned Home, using one inexpensive path.
struct HeroWave:View {
    var color:Color
    var body:some View {
        Canvas { context,size in
            let heights:[CGFloat]=[18,41,27,65,90,44,74,31,58,22,51,81,44,65,29,82,100,59,36,71,47,25,54,82,62,31,70,47,22,39,16,29]
            let step=size.width/CGFloat(heights.count)
            for (index,height) in heights.enumerated() {
                let h=height/100*size.height
                let rect=CGRect(x:CGFloat(index)*step,y:(size.height-h)/2,width:max(1,step*0.45),height:h)
                context.fill(Path(roundedRect:rect,cornerRadius:step*0.23),with:.color(color.opacity(0.22+Double(index%5)*0.07)))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct FocusedNavSurface:ViewModifier {
    var selected:Bool
    var tint:Color
    var selection:Color
    @State private var hover=false
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduce:Bool{systemReduce || disableMotion}
    func body(content:Content)->some View {
        content.background {
            RoundedRectangle(cornerRadius:10).fill(selected ? selection : hover ? tint.opacity(0.055) : .clear)
        }.overlay(alignment:.leading) {
            Capsule().fill(tint).frame(width:3,height:selected ? 19:0)
                .opacity(selected ? 1:0).padding(.leading,2)
        }
        .onHover { hover=$0 }
        .animation(reduce ? nil : .easeInOut(duration:0.18),value:selected)
        .animation(reduce ? nil : .easeOut(duration:0.12),value:hover)
    }
}

/// PCM music amplitude, sampled only while the artist map is visible.
@MainActor
struct AudioOrbit:View {
    var player:NativePlayer
    var animate:Bool
    @Environment(\.noiseVisualsActive) private var visualsActive
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:!visualsActive || !animate || !player.playing || !player.usingPCM)) { clock in
            let amplitude=animate ? min(1,max(0,player.visualAmplitude*2.2)):0
            Canvas { context,size in
                let center=CGPoint(x:size.width/2,y:size.height/2)
                let radius=min(size.width,size.height)/2
                let time=clock.date.timeIntervalSinceReferenceDate
                for ring in 0..<3 {
                    let r=radius*(0.73+Double(ring)*0.086)
                    var path=Path()
                    for segment in 0...96 {
                        let a=Double(segment)*Double.pi/48
                        let movement=animate ? amplitude*3.8*sin(a*6+time*3+Double(ring))+amplitude*2.7*cos(a*4-time*2):0
                        let p=CGPoint(x:center.x+cos(a)*(r+movement),y:center.y+sin(a)*(r+movement))
                        if segment==0 { path.move(to:p) } else { path.addLine(to:p) }
                    }
                    path.closeSubpath()
                    context.stroke(path,with:.color(.cyan.opacity((0.33-Double(ring)*0.07)*(0.7+0.3*amplitude))),lineWidth:ring==0 ? 1.4:0.7)
                }
            }.accessibilityHidden(true)
        }
    }
}

struct NebulaField:View {
    var body:some View {
        Canvas { context,size in
            let compact=min(size.width,size.height)
            let points:[(CGFloat,CGFloat,CGFloat,Color)]=[
                (0.22,0.19,0.62,Color(red:0.19,green:0.32,blue:0.62)),
                (0.80,0.72,0.75,Color(red:0.41,green:0.19,blue:0.42)),
                (0.53,0.42,0.43,Color(red:0.13,green:0.36,blue:0.43))
            ]
            for (x,y,r,color) in points {
                let center=CGPoint(x:size.width*x,y:size.height*y)
                let radius=compact*r
                let rect=CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
                context.fill(Path(ellipseIn:rect),with:.radialGradient(Gradient(colors:[color.opacity(0.26),color.opacity(0.09),.clear]),center:center,startRadius:0,endRadius:radius))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
