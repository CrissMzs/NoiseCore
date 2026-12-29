import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import NoiseCore

@MainActor
final class NativeImporter:ObservableObject {
    @Published private(set) var queue=ImportQueue()
    @Published private(set) var permission=false
    @Published private(set) var progress:Double?
    @Published private(set) var stage=""
    @Published private(set) var status=""
    @Published private(set) var adding=false
    private weak var model:AppModel?
    private var disk:OfflineStore?
    private var epoch=UUID()
    private var recentSubmitted:[Track]=[]
    private var task:Task<Void,Never>?
    private var addingTask:Task<Void,Never>?
    private var permissionTask:Task<Void,Never>?
    private var wake:Task<Void,Never>?
    private var workingID:String?
    func configure(_ model:AppModel) {
        stop()
        self.model=model
        disk=model.store
        queue=(try? model.store.read(ImportQueue.self,name:"import-queue")) ?? ImportQueue()
        queue.restore()
        permission=(try? model.store.read(Bool.self,name:"manual-upload-permission")) ?? false
    }
    func stop() {
        epoch=UUID();recentSubmitted=[]
        task?.cancel();task=nil
        addingTask?.cancel();addingTask=nil;adding=false
        permissionTask?.cancel();permissionTask=nil
        wake?.cancel();wake=nil
        workingID=nil;progress=nil;stage="";status="";permission=false
    }
    private func source(_ entry:ImportJob,_ file:String) throws -> URL {
        guard let disk,UUID(uuidString:entry.id) != nil,["input","encoded.mp3","cover.jpg"].contains(file) else { throw NoiseError.invalidFile }
        let folder=disk.root.appendingPathComponent("imports").appendingPathComponent(entry.id)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        return folder.appendingPathComponent(file=="input" ? entry.inputName:file)
    }
    func check() {
        guard permissionTask==nil,let model,let client=model.socialClient,!model.isOffline else { return }
        let generation=epoch
        permissionTask=Task {
            defer { if generation==epoch { permissionTask=nil } }
            do {
                let allowed=try await client.uploadPermission()
                guard generation==epoch,!Task.isCancelled else { return }
                permission=allowed;try? disk?.write(allowed,name:"manual-upload-permission")
                if allowed { pump() } else { suspend() }
            } catch { if generation==epoch { status=error.localizedDescription } }
        }
    }
    func choose(_ urls:[URL],pauseBefore:Bool=true) {
        guard permission,let disk,!adding else { return }
        let generation=epoch
        adding=true
        // A new batch awaits an explicit upload decision. Previously authorized
        // work can be resumed with the same identifiers.
        var current=queue
        if pauseBefore {current.paused=true;if task != nil { suspend() }}
        guard save(current) else { adding=false;return }
        addingTask=Task {
            defer { if generation==epoch { adding=false;addingTask=nil;if !queue.paused{pump()} } }
            for url in urls.prefix(100) {
                if queue.jobs.filter({ $0.phase == .pending || $0.phase == .failed || $0.phase == .active }).count>=100 {
                    status="La cola admite hasta cien archivos pendientes.";break
                }
                if Task.isCancelled || generation != epoch { return }
                do {
                    let entry=try await Self.ingest(url,disk:disk)
                    guard generation==epoch,!Task.isCancelled else {
                        try? FileManager.default.removeItem(at:disk.root.appendingPathComponent("imports").appendingPathComponent(entry.id));return
                    }
                    var updated=queue
                    if updated.jobs.count>=500{
                        guard let old=updated.jobs.firstIndex(where:{$0.phase == .published}) else {
                            try? FileManager.default.removeItem(at:try source(entry,"input").deletingLastPathComponent())
                            status="Retira tareas de la cola antes de añadir más archivos.";break
                        }
                        updated.jobs.remove(at:old)
                    }
                    updated.jobs.append(entry)
                    if !save(updated) {
                        try? FileManager.default.removeItem(at:try source(entry,"input").deletingLastPathComponent());return
                    }
                } catch { if generation==epoch { status=error.localizedDescription } }
            }
        }
    }
    private static func ingest(_ url:URL,disk:OfflineStore) async throws -> ImportJob {
        let scoped=url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard props.isRegularFile==true,props.isSymbolicLink != true,let bytes=props.fileSize,(12...512*1024*1024).contains(bytes) else { throw NoiseError.invalidFile }
        let asset=AVURLAsset(url:url)
        let duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>=0.5,duration*16000<=89*1024*1024,
              try await asset.load(.isPlayable) else { throw NoiseError.invalidFile }
        let metadata=try await asset.load(.commonMetadata)
        guard !(try await asset.loadTracks(withMediaType:.audio)).isEmpty else{throw NoiseError.invalidFile}
        let entry=try await NativeImportMetadata.read(asset,url:url,duration:duration)
        let root=disk.root.appendingPathComponent("imports")
        let space=(try? disk.root.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? Int64.max
        guard space>Int64(bytes)+Int64(duration*16000)+256*1024*1024 else {
            throw NoiseError.invalidConfiguration("No hay espacio para preparar este audio.")
        }
        let listing=FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey],options:[.skipsHiddenFiles])
        var used:Int64=0
        while let candidate=listing?.nextObject() as? URL {
            if let attrs=try? candidate.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),attrs.isRegularFile==true {
                used+=Int64(attrs.fileSize ?? 0)
            }
            if used>4*1024*1024*1024 { break }
        }
        guard used+Int64(bytes)+Int64(duration*16000)<4*1024*1024*1024 else {
            throw NoiseError.invalidConfiguration("Completa o retira las subidas almacenadas antes de agregar más archivos.")
        }
        let folder=disk.root.appendingPathComponent("imports").appendingPathComponent(entry.id)
        let target=folder.appendingPathComponent(entry.inputName)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        do {
            // Preserve the extension for AVAudioFile's decoder detection.
            let copy=Task.detached(priority:.utility) { try FileManager.default.copyItem(at:url,to:target) }
            try await copy.value
            try Task.checkCancellation()
            if let item=AVMetadataItem.metadataItems(from:metadata,filteredByIdentifier:.commonIdentifierArtwork).first,
               let data=try? await item.load(.dataValue),data.count<10*1024*1024,
               let jpeg=boundedJPEG(data) {
                try jpeg.write(to:folder.appendingPathComponent("cover.jpg"),options:.atomic)
            }
        } catch { try? FileManager.default.removeItem(at:folder);throw error }
        return entry
    }
    private static func boundedJPEG(_ data:Data)->Data? {
        guard let image=NSImage(data:data),image.size.width>0,image.size.height>0 else { return nil }
        let scale=min(1,512/max(image.size.width,image.size.height))
        let size=NSSize(width:max(1,image.size.width*scale),height:max(1,image.size.height*scale))
        let thumb=NSImage(size:size,flipped:false) { rect in image.draw(in:rect);return true }
        guard let tiff=thumb.tiffRepresentation,let rep=NSBitmapImageRep(data:tiff) else { return nil }
        for quality in [0.85,0.65,0.45,0.25] {
            if let jpeg=rep.representation(using:.jpeg,properties:[.compressionFactor:quality]),jpeg.count<=256*1024 { return jpeg }
        }
        return nil
    }
    @discardableResult private func save(_ updated:ImportQueue)->Bool {
        do { try disk?.write(updated,name:"import-queue");queue=updated;return true }
        catch { status=error.localizedDescription;return false }
    }
    func edit(_ job:ImportJob) {
        guard let i=queue.jobs.firstIndex(where:{$0.id==job.id}),queue.jobs[i].phase != .active,
              queue.jobs[i].phase != .review,queue.jobs[i].phase != .published else { return }
        var copy=queue;copy.jobs[i]=job;if save(copy){pump()}
    }
    func pause(_ value:Bool) {
        if value { suspend() }
        var copy=queue;copy.paused=value;_ = save(copy)
        if !value { pump() }
    }
    func suspend() {
        wake?.cancel();wake=nil;task?.cancel()
        // Active task retains ownership until its cancellation handler exits.
    }
    func remove(_ entry:ImportJob) {
        guard entry.id != workingID else { return }
        var copy=queue;copy.jobs.removeAll{$0.id==entry.id}
        guard save(copy),let folder=try? source(entry,"input").deletingLastPathComponent() else { return }
        try? FileManager.default.removeItem(at:folder)
    }
    func retry(_ entry:ImportJob) {
        guard let i=queue.jobs.firstIndex(where:{$0.id==entry.id && $0.phase == .failed}) else { return }
        var copy=queue;copy.jobs[i].phase = .pending;copy.jobs[i].error=nil;copy.jobs[i].attempts=nil;copy.jobs[i].retryAt=nil
        if save(copy) { pump() }
    }
    func markPublished(_ ids:[String]) {
        let known=Set(ids)
        var copy=queue
        for i in copy.jobs.indices where copy.jobs[i].phase == .review && known.contains(copy.jobs[i].id) { copy.jobs[i].phase = .published }
        if copy.jobs != queue.jobs { _ = save(copy) }
    }
    private static func transient(_ error:Error)->Bool {
        if case NoiseError.remote(let code)=error { return code==408 || code==429 || (500...599).contains(code) }
        if let network=error as? URLError {
            return [.timedOut,.networkConnectionLost,.notConnectedToInternet,.cannotConnectToHost,.dnsLookupFailed,.cannotFindHost].contains(network.code)
        }
        return false
    }
    var stageSymbol:String{
        switch stage{
        case "Comprimiendo":return "gearshape"
        case "Subiendo":return "arrow.up"
        default:return "doc"
        }
    }
    func activityDetail(_ job:ImportJob)->String{
        switch job.phase{
        case .active:return stage=="Subiendo" && (progress ?? 0)>=0.999 ? "Esperando confirmación del servidor" : stage.isEmpty ? "Preparando archivo":stage
        case .pending:
            if job.needsArtistReview{return "Revisar artistas antes de subir"}
            if let retry=job.retryAt{
                let attempt=min(3,job.attempts ?? 1)
                return "Reintento \(attempt)/3 · \(retry.formatted(date:.omitted,time:.shortened)) · "+(job.error ?? "Error de conexión")
            }
            return job.valid ? "En cola":"Metadatos inválidos: edita el título, artista o álbum."
        case .failed:return job.error ?? "No se pudo completar"
        case .review:return "Pendiente de aprobación"
        case .published:return job.duplicateOf != nil ? "Omitida · ya existe":"Publicada"
        }
    }
    // Show the stage that actually failed. Keep server/transport diagnostics
    // while avoiding request URLs or credentials in the activity UI.
    private static func failureDescription(_ error:Error,stage:String)->String{
        let message:String
        if let network=error as? URLError{
            let reason:String
            switch network.code{
            case .timedOut:reason="tiempo de espera agotado"
            case .networkConnectionLost:reason="se perdió la conexión"
            case .notConnectedToInternet:reason="sin conexión"
            case .cannotConnectToHost,.cannotFindHost,.dnsLookupFailed:reason="no se alcanzó el servidor"
            default:reason="falló la comunicación"
            }
            message="Error de red (\(network.code.rawValue)): "+reason
        }else if let known=error as? NoiseError{
            message=known.localizedDescription
        }else{
            let ns=error as NSError
            message="Error \(ns.domain) (\(ns.code))"
        }
        return stage+": "+message
    }
    func pump() {
        wake?.cancel();wake=nil
        guard task==nil,!queue.paused,permission,let model,!model.isOffline,!model.catalogMutation,
              let client=model.socialClient,let uid=model.account?.id else { return }
        guard let i=queue.next() else {
            if let next=queue.nextRetry {
                let generation=epoch
                wake=Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(max(1,next.timeIntervalSinceNow))) } catch { return }
                    guard let self,self.epoch==generation else { return }
                    self.wake=nil;self.pump()
                }
            }
            return
        }
        let job=queue.jobs[i],generation=epoch
        var copy=queue;copy.jobs[i].phase = .active;copy.jobs[i].error=nil
        guard save(copy) else { return }
        workingID=job.id;progress=0;stage="Comprobando catálogo"
        task=Task { [self] in
            var outcome=ImportJob.Phase.failed
            var failure:String?
            var retryable=false
            var duplicateID:String?
            do {
                if let visible=try await client.confirmedImport(job,expectedUID:uid) {
                    guard epoch==generation,!Task.isCancelled else{throw CancellationError()}
                    guard model.importGenres.add(job) else{throw NoiseError.remote(503)}
                    recentSubmitted.append(job.track)
                    outcome=visible ? .published:.review
                    if visible{model.receiveCatalogApproval([job.id])}
                }else{
                let catalog=try await client.verifiedImportCatalog(known:model.catalog,expectedUID:uid)
                guard epoch==generation,!Task.isCancelled else{throw CancellationError()}
                let peers=catalog+recentSubmitted
                let prepared=job.canonicalized(in:peers)
                if let duplicate=prepared.duplicate(in:peers){
                    duplicateID=duplicate.id;outcome = .published
                }else{
                guard prepared.valid,let index=queue.jobs.firstIndex(where:{$0.id==job.id}) else{throw NoiseError.invalidFile}
                var updated=queue;updated.jobs[index]=prepared
                guard save(updated) else{throw NoiseError.remote(503)}
                stage="Comprimiendo"

                let original=try source(job,"input"),encoded=try source(job,"encoded.mp3"),cover=try source(job,"cover.jpg")
                if !FileManager.default.fileExists(atPath:encoded.path) {
                    try await NativeMP3.encode(original,to:encoded) { [weak self] value in
                        Task { @MainActor in
                            guard let self,self.epoch==generation,self.workingID==job.id,self.stage=="Comprimiendo" else { return }
                            if abs(value-(self.progress ?? 0))>=0.01 { self.progress=value }
                        }
                    }
                }
                try Task.checkCancellation()
                guard epoch==generation else { return }
                stage="Subiendo";progress=0
                let visible=try await client.submitImport(prepared,file:encoded,cover:cover,fallbackCoverKey:prepared.fallbackCover(in:catalog),expectedUID:uid) { [weak self] value in
                    Task { @MainActor in
                        guard let self,self.epoch==generation,self.workingID==job.id,self.stage=="Subiendo" else { return }
                        if abs(value-(self.progress ?? 0))>=0.01 { self.progress=value }
                    }
                }
                guard epoch==generation,!Task.isCancelled else{throw CancellationError()}
                guard model.importGenres.add(prepared) else{throw NoiseError.remote(503)}
                recentSubmitted.append(prepared.track)
                outcome=visible ? .published:.review
                if visible { model.receiveCatalogApproval([job.id]) }
                }
                }
            } catch {
                if Task.isCancelled { outcome = .pending }
                else { failure=Self.failureDescription(error,stage:stage);retryable=Self.transient(error) }
            }
            guard epoch==generation else { return }
            if let index=queue.jobs.firstIndex(where:{$0.id==job.id}) {
                var state=queue
                if retryable,let failure {
                    _ = state.jobs[index].postpone(failure)
                } else {
                    state.jobs[index].phase=outcome;state.jobs[index].error=failure;state.jobs[index].duplicateOf=duplicateID
                    state.jobs[index].retryAt=nil
                }
                if save(state),outcome == .published || outcome == .review,
                   let folder=try? source(job,"input").deletingLastPathComponent() {
                    try? FileManager.default.removeItem(at:folder)
                }
            }
            task=nil;workingID=nil;progress=nil;stage=""
            pump()
        }
    }
}

