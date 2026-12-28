import SwiftUI
import Combine
import NoiseCore

@MainActor
struct AudioSettingsPanel:View {
    // Position ticks are irrelevant to settings. Subscribe only to values
    // rendered here, so a large EQ layout is not rebuilt while listening.
    let player:NativePlayer
    // EQ temporarily disabled (preserved below).
    // @State private var bandIndex=0
    @State private var prefs:NativeAudioPreferences
    @State private var hasTrack:Bool
    @State private var usingPCM:Bool
    init(player:NativePlayer){
        self.player=player
        _prefs=State(initialValue:player.audioPreferences.normalized)
        _hasTrack=State(initialValue:player.track != nil)
        _usingPCM=State(initialValue:player.usingPCM)
    }
    // private var band:EqualizerState.Band{prefs.equalizer.bands[bandIndex]}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("Audio y descargas").font(.title3.bold())
                Spacer()
                if hasTrack {Text(usingPCM ? "PCM nativo":"Streaming nativo").font(.caption).foregroundStyle(.secondary)}
            }
            Toggle("Normalización",isOn:Binding(get:{prefs.normalization},set:{v in edit{$0.normalization=v}}))
            Toggle("Reproducción sin pausas",isOn:Binding(get:{prefs.gapless},set:{v in edit{$0.gapless=v}}))
            slider("Crossfade",unit:"s",value:prefs.crossfade,range:0...12,step:1){v in edit{$0.crossfade=v}}
            Text("Las mezclas usan primero los audios locales. Si falta una fuente, Nøise prepara la transición sin detener la reproducción; cuando no está lista, la canción sigue reproduciéndose normalmente.").font(.caption).foregroundStyle(.secondary)
            /* Nøise EQ — disabled temporarily for performance isolation.
            Divider()
            HStack{
                Text("Nøise EQ").font(.title3.bold())
                Spacer()
                Toggle("Activar",isOn:Binding(get:{prefs.equalizer.enabled},set:{v in edit{$0.equalizer.enabled=v}})).labelsHidden()
            }
            HStack(spacing:8){
                ForEach(["Plano","Graves","Vocal","Agudos","Suave"],id:\.self){name in Button(name){edit{$0.equalizer.preset(name)}}.buttonStyle(.bordered)}
            }
            HStack(alignment:.center,spacing:5){
                ForEach(Array(prefs.equalizer.bands.enumerated()),id:\.offset){i,b in
                    Button {
                        bandIndex=i
                    } label:{
                        VStack(spacing:7){
                            Text(String(format:"%+.0f",b.gain)).font(.caption2.monospacedDigit())
                            ZStack(alignment:.center){
                                Capsule().fill(.secondary.opacity(0.14)).frame(width:9,height:76)
                                Rectangle().fill(.secondary.opacity(0.5)).frame(width:23,height:1)
                                Circle().fill(b.enabled ? Color.accentColor:Color.secondary).frame(width:12,height:12).offset(y:CGFloat(-b.gain/12)*33)
                            }
                            Text(b.frequency>=1000 ? String(format:"%.0fk",b.frequency/1000):String(format:"%.0f",b.frequency)).font(.caption2.monospacedDigit())
                        }.frame(maxWidth:.infinity).padding(.vertical,6).background(i==bandIndex ? Color.accentColor.opacity(0.10):Color.clear,in:RoundedRectangle(cornerRadius:8))
                    }.buttonStyle(.plain)
                }
            }
            VStack(alignment:.leading,spacing:8){
                HStack{Text("Banda \(bandIndex+1)").font(.headline);Spacer();Toggle("Activa",isOn:Binding(get:{band.enabled},set:{v in edit{$0.equalizer.bands[bandIndex].enabled=v}}))}
                slider("Frecuencia",unit:"Hz",value:band.frequency,range:20...20000,step:1){v in edit{$0.equalizer.bands[bandIndex].frequency=v}}
                slider("Ganancia",unit:"dB",value:band.gain,range:-12...12,step:0.1){v in edit{$0.equalizer.bands[bandIndex].gain=v}}
                if band.type == .peaking {slider("Q",unit:"",value:band.q,range:0.1...10,step:0.1){v in edit{$0.equalizer.bands[bandIndex].q=v}}}
                slider("Volumen maestro",unit:"dB",value:prefs.equalizer.master,range:-12...6,step:0.1){v in edit{$0.equalizer.master=v}}
            }.id(bandIndex)
            Text("El ecualizador y la normalización adaptativa funcionan en archivos locales y streaming compatible. Si el formato no admite procesamiento, se conserva la reproducción normal.").font(.caption).foregroundStyle(.secondary)
            */
        }
        .onReceive(player.$audioPreferences.removeDuplicates()){prefs=$0.normalized}
        .onReceive(player.$track.map{$0 != nil}.removeDuplicates()){hasTrack=$0}
        .onReceive(player.$usingPCM.removeDuplicates()){usingPCM=$0}
    }
    private func edit(_ update:(inout NativeAudioPreferences)->Void){
        var next=player.audioPreferences.normalized;update(&next);next=next.normalized
        guard next != player.audioPreferences else{return}
        player.audioPreferences=next
    }
    private func slider(_ label:String,unit:String,value:Double,range:ClosedRange<Double>,step:Double,set:@escaping @MainActor @Sendable(Double)->Void)->some View{
        HStack(spacing:8){
            Text(label).font(.callout).frame(width:120,alignment:.leading)
            AudioCommitSlider(value:value,range:range,step:step,unit:unit,commit:set)
        }
    }
}

/// Preview the value locally while dragging. Commit once when released so
/// we do not reconfigure AVAudioEngine or persist JSON on every mouse event.
@MainActor
private struct AudioCommitSlider:View {
    let value:Double
    let range:ClosedRange<Double>
    let step:Double
    let unit:String
    let commit:@MainActor (Double)->Void
    @State private var draft:Double?
    @State private var editing=false
    var body:some View {
        HStack(spacing:8){
            Slider(value:Binding(get:{draft ?? value},set:{next in
                if editing{draft=next}else{commit(next)}
            }),in:range,step:step,onEditingChanged:{active in
                editing=active
                if !active,let final=draft{draft=nil;commit(final)}
            })
            Text(String(format:step>=1 ? "%.0f %@":"%.1f %@",draft ?? value,unit))
                .monospacedDigit().frame(width:76,alignment:.trailing)
        }
    }
}
