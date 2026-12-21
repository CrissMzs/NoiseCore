import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import NoiseCore

@MainActor
struct PlayerAppearance:View {
    @AppStorage("clock24") private var clock24=true
    @AppStorage("coverDuration") private var duration=800.0
    @AppStorage("useLiquidGlass") private var glass=false
    @AppStorage("liquidGlass") private var level=0.0
    @AppStorage("liquidGlassBlur") private var blur=30.0
    @AppStorage("dynamicPlayerColor") private var dynamic=false
    var section="Reproducción"
    @State private var expanded=false
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @AppStorage("noiseDisableWaves") private var disableWaves=false
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            if section=="Animaciones"{
                Toggle("Reducir animaciones generales",isOn:$disableMotion)
                Toggle("Desactivar ondas de audio",isOn:$disableWaves)
                HStack{Text("Animación de portada");Spacer();Text("\(Int(duration)) ms").monospacedDigit()}
                Slider(value:$duration,in:360...2000,step:20)
            }else{
                Toggle("Color del reproductor según la portada",isOn:$dynamic)
                Toggle("Reloj de 24 horas en modo carro",isOn:$clock24)
            DisclosureGroup(isExpanded:$expanded){
                VStack(alignment:.leading,spacing:10){
                    Toggle("Activar en el reproductor",isOn:$glass)
                    if glass {
                        HStack{Text("Intensidad");Spacer();Text("\(Int(level))%")}
                        Slider(value:$level,in:0...100,step:1)
                        HStack{Text("Desenfoque");Spacer();Text("\(Int(blur))%")}
                        Slider(value:$blur,in:0...100,step:1)
                    }
                }.padding(.top,8)
            }label:{
                HStack{Text("Liquid Glass").font(.headline);Text("BETA").font(.caption2.bold()).padding(.horizontal,6).padding(.vertical,2).background(Color.accentColor.opacity(0.2),in:Capsule())}
            }
            }
        }
    }
}

struct PlayerGlass:ViewModifier {
    let moments:Bool
    @AppStorage("useLiquidGlass") private var enabled=false
    @AppStorage("liquidGlass") private var level=0.0
    @AppStorage("liquidGlassBlur") private var blur=30.0
    @Environment(\.accessibilityReduceTransparency) private var reduce
    func body(content:Content)->some View {
        let glass=enabled && level>0
        let shape=RoundedRectangle(cornerRadius:22,style:.continuous)
        content.padding(14)
            .background{
                if reduce {shape.fill(.black.opacity(0.94))}
                else if glass || moments {
                    if glass {
                        #if compiler(>=6.2)
                        if #available(macOS 26.0, *) {
                            Color.clear.glassEffect(.regular,in:shape).opacity(blur/100)
                        } else {
                            shape.fill(.ultraThinMaterial).opacity(blur/100)
                        }
                        #else
                        shape.fill(.ultraThinMaterial).opacity(blur/100)
                        #endif
                        shape.fill(.white.opacity(level/950))
                        shape.strokeBorder(LinearGradient(colors:[.white.opacity(level/180),.white.opacity(0.03),.white.opacity(level/300)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1)
                    }else{
                        shape.fill(.ultraThinMaterial)
                        shape.fill(.black.opacity(0.18))
                        shape.strokeBorder(.white.opacity(0.16),lineWidth:1)
                    }
                }else{
                    shape.fill(.ultraThinMaterial).opacity(0.48)
                    shape.fill(.black.opacity(0.16))
                    shape.strokeBorder(.white.opacity(0.10),lineWidth:1)
                }
            }
    }
}

enum ArtworkAccent {
    private static let context=CIContext(options:[.cacheIntermediates:false])
    static func extract(_ image:CGImage) async -> Color? {
        let input=CIImage(cgImage:image)
        let filter=CIFilter.areaAverage()
        filter.inputImage=input;filter.extent=input.extent
        guard let output=filter.outputImage else{return nil}
        var rgba=[UInt8](repeating:0,count:4)
        context.render(output,toBitmap:&rgba,rowBytes:4,bounds:CGRect(x:0,y:0,width:1,height:1),format:.RGBA8,colorSpace:CGColorSpaceCreateDeviceRGB())
        let color=NSColor(srgbRed:CGFloat(rgba[0])/255,green:CGFloat(rgba[1])/255,blue:CGFloat(rgba[2])/255,alpha:1)
        guard color.saturationComponent>0.08 else{return nil}
        return Color(hue:Double(color.hueComponent),saturation:min(0.72,Double(color.saturationComponent)*1.4),brightness:0.98)
    }
}

@MainActor
struct TransportCover:View {
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    private var track:Track? { player.track }
    let radius:CGFloat
    var motion=false
    @AppStorage("coverDuration") private var duration=800.0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    var body:some View{
        ZStack {
            if !reduce, let blend = player.coverBlend, player.queue.indices.contains(blend.index) {
                let incoming = player.queue[blend.index]
                let progress = blend.progress * blend.progress * (3 - 2 * blend.progress)
                ZStack {
                    SongArt(model:model,track:track,radius:radius)
                    SongArt(model:model,track:incoming,radius:radius).opacity(progress)
                }
                .animation(player.playing ? .linear(duration:0.08) : nil,value:blend.progress)
                .transition(.identity)
            } else {
                normalCover.transition(.identity)
            }
        }
    }
    private var normalCover: some View {
        ZStack {
            Group {
                if motion {MotionCover(model:model,track:track,radius:radius)}
                else {SongArt(model:model,track:track,radius:radius)}
            }
            .id(track?.id)
            .transition(reduce || disableMotion ? .identity:.asymmetric(insertion:.modifier(active:CoverTurn(angle:78),identity:CoverTurn(angle:0)),removal:.modifier(active:CoverTurn(angle:-78),identity:CoverTurn(angle:0))))
        }
        .animation(reduce || disableMotion ? nil:.easeInOut(duration:min(2,max(0.36,duration/1000))),value:track?.id)
    }
}
private struct CoverTurn:ViewModifier {
    let angle:Double
    func body(content:Content)->some View {
        content.rotation3DEffect(.degrees(angle),axis:(x:0,y:1,z:0),perspective:0.44)
            .scaleEffect(angle==0 ? 1:0.92).opacity(angle==0 ? 1:0)
    }
}

enum CoverColors {
    static func dominant(_ image:CGImage) async -> [UInt32] {
        let size=40
        var pixels=[UInt8](repeating:0,count:size*size*4)
        let drawn=pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx=CGContext(data:bytes.baseAddress,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:size,height:size))
            return true
        }
        guard drawn else{return []}
        var buckets=[Int:(n:Int,r:Int,g:Int,b:Int)]()
        for i in stride(from:0,to:pixels.count,by:4) where pixels[i+3]>220 {
            let r=Int(pixels[i]),g=Int(pixels[i+1]),b=Int(pixels[i+2])
            let key=(r>>5)*64+(g>>5)*8+(b>>5)
            let v=buckets[key] ?? (0,0,0,0)
            buckets[key]=(v.0+1,v.1+r,v.2+g,v.3+b)
        }
        return buckets.keys.sorted { a,b in
            let x=buckets[a]?.n ?? 0,y=buckets[b]?.n ?? 0
            return x==y ? a<b:x>y
        }.prefix(2).compactMap{key -> UInt32? in
            guard let v=buckets[key] else{return nil}
            let red=UInt32(v.r/v.n),green=UInt32(v.g/v.n),blue=UInt32(v.b/v.n)
            return (red << 16) | (green << 8) | blue
        }
    }
}
