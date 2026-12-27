import SwiftUI
import Combine
import NoiseCore

@MainActor
final class KaraokeCoordinator:ObservableObject {
    @Published private(set) var installed = false
    @Published private(set) var runtimeAvailable=false
    @Published private(set) var checkingInstallation=false
    @Published private(set) var installing = false
    @Published private(set) var progress:Double?
    @Published private(set) var status = ""
    @Published private(set) var active:URL?
    @Published var voice = 0.0
    @Published private(set) var queue = KaraokeQueue()
    @Published private(set) var completed = 0
    @Published private(set) var processing:String?
    private var disk:OfflineStore?
    var resolve:((String)->URL?)?
    var requestSource:((String)->Bool)?
    var retrySource:((String)->Void)?
    var cancelSource:((String)->Void)?
    var discardSource:((URL)->Void)?
    var onPreparedChange:(()->Void)?
    private var backing:URL?
    private var file = URL(fileURLWithPath:"/")
    private var folder = URL(fileURLWithPath:"/")
    private var operation:Task<Void,Never>?
    private var ticket = UUID()
    private var installationCheck:Task<Void,Never>?
    private var installationID=UUID()
    private var draining:Task<Void,Never>?
    private var drainID=UUID()
    func configure(root:URL,store:OfflineStore) {
        cancel()
        disk=store
        queue=(try? store.read(KaraokeQueue.self,name:"karaoke-queue")) ?? KaraokeQueue()
        active = nil
        backing = nil
        file = root.appendingPathComponent("Models/UVR_MDXNET_9482.onnx")
        folder = store.root.appendingPathComponent("karaoke")
        installed=false;runtimeAvailable=false;checkingInstallation=true
        installationCheck?.cancel()
        installationID=UUID();let check=installationID,model=file
        installationCheck=Task{
            let result=await Task.detached(priority:.utility){(KaraokeEngine.runtimeAvailable,KaraokeEngine.modelAvailable(at:model))}.value
            guard installationID==check,!Task.isCancelled else{return}
            runtimeAvailable=result.0;installed=result.0 && result.1;checkingInstallation=false
            if !runtimeAvailable{status="Nøise K: ejecuta la aplicación macOS empaquetada para disponer de ONNX Runtime."}
            else if !result.1,FileManager.default.fileExists(atPath:model.path){status="El modelo guardado no es válido. Reinstálalo."}
            pump()
        }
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
    func preparedURL(_ source:URL)->URL? {
        let local=destination(source),received=local.deletingPathExtension().appendingPathExtension("mp3")
        return [local,received].first { FileManager.default.fileExists(atPath:$0.path) }
    }
    func ready(_ source:URL) -> Bool { preparedURL(source) != nil }
    func saveReceived(_ temporary:URL,source:URL)throws {
        guard KaraokeEngine.validBacking(temporary,for:source) else{throw NoiseError.invalidFile}
        let target=destination(source).deletingPathExtension().appendingPathExtension("mp3")
        try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if FileManager.default.fileExists(atPath:target.path){return}
        try FileManager.default.moveItem(at:temporary,to:target)
        completed+=1;onPreparedChange?()
    }
    func toggle(_ source:URL) {
        if active == source { active=nil;backing=nil }
        else if let prepared=preparedURL(source) {
            guard KaraokeEngine.validBacking(prepared,for:source)else{status="El instrumental guardado no coincide con la duración de la pista. Elimina la copia y vuelve a prepararla.";return}
            backing=prepared;voice=0;active=source
        }
    }
    func remove(_ url:URL) {
        if active == url { toggle(url) }
        do { for file in [destination(url),destination(url).deletingPathExtension().appendingPathExtension("mp3")] where FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)};discardSource?(url);status = "Copia eliminada.";completed+=1;onPreparedChange?() }
        catch { status = error.localizedDescription }
    }
    func cancel() {
        ticket = UUID()
        if let previous=operation{
            previous.cancel()
            let prior=draining,id=UUID();drainID=id
            draining=Task{[weak self] in
                _ = await prior?.value
                await previous.value
                guard let self,self.drainID==id else{return}
                self.draining=nil;self.pump()
            }
        }
        operation=nil;processing=nil;progress=nil;installing=false;status=""
    }
    func install() {
        guard operation == nil,draining==nil,!checkingInstallation,runtimeAvailable else { return }
        let id = UUID(), model = file
        ticket=id;installing=true;status="Descargando y verificando modelo…"
        operation = Task {
            do {
                try await KaraokeEngine.install(to:model)
                guard ticket == id else { return }
                installed=true
                status="Modelo disponible sin conexión."
            } catch { if ticket == id { status=error.localizedDescription } }
            if ticket == id { operation=nil;installing=false;pump() }
        }
    }
    func enqueue(_ song:Track) {
        var copy=queue
        guard copy.add(song) else { status="Ya está en cola o se alcanzó el límite de 30 pistas.";return }
        commit(copy)
    }
    func pause() {
        var copy=queue
        copy.paused.toggle()
        if copy.paused { cancel();for job in copy.jobs{cancelSource?(job.id)} }
        commit(copy)
    }
    func drop(_ id:String) {
        cancelSource?(id)
        if id==processing { cancel() }
        var copy=queue
        copy.remove(id)
        commit(copy)
    }
    func retry(_ id:String) {
        retrySource?(id)
        var copy=queue
        copy.mark(id,failed:false)
        commit(copy)
    }
    private func commit(_ copy:KaraokeQueue) {
        do {
            try disk?.write(copy,name:"karaoke-queue")
            queue=copy
            pump()
        } catch { status=error.localizedDescription }
    }
    func reportSourceError(_ message:String){status=message}
    func sourceCancelled(_ id:String){
        guard queue.jobs.contains(where:{$0.id==id}),resolve?(id)==nil else{return}
        var copy=queue;copy.mark(id,failed:true);commit(copy)
    }
    func pump() {
        guard installed,operation==nil,draining==nil,!queue.paused else{return}
        var deferred=false
        for job in queue.jobs where !job.failed {
            if let source=resolve?(job.id) {
                if ready(source){drop(job.id);return}
                processing=job.id;prepare(source,title:job.title);return
            }
            if requestSource?(job.id)==true{deferred=true;continue}
            status="No se encuentra el archivo de "+job.title
            var copy=queue;copy.mark(job.id,failed:true);commit(copy);return
        }
        if deferred{status="Preparando audio local. La cola se conserva sin conexión."}
    }
    private func prepare(_ source:URL,title:String) {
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
            if ticket==id,let job=processing {
                operation=nil;progress=nil;processing=nil
                var copy=queue
                if ready(source) { copy.remove(job);completed+=1;onPreparedChange?() }
                else { copy.mark(job,failed:true) }
                commit(copy)
            }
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
        if player.track != nil {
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
    let model:AppModel
    @State private var environmentRevision=0
    @State private var environmentKey=""
    let player:NativePlayer
    @ObservedObject var service:KaraokeCoordinator
    @State private var song:Track?
    @State private var usingPCM:Bool
    init(model:AppModel,player:NativePlayer,service:KaraokeCoordinator){
        self.model=model;self.player=player;self.service=service
        _song=State(initialValue:player.track)
        _usingPCM=State(initialValue:player.usingPCM)
    }
    @State private var source:URL?
    @State private var ready=false
    private var sourceKey:String{(song?.id ?? "")+String(model.downloadIDs.contains(song?.id ?? ""))+String(service.installed)+String(service.completed)+model.karaokeSourceRevision.uuidString}
    var body:some View {
        let _=environmentRevision
        VStack(alignment:.leading,spacing:10) {
            Text("Nøise K").font(.title3.bold())
            if service.checkingInstallation && !ready{
                ProgressView("Comprobando motor y modelo…").controlSize(.small)
            } else if !service.runtimeAvailable && !ready{
                if source != nil,let song{KaraokeReceiveButton(model:model,relay:model.karaokeRelay,song:song)}
                Text("El motor ONNX no está incluido en esta compilación de desarrollo. Abre Nøise.app generado con scripts/build-app.sh.").font(.callout)
            } else if !service.installed && !ready {
                if source != nil,let song{KaraokeReceiveButton(model:model,relay:model.karaokeRelay,song:song)}
                Text("Instala el modelo MDX de 30 MB. La separación se procesa en este Mac con canciones de hasta seis minutos, utilizando primero cualquier archivo local.").font(.callout)
                if !service.installing {
                    Button("Instalar modelo") { service.install() }.disabled(model.isOffline)
                }
            } else if let source,let song {
                Text(song.title).lineLimit(1)
                if ready {
                    Toggle("Separar voz",isOn:Binding(get:{service.active==source},set:{ _ in service.toggle(source);player.activateLocalVoiceProcessing() }))
                        .disabled(model.share.active)
                    if service.active==source {
                        HStack {
                            Text("Voz")
                            Slider(value:$service.voice,in:0...1)
                            Text("\(Int(service.voice*100)) %").monospacedDigit()
                        }
                        if !usingPCM { Text("Se aplicará en reproducción PCM local.").font(.caption) }
                    }
                    Button("Eliminar copia local") { service.remove(source);ready=service.ready(source) }
                } else if song.duration > 360 {
                    Text("Esta pista supera los seis minutos.")
                } else if !service.queue.jobs.contains(where:{$0.id==song.id}) {
                    Button(service.progress == nil ? "Preparar instrumental" : "Añadir a la cola") { service.enqueue(song) }
                    KaraokeReceiveButton(model:model,relay:model.karaokeRelay,song:song)
                }
            } else if let song,!song.isLocal,song.duration>0,song.duration<=360 {
                Text("Nøise K prepara una copia de trabajo sin añadir la canción a tus descargas. Se conserva con el instrumental para escuchar sin conexión.").font(.callout).foregroundStyle(.secondary)
                if !service.queue.jobs.contains(where:{$0.id==song.id}) {
                    Button("Preparar instrumental"){service.enqueue(song)}.buttonStyle(.borderedProminent).disabled(model.share.active)
                }else{
                    Text("Preparando audio local").font(.caption).foregroundStyle(.secondary)
                    if service.queue.jobs.contains(where:{$0.id==song.id && $0.failed}){Button("Reintentar"){service.retry(song.id)}}
                }
            } else {
                Text("Selecciona una canción local o descargada de hasta seis minutos.").font(.callout)
            }
            if let value=service.progress { ProgressView(value:value) }
            if !service.status.isEmpty { Text(service.status).font(.caption).foregroundStyle(.secondary) }
            if service.installing { Button("Cancelar") { service.cancel() } }
            if !service.queue.jobs.isEmpty { KaraokeJobs(service:service) }
        }
        .onReceive(player.$track.removeDuplicates()){song=$0}
        .onReceive(player.$usingPCM.removeDuplicates()){usingPCM=$0}
        .onReceive(model.objectWillChange.throttle(for:.seconds(1),scheduler:RunLoop.main,latest:true).receive(on:RunLoop.main)){_ in
            let next=sourceKey+String(model.isOffline)+String(model.share.active)
            if next != environmentKey{environmentKey=next;environmentRevision+=1}
        }
        .task(id:sourceKey) {
            source = song.flatMap { model.karaokeSource($0) }
            ready = source.map { service.ready($0) } ?? false
        }
    }
}

@MainActor
struct KaraokeJobs:View {
    @ObservedObject var service:KaraokeCoordinator
    var body:some View {
        DisclosureGroup("Cola de Nøise K · "+String(service.queue.jobs.count)) {
            Button(service.queue.paused ? "Reanudar" : "Pausar") { service.pause() }
            ScrollView {
                LazyVStack {
                    ForEach(service.queue.jobs) { entry in
                        HStack {
                            Text(entry.title).lineLimit(1)
                            Spacer()
                            if entry.failed { Button("Reintentar") { service.retry(entry.id) } }
                            Button { service.drop(entry.id) } label: { Image(systemName:"xmark") }.accessibilityLabel("Quitar de la cola")
                        }
                    }
                }
            }.frame(maxHeight:160)
        }
    }
}
