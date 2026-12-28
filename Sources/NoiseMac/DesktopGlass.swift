import SwiftUI
import Combine
import AppKit
import AVKit
import AVFoundation
import NoiseCore

/// One system-composited blur for the entire browsing window, not one
/// expensive visual effect per row. Actual desktop colors remain visible.
@MainActor
struct DesktopGlassBackdrop:View{
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.noiseWindowContentActive) private var contentActive
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    var body:some View{
        ZStack {
            if reduceTransparency || lowPower {
                Color(hex:0x191b20)
            }else{
                DesktopWindowMaterial(active:contentActive && visualsActive)
                Color.black.opacity(0.48)
                LinearGradient(colors:[.white.opacity(0.035),.clear,.black.opacity(0.17)],startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange).receive(on:RunLoop.main)){_ in
                lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}
@MainActor
private struct DesktopWindowMaterial:NSViewRepresentable{
    let active:Bool
    func makeNSView(context:Context)->NSVisualEffectView{
        let view=NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.appearance=NSAppearance(named:.darkAqua)
        view.state=active ? .active:.inactive
        return view
    }
    func updateNSView(_ view:NSVisualEffectView,context:Context){
        view.state=active ? .active:.inactive
    }
}

/// All visible cards use the same inexpensive translucent fill and hairline.
/// Reduced transparency uses a solid equivalent.
struct DesktopGlassCard:ViewModifier{
    var radius:CGFloat=13
    var strength:Double=0.065
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content:Content)->some View{
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        content.background{
            ZStack{
                shape.fill(reduceTransparency ? Color(hex:0x292c33):Color.white.opacity(strength))
                shape.strokeBorder(.white.opacity(0.10),lineWidth:1)
            }
        }
    }
}
extension View{
    func desktopGlassCard(radius:CGFloat=13,strength:Double=0.065)->some View{
        modifier(DesktopGlassCard(radius:radius,strength:strength))
    }
}

struct DesktopPillButtonStyle:ButtonStyle{
    var prominent=false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        configuration.label.font(.system(size:11,weight:.medium)).lineLimit(1)
            .padding(.horizontal,10).padding(.vertical,6)
            .foregroundStyle(Color.white.opacity(enabled ? 0.95:0.40))
            .background(Color.white.opacity(configuration.isPressed ? 0.24:prominent ? 0.20:0.08),in:Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.09),lineWidth:1))
            .contentShape(Capsule())
    }
}

/// The standard SwiftUI Slider is retained for accessibility and pointer
/// interactions. The native Liquid Glass bezel is used only on supported
/// SDK/OS pairs; older macOS versions retain a lightweight translucent track.
struct DesktopSliderBezel:ViewModifier{
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content:Content)->some View{
        #if compiler(>=6.2)
        if #available(macOS 26.0,*),!reduceTransparency,!ProcessInfo.processInfo.isLowPowerModeEnabled{
            content.padding(.horizontal,3).padding(.vertical,1)
                .glassEffect(.regular,in:Capsule())
        }else{
            content.padding(.horizontal,3).padding(.vertical,1)
        }
        #else
        content.padding(.horizontal,3).padding(.vertical,1)
        #endif
    }
}

/// Explicitly drawn ring, so even accessibility or system ProgressView
/// tinting cannot make the loading indicator disappear on the play button.
struct TransportLoadingRing:View{
    let stroke:Color
    let diameter:CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noiseVisualsActive) private var active
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var spinning=false
    var body:some View{
        ZStack{
            Circle().stroke(stroke.opacity(0.25),lineWidth:2)
            Circle().trim(from:0.05,to:0.78).stroke(stroke,style:StrokeStyle(lineWidth:2,lineCap:.round))
                .rotationEffect(.degrees(spinning ? 360:0))
        }.frame(width:diameter,height:diameter)
            .onAppear{update()}
            .onChange(of:active){_,_ in update()}
            .onChange(of:reduceMotion || disableMotion){_,_ in update()}
            .accessibilityLabel("Cargando canción")
    }
    private func update(){
        withAnimation(nil){spinning=false}
        if active && !reduceMotion && !disableMotion{
            withAnimation(.linear(duration:0.85).repeatForever(autoreverses:false)){spinning=true}
        }
    }
}

/// AirPlay for AVPlayer uses the system's real route selection UI. Nøise's
/// PCM engine can continue using the macOS default output (including an
/// AirPlay device configured in Sound). The explicit AVPlayer mode avoids
/// silently discarding a committed mix when opening the route picker.
@MainActor
struct DesktopAirPlayControl:View{
    let player:NativePlayer
    let color:Color
    @State private var open=false
    @State private var enabled=false
    var body:some View{
        Group{
            if enabled{
                HStack(spacing:0){
                    MacAirPlayPicker(player:player.airPlayPlayer)
                        .frame(width:29,height:30)
                        .accessibilityIdentifier("noise.airplay")
                    Button{player.setAirPlayMode(false)}label:{
                        Image(systemName:"xmark.circle").font(.system(size:11)).foregroundStyle(color)
                            .frame(width:16,height:28)
                    }.buttonStyle(.plain).help("Volver al motor local")
                        .accessibilityLabel("Desactivar modo AirPlay")
                }
            }else{
                Button{open.toggle()}label:{
                    Image(systemName:"airplayaudio").font(.system(size:16,weight:.medium))
                        .foregroundStyle(color).frame(width:29,height:30)
                }.buttonStyle(.plain)
                    .help("AirPlay y salida de audio")
                    .accessibilityIdentifier("noise.airplay")
                    .popover(isPresented:$open,arrowEdge:.bottom){
                        VStack(alignment:.leading,spacing:12){
                            Text("AirPlay").font(.headline)
                            Text("Usa el selector de Apple. Las mezclas y Nøise K se suspenden mientras esta salida esté activa.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            Button("Activar AirPlay"){player.setAirPlayMode(true);open=false}.buttonStyle(.borderedProminent)
                            Divider()
                            Button("Salida de sonido del Mac"){
                                if let url=URL(string:"x-apple.systempreferences:com.apple.Sound-Settings.extension"){
                                    NSWorkspace.shared.open(url)
                                }
                                open=false
                            }.buttonStyle(.plain)
                        }.padding(14).frame(width:260)
                    }
            }
        }.onReceive(player.$airPlayMode.removeDuplicates()){enabled=$0}
    }

}
@MainActor
private struct MacAirPlayPicker:NSViewRepresentable{
    let player:AVPlayer
    func makeNSView(context:Context)->AVRoutePickerView{
        let view=AVRoutePickerView(frame:.zero)
        view.player=player
        view.isRoutePickerButtonBordered=false
        view.toolTip="Seleccionar dispositivo AirPlay"
        return view
    }
    func updateNSView(_ view:AVRoutePickerView,context:Context){
        if view.player !== player{view.player=player}
    }
}
