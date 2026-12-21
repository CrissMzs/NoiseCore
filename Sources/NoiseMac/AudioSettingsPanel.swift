import SwiftUI
import NoiseCore

@MainActor
struct AudioSettingsPanel:View {
    @ObservedObject var player:NativePlayer
    @State private var bandIndex=0
    private var prefs:NativeAudioPreferences{player.audioPreferences.normalized}
    private var band:EqualizerState.Band{prefs.equalizer.bands[bandIndex]}
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("Audio y descargas").font(.title3.bold())
                Spacer()
                if player.track != nil {Text(player.usingPCM ? "PCM nativo":"Streaming nativo").font(.caption).foregroundStyle(.secondary)}
            }
            Toggle("Normalización",isOn:Binding(get:{prefs.normalization},set:{v in edit{$0.normalization=v}}))
            Toggle("Reproducción sin pausas",isOn:Binding(get:{prefs.gapless},set:{v in edit{$0.gapless=v}}))
            HStack{
                Text("Crossfade")
                Spacer()
                Text(prefs.crossfade==0 ? "Desactivado":"\(Int(prefs.crossfade)) s").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value:Binding(get:{prefs.crossfade},set:{v in edit{$0.crossfade=v}}),in:0...12,step:1)
            Text("Las mezclas personalizadas y el crossfade por muestra se aplican a audios locales y descargados. Streaming remoto conserva su ruta nativa AVPlayer.").font(.caption).foregroundStyle(.secondary)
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
            }
            Text("El ecualizador y la normalización adaptativa están conectados a PCM para archivos locales y descargados. El procesamiento del streaming sin archivo preparado sigue pendiente.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func edit(_ update:(inout NativeAudioPreferences)->Void){
        var next=prefs;update(&next);player.audioPreferences=next.normalized
    }
    private func slider(_ label:String,unit:String,value:Double,range:ClosedRange<Double>,step:Double,set:@escaping @MainActor @Sendable(Double)->Void)->some View{
        HStack(spacing:8){
            Text(label).font(.callout).frame(width:120,alignment:.leading)
            Slider(value:Binding(get:{value},set:{newValue in set(newValue)}),in:range,step:step)
            Text(String(format:step>=1 ? "%.0f %@":"%.1f %@",value,unit)).monospacedDigit().frame(width:76,alignment:.trailing)
        }
    }
}
