import SwiftUI
import Combine
import NoiseCore

@MainActor
struct AIServiceSettings:View{
    let model:AppModel
    @State private var revision=0
    @State private var key=""
    @State private var status=""
    @State private var busy=false
    var body:some View{
        let _=revision
        VStack(alignment:.leading,spacing:13){
            Text("Inteligencia artificial").font(.title2.bold())
            Picker("Proveedor",selection:Binding(get:{model.djPreferences.provider},set:{v in var p=model.djPreferences;p.provider=v;model.setDJPreferences(p)})){
                ForEach(DJProvider.allCases){Text($0.label).tag($0)}
            }.pickerStyle(.segmented).disabled(busy)
            Text(model.djCredentialReady ? "Credencial cifrada guardada en el llavero de macOS.":"Configura tu propia API key para las descripciones de Nøise Data.").font(.callout).foregroundStyle(.secondary)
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
            Text("La credencial permite solicitar descripciones de Nøise Data sin enviar tu biblioteca completa.").font(.caption).foregroundStyle(.secondary)
        }.onReceive(model.$djPreferences.receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$djCredentialReady.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$account.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
    }
}