@MainActor
struct NativeImportView:View {
    @ObservedObject var model:AppModel
    @ObservedObject var service:NativeImporter
    @State private var picking=false
    @State private var editing:ImportJob?
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("Añadir música").font(.largeTitle.bold())
            if service.permission {
                Text("Selecciona archivos de audio que tengas autorización para subir a tu biblioteca compartida. Se comprimen localmente a MP3 de 128 kbps.").font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button { picking=true } label: { Label("Seleccionar archivos",systemImage:"plus") }.disabled(service.adding)
                    if service.adding { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(service.queue.paused ? "Iniciar / reanudar subidas":"Pausar") { service.pause(!service.queue.paused) }.buttonStyle(.borderedProminent)
                        .disabled(service.adding || service.queue.jobs.isEmpty )
                }
            } else {
                EmptyMessage(icon:"lock.shield",title:"Añadir música",detail:"Comprueba si tu cuenta tiene permiso de subida manual.")
                Button("Comprobar permiso") { service.check() }.disabled(model.isOffline)
            }
            ImportGenreStatus(service:model.importGenres)
            if let progress=service.progress {
                HStack {
                    ProgressView(value:progress).tint(model.color)
                    Text(service.stage+" · "+String(Int(progress*100))+"%").monospacedDigit().font(.caption)
                }
            }
            if !service.status.isEmpty { Text(service.status).font(.caption).foregroundStyle(.secondary) }
            LazyVStack(spacing:8) {
                ForEach(service.queue.jobs) { job in
                    HStack(spacing:12) {
                        Image(systemName:job.phase == .published ? "checkmark.circle.fill" : job.phase == .review ? "clock" : "music.note")
                            .foregroundStyle(model.color).frame(width:36)
                        VStack(alignment:.leading,spacing:4) {
                            Text(job.title).font(.headline).lineLimit(1)
                            Text(job.artist+" · "+job.album).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                            Text(service.activityDetail(job)).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        if job.phase == .failed { Button("Reintentar") { service.retry(job) } }
                        if job.phase == .pending || job.phase == .failed { Button("Editar") { editing=job } }
                        if job.phase != .active {
                            IconButton(symbol:"xmark",label:"Quitar de la lista") { service.remove(job) }
                        }
                    }.padding(9).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
                }
            }
        }.task { service.check() }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.audio],allowsMultipleSelection:true) { result in
            if let files=try? result.get() { service.choose(files) }
        }
        .sheet(item:$editing) { row in
            ImportMetadataEditor(job:row) { entry in service.edit(entry);editing=nil }
        }
    }
}
private struct ImportMetadataEditor:View {
    @State var job:ImportJob
    @State private var collaboratorInput:String
    var save:(ImportJob)->Void
    init(job:ImportJob,save:@escaping (ImportJob)->Void){
        _job=State(initialValue:job);_collaboratorInput=State(initialValue:job.collaboratorsText);self.save=save
    }
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Editar información").font(.title2.bold())
            TextField("Título",text:$job.title)
            TextField("Artista",text:$job.artist)
            TextField("Álbum",text:$job.album)
            TextField("Artistas (separados por ;)",text:$collaboratorInput).onChange(of:collaboratorInput){_,value in job.collaboratorsText=value}
                if job.suggestedCollaborators.count>1 && job.artists?.isEmpty != false {
                    Button("Separar colaboradores"){collaboratorInput=job.suggestedCollaborators.joined(separator:"; ");job.artists=job.suggestedCollaborators;job.artistReviewed=true}
                    Button("Conservar como un solo artista"){job.artists=nil;job.artistReviewed=true}
                } else if job.artistReviewed == true && job.artists?.isEmpty != false && job.suggestedCollaborators.count>1 {
                    Text("Se guardará como un solo artista").font(.caption).foregroundStyle(.secondary)
                }
            TextField("Artista del álbum",text:$job.albumArtistText)
            TextField("Número de pista",text:$job.trackText)
            TextField("Número de disco",text:$job.discText)
            HStack {
                Button("Cancelar") { dismiss() }
                Spacer()
                Button("Guardar") { save(job) }.buttonStyle(.borderedProminent).disabled(!job.valid || job.needsArtistReview)
            }
        }.padding(24).frame(width:390)
    }
}
