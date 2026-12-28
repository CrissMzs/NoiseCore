import SwiftUI
import NoiseCore

/// Native counterpart to flow-art-aura: two tones from the real cover with
/// soft paths travelling around it. PCM amplitude drives the paths; no
/// simulated audio when playback comes from AVPlayer or is paused.
@MainActor
struct ModeCoverAura:View {
    var player:NativePlayer
    let first:Color,second:Color
    let active:Bool
    @Environment(\.noiseVisualsActive) private var visualsActive
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:30).fill(LinearGradient(colors:[first.opacity(0.42),second.opacity(0.38)],startPoint:.topLeading,endPoint:.bottomTrailing)).blur(radius:20).padding(19)
            TimelineView(.animation(minimumInterval:1.0/24,paused:!visualsActive || !active || !player.playing || !player.usingPCM)){clock in
                let energy=active ? min(1,max(0,player.visualAmplitude*2.4)):0
                Canvas{context,size in
                    let center=CGPoint(x:size.width/2,y:size.height/2)
                    let radius=max(1,min(size.width,size.height)/2-10)
                    let time=clock.date.timeIntervalSinceReferenceDate
                    for ring in 0..<4 {
                        var path=Path()
                        for i in 0...144 {
                            let a=Double(i)*Double.pi/72,c=cos(a),s=sin(a)
                            // Superellipse, not a ring hidden behind the square art.
                            let base=radius*(0.80+Double(ring)*0.043)
                            let wave=energy*(sin(a*7+time*3+Double(ring)*0.7)*8+cos(a*4-time*2)*4)
                            let r=base+wave
                            let x=(c<0 ? -1:1)*pow(abs(c),0.46)*r
                            let y=(s<0 ? -1:1)*pow(abs(s),0.46)*r
                            let p=CGPoint(x:center.x+x,y:center.y+y)
                            if i==0{path.move(to:p)}else{path.addLine(to:p)}
                        }
                        path.closeSubpath()
                        let shade=ring%2==0 ? first:second
                        context.stroke(path,with:.color(shade.opacity((0.44-Double(ring)*0.065)*(0.64+energy*0.36))),lineWidth:ring==0 ? 1.5:0.9)
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

@MainActor
struct MomentAudioGlow:View {
    var player:NativePlayer
    let sky:MomentAtmosphere
    @Environment(\.noiseVisualsActive) private var visualsActive
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/24,paused:!visualsActive || !player.playing || !player.usingPCM)){_ in
            let energy=min(1,max(0,player.visualAmplitude*2.2))
            Canvas{context,size in
                let radius=max(8,min(23,size.height*0.044))
                for sun in [true,false] {
                    let opacity=sun ? sky.sunOpacity:sky.moonOpacity
                    guard opacity>0.001,energy>0.001 else{continue}
                    let elevation=sun ? sky.elevation:-sky.elevation
                    let center=CGPoint(x:max(radius+8,min(size.width-radius-8,(sun ? sky.sunX:sky.moonX)*size.width)),y:max(radius+7,size.height*0.095-elevation*5))
                    let glow=radius*(2.4+energy*2.5)
                    let tint=sun ? Color(hex:0xffe2af):Color(hex:0xc8d4ff)
                    context.fill(Path(ellipseIn:CGRect(x:center.x-glow,y:center.y-glow,width:2*glow,height:2*glow)),with:.radialGradient(Gradient(colors:[tint.opacity(opacity*energy*0.24),.clear]),center:center,startRadius:radius,endRadius:glow))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

@MainActor
struct ExpandedSessionTitle:View {
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    let accent:Color
    @State private var open=false
    @State private var prompt=""
    var body:some View {
        if player.djMode{
            Button{open.toggle()}label:{
                HStack(spacing:6){
                    PlayingNoiseMark(playing:model.djWorking).frame(width:26,height:25).foregroundStyle(accent)
                    Text("Nøise DJ").font(.headline)
                    Image(systemName:"chevron.down").font(.caption)
                }
            }.buttonStyle(.plain).help("Conversar con Nøise DJ")
                .popover(isPresented:$open,arrowEdge:.bottom){djControl}
        }else if player.flowMode{
            HStack(spacing:5){NoiseMark().frame(width:24,height:24).foregroundStyle(accent);Text("Nøise Flow").font(.headline)}
        }else if player.momentsMode{
            TimelineView(.periodic(from:Date(),by:60)){clock in
                let c=Calendar.current.dateComponents([.hour,.minute],from:clock.date)
                let sky=MomentAtmosphere(minute:(c.hour ?? 0)*60+(c.minute ?? 0),date:clock.date)
                VStack(spacing:2){Text("Nøise Moments").font(.headline);Text(LocalizedStringKey(sky.name)).font(.caption2).foregroundStyle(.white.opacity(0.78))}
            }
        }else{
            NoiseMark().frame(width:25,height:24).foregroundStyle(.white.opacity(0.75))
        }
    }
    private var djControl:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                PlayingNoiseMark(playing:model.djWorking).frame(width:28,height:28).foregroundStyle(accent)
                Text("Nøise DJ").font(.title3.bold())
                Spacer()
                Text(model.djPreferences.useDJ && model.djCredentialReady && !model.isOffline ? "Híbrido":"Offline").font(.caption).foregroundStyle(.secondary)
            }
            if let message=model.dj.history.last?.message,!message.isEmpty{Text(message).font(.callout).textSelection(.enabled)}
            if let note=model.dj.commentary?.notes.last{Text(note).font(.caption).foregroundStyle(.secondary)}
            if model.dj.awaitingAnswer==true {
                HStack{Button("Sí"){model.answerDJAsk(true)}.buttonStyle(.borderedProminent);Button("No"){model.answerDJAsk(false)}.buttonStyle(.bordered)}
                    .disabled(model.djWorking)
            }
            HStack{
                TextField("¿Qué quieres escuchar?",text:$prompt).textFieldStyle(.roundedBorder).onSubmit(send)
                if model.djWorking{ProgressView().controlSize(.small)}
                else{Button(action:send){Image(systemName:"paperplane.fill")}.disabled(prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
            }
            Toggle("Modo perpetuo",isOn:Binding(get:{model.dj.perpetual},set:{model.setDJPerpetual($0)}))
            HStack{
                Button("Conversación completa"){open=false;model.closeExpandedPlayer();model.navigate(.dj)}
                Spacer()
                Button("Detener DJ",role:.destructive){open=false;model.stopDJ()}
            }
        }.padding(18).frame(width:350)
    }
    private func send(){
        let text=prompt.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,!model.djWorking else{return}
        prompt="";model.submitDJ(text)
    }
}
