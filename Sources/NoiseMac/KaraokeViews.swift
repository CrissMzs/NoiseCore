import SwiftUI
import NoiseCore

@MainActor
final class KaraokeCoordinator:ObservableObject {
    @Published private(set) var installed = false
    @Published private(set) var installing = false
    @Published private(set) var progress:Double?
    @Published private(set) var status = ""
    @Published private(set) var active:URL?
    @Published var voice = 0.0
    private var backing:URL?
    private var file = URL(fileURLWithPath:"/")
    private var folder = URL(fileURLWithPath:"/")
    private var operation:Task<Void,Never>?
    private var ticket = UUID()
    func configure(root:URL,store:OfflineStore) {
        cancel()
        active = nil
        backing = nil
        file = root.appendingPathComponent("Models/UVR_MDXNET_9482.onnx")
        folder = store.root.appendingPathComponent("karaoke")
        installed = FileManager.default.fileExists(atPath:file.path)
    }
    func mix(for url:URL) -> (URL,Double)? {
        guard active == url, let backing else { return nil }
        return (backing,voice)
    }
    private func destination(_ url:URL) -> URL {
        let stamp = try? url.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey])
        let identity = url.path+"|"+String(stamp?.fileSize ?? 0)+"|"+String(stamp?.contentModificationDate?.timeIntervalSince1970 ?? 0)
        return folder.appendingPathComponent(OfflineStore.digest(identity)+".caf")
    }
    func ready(_ source:URL) -> Bool { FileManager.default.fileExists(atPath:destination(source).path) }
    func toggle(_ source:URL) {
        if active == source { active=nil;backing=nil }
        else if ready(source) { backing=destination(source);voice=0;active=source }
    }
    func remove(_ url:URL) {
        if active == url { toggle(url) }
        do { try FileManager.default.removeItem(at:destination(url));status = "Copia eliminada." }
        catch { status = error.localizedDescription }
    }
    func cancel() {
        ticket = UUID()
        operation?.cancel()
        operation=nil;progress=nil;installing=false;status=""
    }
    func install() {
        guard operation == nil else { return }
        let id = UUID(), model = file
        ticket=id;installing=true;status="Descargando y verificando modelo…"
        operation = Task {
            do {
                try await KaraokeEngine.install(to:model)
                guard ticket == id else { return }
                installed=true
                status="Modelo disponible sin conexión."
            } catch { if ticket == id { status=error.localizedDescription } }
            if ticket == id { operation=nil;installing=false }
        }
    }
    func prepare(_ source:URL,title:String) {
        guard installed, operation == nil else { return }
        let id=UUID(), model=file, target=destination(source)
        ticket=id;progress=0;status="Procesando · "+title
        operation = Task(priority:.utility) {
            do {
                try await KaraokeEngine.render(source:source,model:model,destination:target) { [weak self] fraction in
                    Task { @MainActor in
                        guard let self,self.ticket==id,self.operation != nil else { return }
                        self.progress=fraction
                    }
                }
                guard ticket==id else { return }
                status="Lista · "+title
            } catch { if ticket==id { status="No se pudo separar la voz. "+error.localizedDescription } }
            if ticket==id { operation=nil;progress=nil }
        }
    }
}

@MainActor
struct KaraokeButton:View {
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    @ObservedObject var service:KaraokeCoordinator
    @State private var open=false
    var body:some View {
        if service.installed,player.track != nil {
            Button { open.toggle() } label: {
                Label("Nøise K",systemImage:"mic.fill").font(.caption.bold()).padding(8)
                    .background(.ultraThinMaterial,in:Capsule())
            }.buttonStyle(.plain).popover(isPresented:$open) {
                KaraokePanel(model:model,player:player,service:service).padding().frame(width:320)
            }
        }
    }
}

@MainActor
struct KaraokePanel:View {
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    @ObservedObject var service:KaraokeCoordinator
    @State private var source:URL?
    @State private var ready=false
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("Nøise K · Beta").font(.title3.bold())
            if !service.installed {
                Text("Instala el modelo MDX de 30 MB. La separación se procesa en este Mac con canciones locales o descargadas de hasta seis minutos.").font(.callout)
                if !service.installing {
                    Button("Instalar modelo") { service.install() }.disabled(model.isOffline)
                }
            } else if let source,let song=player.track {
                Text(song.title).lineLimit(1)
                if ready {
                    Toggle("Separar voz",isOn:Binding(get:{service.active==source},set:{ _ in service.toggle(source) }))
                    if service.active==source {
                        HStack {
                            Text("Voz")
                            Slider(value:$service.voice,in:0...1)
                            Text("\(Int(service.voice*100)) %").monospacedDigit()
                        }
                        if !player.usingPCM { Text("Se aplicará en reproducción PCM local.").font(.caption) }
                    }
                    Button("Eliminar copia local") { service.remove(source);ready=service.ready(source) }
                } else if song.duration > 360 {
                    Text("Esta pista supera los seis minutos.")
                } else if service.progress == nil {
                    Button("Preparar instrumental") { service.prepare(source,title:song.title) }
                }
            } else {
                Text("Selecciona una canción local o descargada.").font(.callout)
            }
            if let value=service.progress { ProgressView(value:value) }
            if !service.status.isEmpty { Text(service.status).font(.caption).foregroundStyle(.secondary) }
            if service.installing || service.progress != nil { Button("Cancelar") { service.cancel() } }
        }
        .task(id:(player.track?.id ?? "")+String(model.downloadIDs.count)+String(service.installed)+String(service.progress != nil)) {
            source = player.track.flatMap { model.localAudio($0) }
            ready = source.map { service.ready($0) } ?? false
        }
    }
}
