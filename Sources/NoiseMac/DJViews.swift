import SwiftUI
import NoiseCore

@MainActor
struct DJView:View{
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    @State private var prompt=""
    @State private var confirmClear=false
    var body:some View{
        VStack(alignment:.leading,spacing:19){
            HStack(spacing:12){
                NoiseMark().frame(width:48,height:48).foregroundStyle(model.color)
                VStack(alignment:.leading){Text("Nøise DJ").font(.largeTitle.bold());Text(model.djStatus.isEmpty ? "Tu música en conversación":model.djStatus).font(.callout).foregroundStyle(.secondary)}
                Spacer()
                if player.djMode{Button("Detener DJ"){model.stopDJ()}.buttonStyle(.bordered)}
                Menu{Button("Limpiar historial",role:.destructive){confirmClear=true};Button("Configurar IA"){model.settings=true}}label:{Image(systemName:"ellipsis.circle").font(.title2)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
            }
            Toggle("Modo perpetuo",isOn:Binding(get:{model.dj.perpetual},set:{model.setDJPerpetual($0)})).toggleStyle(.switch)
            if model.dj.history.isEmpty{
                VStack(alignment:.leading,spacing:8){
                    ForEach(["Pon mis canciones favoritas","Mi top de esta semana","Sorpréndeme","Algo parecido a esta canción"],id:\.self){suggestion in
                        Button(suggestion){model.submitDJ(suggestion)}.buttonStyle(.bordered).disabled(model.djWorking)
                    }
                }
            }
            ForEach(model.dj.history){turn in
                VStack(alignment:.leading,spacing:11){
                    HStack{Spacer();Text(turn.prompt).padding(10).background(model.color.opacity(0.14),in:RoundedRectangle(cornerRadius:13))}
                    HStack(alignment:.top,spacing:11){
                        NoiseMark().frame(width:25,height:36).foregroundStyle(model.color)
                        VStack(alignment:.leading,spacing:8){
                            Text(turn.message).textSelection(.enabled)
                            Text(turn.local ? "Modo offline":"Modo híbrido").font(.caption).foregroundStyle(.secondary)
                            ForEach(turn.rows.compactMap{model.track($0)}){track in
                                HStack(spacing:9){
                                    SongArt(model:model,track:track,radius:5).frame(width:34,height:34)
                                    VStack(alignment:.leading){Text(track.title).font(.callout.weight(.semibold)).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                    Spacer()
                                    if player.track?.id==track.id{Image(systemName:"waveform").foregroundStyle(model.color)}
                                }
                            }
                        }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:13))
                    }
                }
            }
            if model.dj.awaitingAnswer==true{HStack{Button("Sí"){model.answerDJAsk(true)}.buttonStyle(.borderedProminent);Button("No"){model.answerDJAsk(false)}.buttonStyle(.bordered)}.disabled(model.djWorking)}
            HStack{
                TextField("¿Qué quieres escuchar?",text:$prompt).textFieldStyle(.roundedBorder).onSubmit(send)
                if model.djWorking{ProgressView().controlSize(.small)}
                else{Button(action:send){Image(systemName:"paperplane.fill")}.buttonStyle(.borderedProminent).disabled(prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
            }
        }.confirmationDialog("¿Limpiar la conversación del DJ?",isPresented:$confirmClear){Button("Limpiar historial",role:.destructive){model.clearDJ()}}
    }
    private func send(){guard !model.djWorking,!prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return};let value=prompt;prompt="";model.submitDJ(value)}
}
@MainActor
struct DJServiceSettings:View{
    @ObservedObject var model:AppModel
    @State private var key=""
    @State private var status=""
    @State private var busy=false
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Inteligencia artificial").font(.title2.bold())
            Picker("Proveedor",selection:Binding(get:{model.djPreferences.provider},set:{v in var p=model.djPreferences;p.provider=v;model.setDJPreferences(p)})){
                ForEach(DJProvider.allCases){Text($0.label).tag($0)}
            }.pickerStyle(.segmented).disabled(busy)
            Toggle("Usar IA para DJ",isOn:Binding(get:{model.djPreferences.useDJ},set:{v in var p=model.djPreferences;p.useDJ=v;model.setDJPreferences(p)}))
            Text(model.djCredentialReady ? "Credencial cifrada guardada en el llavero de macOS.":"Configura tu propia API key para usar el modo híbrido.").font(.callout).foregroundStyle(.secondary)
            SecureField("API key de "+model.djPreferences.provider.label,text:$key).textFieldStyle(.roundedBorder).disabled(model.account==nil || busy)
            HStack{
                Button("Conectar"){let value=key;key="";busy=true;status=""
                    Task{defer{busy=false};do{try await model.sealDJKey(value);status="Conectado."}catch{status=error.localizedDescription}}
                }.buttonStyle(.borderedProminent).disabled(busy || key.isEmpty || model.account==nil)
                if model.djCredentialReady{Button("Desconectar",role:.destructive){model.removeDJKey()}.buttonStyle(.bordered).disabled(busy)}
                if busy{ProgressView().controlSize(.small)}
            }
            if model.account==nil{Text("Inicia sesión para conectar el relay de IA.").font(.caption).foregroundStyle(.secondary)}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
            Text("Solo se envían tu petición y el contexto anterior de la conversación, nunca el catálogo ni las estadísticas.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
