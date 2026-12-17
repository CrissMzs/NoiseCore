import SwiftUI
import NoiseCore

@MainActor
struct BlendHeaderButton: View {
    @ObservedObject var conversation: Conversation
    var open: () -> Void
    var body: some View {
        Button(action:open) {
            HStack(spacing:6) {
                ZStack {
                    Circle().stroke(.primary,lineWidth:1.5).frame(width:13,height:13).offset(x:-4)
                    Circle().stroke(.primary,lineWidth:1.5).frame(width:13,height:13).offset(x:4)
                }.frame(width:23,height:21)
                Text("Blend")
                if conversation.blendState?.status == .invited { Circle().fill(.red).frame(width:7,height:7) }
            }
        }.buttonStyle(.bordered).help("Nøise Blend")
    }
}
@MainActor
struct BlendPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var conversation: Conversation
    let peerName: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var consent: BlendAction?
    @State private var animate = false
    var body: some View {
        VStack(spacing:20) {
            HStack {
                Text("Nøise Blend").font(.headline)
                Spacer()
                Button{dismiss()} label:{Image(systemName:"xmark.circle.fill").font(.title2)}.buttonStyle(.plain)
            }
            ZStack {
                Circle().fill(model.color.gradient).frame(width:112,height:112)
                    .offset(x:animate ? -25 : -58)
                Circle().fill(Color.indigo.gradient).frame(width:112,height:112)
                    .offset(x:animate ? 25 : 58).blendMode(.screen)
                Image(systemName:"waveform").font(.system(size:35,weight:.medium)).foregroundStyle(.white.opacity(0.9))
            }.frame(height:150)
                .animation(reduceMotion ? nil : .easeInOut(duration:1.3),value:animate)
                .onAppear{animate=true}
            if let state=conversation.blendState {
                switch state.status {
                case .new,.cancelled,.rejected:
                    title("Dos gustos. Una playlist.","Invita a \(peerName) a combinar su ADN musical. Solo se creará si ambos aceptan.")
                    Button("Enviar invitación"){consent = .invite}.buttonStyle(.borderedProminent)
                case .waiting:
                    title("Esperando a \(peerName)","La invitación está pendiente de su confirmación.")
                    Button("Cancelar invitación",role:.destructive){perform(.cancel)}.buttonStyle(.bordered)
                case .invited:
                    title("\(peerName) te invitó a un Blend","Al aceptar, se combinará tu selección de música con la suya.")
                    HStack {
                        Button("Rechazar",role:.destructive){perform(.reject)}.buttonStyle(.bordered)
                        Button("Aceptar invitación"){consent = .accept}.buttonStyle(.borderedProminent)
                    }
                case .ready:
                    title("Su Blend está listo","\(state.tracks.count) canciones seleccionadas por sus gustos.")
                    Button("Abrir playlist"){openPlaylist(state)}.buttonStyle(.borderedProminent)
                case .insufficient:
                    title("Aún estamos aprendiendo","Escuchen más música o guarden favoritos antes de crear el Blend.")
                    Button("Volver a consultar"){Task{await conversation.refreshBlend()}}
                }
            }else{
                title("Dos gustos. Una playlist.","Consultando la invitación con \(peerName).")
                Button("Actualizar"){Task{await conversation.refreshBlend()}}
            }
            if conversation.blendLoading {ProgressView().controlSize(.small)}
            if let error=conversation.blendError {Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)}
            Text("Se envían únicamente los identificadores de las canciones seleccionadas, no tus estadísticas privadas.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(30).frame(width:440)
            .disabled(conversation.blendLoading)
            .task{await conversation.refreshBlend()}
            .confirmationDialog("¿Compartir tu selección para Blend?",isPresented:Binding(get:{consent != nil},set:{if !$0{consent=nil}}),titleVisibility:.visible){
                Button(consent == .accept ? "Aceptar" : "Invitar"){if let action=consent{consent=nil;perform(action)}}
                Button("Cancelar",role:.cancel){consent=nil}
            } message:{Text("Se necesita el consentimiento de ambos usuarios. Solo se comparte la selección de identificadores de canciones.")}
    }
    private func title(_ headline:String,_ description:String)->some View {
        VStack(spacing:8) {
            Text(headline).font(.title2.bold()).multilineTextAlignment(.center)
            Text(description).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }
    private func perform(_ action:BlendAction){
        guard model.account?.id==conversation.uid else{return}
        let catalog=model.catalog,favorites=model.library.favorites
        Task {await conversation.changeBlend(action,catalog:catalog,favorites:favorites)}
    }
    private func openPlaylist(_ state:BlendState){
        guard model.account?.id==conversation.uid, state.status == .ready, let id=state.id else{return}
        if model.playlist(id)==nil {
            let pool=Set(model.catalog.filter{$0.visible != false && !$0.isLocal && $0.source != nil}.map(\.id))
            let tracks=state.tracks.filter{pool.contains($0)}
            guard !tracks.isEmpty else {model.notification="No hay canciones del Blend disponibles todavía en tu catálogo.";return}
            let own=(try? model.store.read(SocialDirectory.self,name:"friends"))?.profile.name ?? "Tú"
            let name=String(("Blend · "+own+" × "+peerName).prefix(70))
            model.edit(LibraryOperation(.createBlend,target:id,text:name,trackIDs:tracks))
        }
        if model.playlist(id) != nil{model.navigate(.playlist(id));dismiss()}
    }
}
