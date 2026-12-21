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
    @AppStorage("liquidGlass") private var level=55.0
    @AppStorage("liquidGlassBlur") private var blur=65.0
    @AppStorage("dynamicPlayerColor") private var dynamic=false
    @State private var expanded=false
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Toggle("Color del reproductor según la portada",isOn:$dynamic)
            Toggle("Reloj de 24 horas en modo carro",isOn:$clock24)
            HStack{Text("Animación de portada");Spacer();Text("\(Int(duration)) ms").monospacedDigit()}
            Slider(value:$duration,in:480...2000,step:20)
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

struct PlayerGlass:ViewModifier {
    let moments:Bool
    @AppStorage("useLiquidGlass") private var enabled=false
    @AppStorage("liquidGlass") private var level=55.0
    @AppStorage("liquidGlassBlur") private var blur=65.0
    @Environment(\.accessibilityReduceTransparency) private var reduce
    func body(content:Content)->some View {
        let glass=enabled && level>0
        let shape=RoundedRectangle(cornerRadius:22,style:.continuous)
        content.padding(glass || moments ? 14:0)
            .background{
                if glass || moments {
                    if reduce {shape.fill(.black.opacity(0.94))}
                    else if glass {
                        shape.fill(.ultraThinMaterial).opacity(blur/100)
                        shape.fill(.white.opacity(level/950))
                        shape.strokeBorder(LinearGradient(colors:[.white.opacity(level/180),.white.opacity(0.03),.white.opacity(level/300)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1)
                    }else{shape.fill(.ultraThinMaterial)}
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
    let track:Track?
    let radius:CGFloat
    var motion=false
    @AppStorage("coverDuration") private var duration=800.0
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body:some View{
        ZStack {
            Group {
                if motion {MotionCover(model:model,track:track,radius:radius)}
                else {SongArt(model:model,track:track,radius:radius)}
            }
            .id(track?.id)
            .transition(reduce ? .identity:.asymmetric(insertion:.modifier(active:CoverTurn(angle:78),identity:CoverTurn(angle:0)),removal:.modifier(active:CoverTurn(angle:-78),identity:CoverTurn(angle:0))))
        }
        .animation(reduce ? nil:.easeInOut(duration:min(2,max(0.48,duration/1000))),value:track?.id)
    }
}
private struct CoverTurn:ViewModifier {
    let angle:Double
    func body(content:Content)->some View {
        content.rotation3DEffect(.degrees(angle),axis:(x:0,y:1,z:0),perspective:0.44)
            .scaleEffect(angle==0 ? 1:0.92).opacity(angle==0 ? 1:0)
    }
}
