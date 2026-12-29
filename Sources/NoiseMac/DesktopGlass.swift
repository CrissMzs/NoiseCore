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
    @AppStorage("noiseLiveDesktopBlur") private var liveBlur=false
    var body:some View{
        ZStack {
            if reduceTransparency || lowPower || !liveBlur {
                Color(hex:0x191b20)
                LinearGradient(colors:[.white.opacity(0.035),.clear,.black.opacity(0.17)],startPoint:.topLeading,endPoint:.bottomTrailing)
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

/// A small white progress track without a glass bezel. Only the thumb
/// and track are drawn; the larger hit target preserves precise scrubbing.
struct DesktopScrubSlider:View{
    @Binding var value:Double
    let range:ClosedRange<Double>
    let enabled:Bool
    let onEditingChanged:(Bool)->Void
    @State private var editing=false
    var body:some View{
        GeometryReader{geometry in
            let usable=max(1,geometry.size.width-10)
            let ratio=max(0,min(1,(value-range.lowerBound)/max(0.001,range.upperBound-range.lowerBound)))
            ZStack(alignment:.leading){
                Capsule().fill(Color.white.opacity(0.22)).frame(height:3).padding(.horizontal,5)
                Capsule().fill(Color.white.opacity(0.8)).frame(width:usable*CGFloat(ratio),height:3).padding(.leading,5)
                Circle().fill(.white).frame(width:10,height:10).offset(x:usable*CGFloat(ratio))
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                .onChanged{drag in
                    if !editing{editing=true;onEditingChanged(true)}
                    value=position(drag.location.x,width:usable)
                }.onEnded{drag in
                    guard editing else{return}
                    value=position(drag.location.x,width:usable)
                    onEditingChanged(false);editing=false
                })
        }
        .frame(height:18)
        .opacity(enabled ? 1:0.45)
        .allowsHitTesting(enabled)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Posición de reproducción")
        .accessibilityValue(durationLabel(value))
        .accessibilityAdjustableAction{direction in
            guard enabled else{return}
            switch direction{
            case .increment:value=min(range.upperBound,value+5)
            case .decrement:value=max(range.lowerBound,value-5)
            @unknown default:break
            }
        }
    }
    private func position(_ x:CGFloat,width:CGFloat)->Double{
        let ratio=Double(max(0,min(1,(x-5)/width)))
        return range.lowerBound+(range.upperBound-range.lowerBound)*ratio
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
