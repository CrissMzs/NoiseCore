import SwiftUI
import UIKit
import AVFoundation
import AudioToolbox
import CoreMedia
import ImageIO
import UniformTypeIdentifiers
import NoiseCore

enum MobileStoreProvider:String,CaseIterable,Codable,Identifiable{
    case automatic="Automático",deezer="Deezer",spotify="Spotify"
    var id:String{rawValue}
}

enum MobileTransferError{
    static func retryable(_ error:Error)->Bool{
        if case NoiseError.remote(let code)=error{return code==408 || code==429 || (500...599).contains(code)}
        if let network=error as? URLError{
            return [.timedOut,.networkConnectionLost,.notConnectedToInternet,.cannotConnectToHost,.cannotFindHost,.dnsLookupFailed,.resourceUnavailable].contains(network.code)
        }
        return false
    }
    static func description(_ error:Error)->String{
        if let value=error as? NoiseError{return value.localizedDescription}
        if let value=error as? URLError{return "Error de conexión (\(value.code.rawValue))."}
        let value=error as NSError
        return "No se pudo completar la operación (\(value.code))."
    }
}

/// Staged, explicitly authorized Files imports. The queue and media are scoped
/// to the signed-in account. No external music downloader or bot is invoked.
@MainActor
final class MobileImporter:ObservableObject{
    @Published private(set) var queue=ImportQueue()
    @Published private(set) var permission=false
    @Published private(set) var checking=false
    @Published private(set) var adding=false
    @Published private(set) var stage=""
    @Published private(set) var progress:Double?
    @Published private(set) var status=""
    private var disk:OfflineStore?
    private var client:CloudClient?
    private var uid:String?
    private var epoch=UUID()
    private var available=false
    private var permissionTask:Task<Void,Never>?
    private var permissionRun=UUID()
    private var ingestTask:Task<Void,Never>?
    private var work:Task<Void,Never>?
    private var wake:Task<Void,Never>?
    private var activeID:String?
    private var published:(()->Void)?
    private var knownTracks:(()->[Track])?

    static var encoderURL:URL?{
        guard let file=Bundle.main.privateFrameworksURL?.appendingPathComponent("NoiseLAME.framework/NoiseLAME"),
              FileManager.default.isReadableFile(atPath:file.path) else{return nil}
        return file
    }
    func configure(disk:OfflineStore,client:CloudClient,uid:String,published:@escaping ()->Void,knownTracks:@escaping ()->[Track]){
        reset();self.disk=disk;self.client=client;self.uid=uid;self.published=published;self.knownTracks=knownTracks
        var saved=(try? disk.read(ImportQueue.self,name:"ios-import-queue")) ?? ImportQueue()
        saved.restore();queue=saved
        _=save(saved)
    }
    func reset(){
        epoch=UUID();permissionRun=UUID();available=false;permission=false;checking=false;adding=false
        permissionTask?.cancel();permissionTask=nil;ingestTask?.cancel();ingestTask=nil;work?.cancel();work=nil;wake?.cancel();wake=nil
        queue=ImportQueue();disk=nil;client=nil;uid=nil;activeID=nil;progress=nil;stage="";status="";published=nil;knownTracks=nil
    }
    func setAvailable(_ value:Bool){
        guard available != value else{if value{pump()};return}
        available=value
        if value{check()}
        else{permissionRun=UUID();permissionTask?.cancel();permissionTask=nil;checking=false;permission=false;wake?.cancel();wake=nil;work?.cancel()}
    }
    func check(){
        guard available,permissionTask==nil,let client,uid != nil else{return}
        let token=epoch,run=UUID();permissionRun=run;checking=true
        permissionTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token,self.permissionRun==run{self.permissionTask=nil;self.checking=false;self.pump()}}
            do{
                let allowed=try await client.uploadPermission()
                guard self.epoch==token,self.permissionRun==run,self.available,!Task.isCancelled else{return}
                self.permission=allowed
                if !allowed{self.status="Tu cuenta no tiene permiso de subida.";self.work?.cancel()}
                else{self.status=""}
            }catch{if self.epoch==token,self.permissionRun==run,!Task.isCancelled{self.permission=false;self.status=MobileTransferError.description(error)}}
        }
    }
    @discardableResult private func save(_ value:ImportQueue)->Bool{
        guard let disk else{return false}
        do{try disk.write(value,name:"ios-import-queue");queue=value;return true}
        catch{status="No se pudo guardar la cola de subidas.";return false}
    }
    private static func folder(_ disk:OfflineStore,_ job:ImportJob)throws->URL{
        guard UUID(uuidString:job.id) != nil else{throw NoiseError.invalidFile}
        return disk.root.appendingPathComponent("ios-imports",isDirectory:true).appendingPathComponent(job.id,isDirectory:true)
    }
    func choose(_ files:[URL],authorized:Bool){
        guard authorized,permission,let disk,!adding else{return}
        var state=queue;state.paused=true
        guard save(state)else{return}
        work?.cancel();wake?.cancel();wake=nil
        let token=epoch;adding=true;status=""
        ingestTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token{self.adding=false;self.ingestTask=nil;self.pump()}}
            for file in files.prefix(100){
                guard self.epoch==token,!Task.isCancelled else{return}
                if self.queue.jobs.filter({[.pending,.active,.failed].contains($0.phase)}).count>=100{self.status="Máximo 100 archivos pendientes.";break}
                do{
                    let job=try await Self.ingest(file,disk:disk)
                    let folder=try Self.folder(disk,job)
                    guard self.epoch==token,!Task.isCancelled else{try? FileManager.default.removeItem(at:folder);return}
                    let key=Self.identity(job.title,job.artist,job.album)
                    let duplicate=self.queue.jobs.contains{Self.identity($0.title,$0.artist,$0.album)==key}
                        || self.knownTracks?().contains(where:{Self.identity($0.title,$0.artist,$0.album ?? "Sencillos")==key})==true
                    if duplicate{try? FileManager.default.removeItem(at:folder);self.status="Se omitió un archivo que ya existe.";continue}
                    var next=self.queue
                    if next.jobs.count>=500{
                        if let index=next.jobs.firstIndex(where:{$0.phase == .published}){next.jobs.remove(at:index)}
                        else{try? FileManager.default.removeItem(at:folder);self.status="Retira tareas de la cola antes de añadir más archivos.";break}
                    }
                    next.jobs.append(job)
                    if !self.save(next){try? FileManager.default.removeItem(at:folder);return}
                }catch{if self.epoch==token,!Task.isCancelled{self.status=MobileTransferError.description(error)}}
            }
        }
    }
    private static func identity(_ title:String,_ artist:String,_ album:String)->String{
        [title.folded,artist.folded,album.folded].joined(separator:"|")
    }
    private static func ingest(_ url:URL,disk:OfflineStore)async throws->ImportJob{
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard props.isRegularFile==true,props.isSymbolicLink != true,let bytes=props.fileSize,(12...512*1024*1024).contains(bytes)else{throw NoiseError.invalidFile}
        let asset=AVURLAsset(url:url),duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>=0.5,duration*16000<89*1024*1024,
              try await asset.load(.isPlayable),!(try await asset.loadTracks(withMediaType:.audio)).isEmpty else{throw NoiseError.invalidFile}
        let metadata=try await asset.load(.commonMetadata)
        func field(_ id:AVMetadataIdentifier)async->String?{
            guard let item=AVMetadataItem.metadataItems(from:metadata,filteredByIdentifier:id).first else{return nil}
            return try? await item.load(.stringValue)
        }
        let title=await field(.commonIdentifierTitle) ?? url.deletingPathExtension().lastPathComponent
        let artist=await field(.commonIdentifierArtist) ?? "Desconocido"
        let album=await field(.commonIdentifierAlbumName) ?? "Sencillos"
        let job=ImportJob(title:title,artist:artist,album:album,duration:duration,sourceExtension:url.pathExtension.lowercased())
        guard job.valid else{throw NoiseError.invalidFile}
        let dir=try folder(disk,job),target=dir.appendingPathComponent(job.inputName)
        try Task.checkCancellation()
        try await Task.detached(priority:.utility){
            let fm=FileManager.default
            let space=try disk.root.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
            guard space>Int64(bytes)+Int64(duration*16000)+128*1024*1024 else{throw NoiseError.invalidConfiguration("No hay espacio suficiente.")}
            let base=dir.deletingLastPathComponent()
            var used:Int64=0
            let listing=fm.enumerator(at:base,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey])
            while let file=listing?.nextObject() as? URL{
                if let attr=try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),attr.isRegularFile==true{used+=Int64(attr.fileSize ?? 0)}
                if used>2*1024*1024*1024{break}
            }
            guard used+Int64(bytes)+Int64(duration*16000)<2*1024*1024*1024 else{throw NoiseError.invalidConfiguration("Libera las subidas pendientes antes de añadir más archivos.")}
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            do{try fm.copyItem(at:url,to:target)}
            catch{try? fm.removeItem(at:dir);throw error}
        }.value
        do{
            try Task.checkCancellation()
            if let item=AVMetadataItem.metadataItems(from:metadata,filteredByIdentifier:.commonIdentifierArtwork).first,
               let data=try? await item.load(.dataValue),data.count<10*1024*1024,
               let jpeg=await Task.detached(priority:.utility,operation:{Self.coverJPEG(data)}).value{
                try jpeg.write(to:dir.appendingPathComponent("cover.jpg"),options:.atomic)
            }
            try Task.checkCancellation()
            return job
        }catch{try? FileManager.default.removeItem(at:dir);throw error}
    }
    nonisolated private static func coverJPEG(_ data:Data)->Data?{
        guard let src=CGImageSourceCreateWithData(data as CFData,nil),
              let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:512] as CFDictionary) else{return nil}
        for quality in [0.85,0.65,0.45,0.25]{
            let bytes=NSMutableData()
            guard let dest=CGImageDestinationCreateWithData(bytes as CFMutableData,"public.jpeg" as CFString,1,nil)else{return nil}
            CGImageDestinationAddImage(dest,cg,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
            if CGImageDestinationFinalize(dest),bytes.length<=256*1024{return bytes as Data}
        }
        return nil
    }
    /// Use an already suitable MP3 without lossy re-encoding. Verify the actual
    /// media type and byte rate; the worker requires new 128-kbps MP3 audio.
    private static func suitableMP3(_ file:URL,duration:Double)async throws->Bool{
        guard file.pathExtension.lowercased()=="mp3",
              let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize,
              (12...90*1024*1024).contains(size),duration>=0.5,
              (115...140).contains(Double(size)*8/duration/1000)else{return false}
        let asset=AVURLAsset(url:file)
        guard let track=try await asset.loadTracks(withMediaType:.audio).first else{return false}
        let formats=try await track.load(.formatDescriptions)
        return !formats.isEmpty && formats.allSatisfy{CMFormatDescriptionGetMediaSubType($0)==kAudioFormatMPEGLayer3}
    }
    func pause(_ value:Bool){
        var next=queue;next.paused=value
        guard save(next)else{return}
        if value{wake?.cancel();wake=nil;work?.cancel()}else{pump()}
    }
    func retry(_ id:String){
        guard let i=queue.jobs.firstIndex(where:{$0.id==id && $0.phase == .failed})else{return}
        var next=queue;next.jobs[i].phase = .pending;next.jobs[i].attempts=nil;next.jobs[i].error=nil;next.jobs[i].retryAt=nil
        if save(next){pump()}
    }
    func edit(_ job:ImportJob){
        guard job.valid,let index=queue.jobs.firstIndex(where:{$0.id==job.id && ($0.phase == .pending || $0.phase == .failed)}),activeID != job.id else{return}
        var next=queue;next.jobs[index].title=job.title;next.jobs[index].artist=job.artist;next.jobs[index].album=job.album;_ = save(next)
    }
    func remove(_ job:ImportJob){
        guard activeID != job.id,job.phase != .active,let disk else{return}
        var next=queue;next.jobs.removeAll{$0.id==job.id}
        if save(next),let dir=try? Self.folder(disk,job){try? FileManager.default.removeItem(at:dir);pump()}
    }
    func markPublished(_ ids:Set<String>){
        var next=queue
        for i in next.jobs.indices where next.jobs[i].phase == .review && ids.contains(next.jobs[i].id){next.jobs[i].phase = .published}
        if next.jobs != queue.jobs{_ = save(next)}
    }
    func detail(_ job:ImportJob)->String{
        switch job.phase{
        case .active:return stage=="Subiendo" && (progress ?? 0)>=0.999 ? "Confirmando en servidor" : stage
        case .pending:
            if let date=job.retryAt{return "Reintento \(job.attempts ?? 1)/3 · \(date.formatted(date:.omitted,time:.shortened)) · \(job.error ?? "")"}
            return "En cola"
        case .failed:return job.error ?? "No se pudo completar"
        case .review:return "Pendiente de revisión"
        case .published:return "Publicada"
        }
    }
    private func pump(){
        wake?.cancel();wake=nil
        guard available,permission,!checking,!adding,!queue.paused,work==nil,let client,let disk,let uid else{return}
        guard let i=queue.next()else{
            if let date=queue.nextRetry{
                let token=epoch
                wake=Task{[weak self] in
                    do{try await Task.sleep(for:.seconds(max(1,date.timeIntervalSinceNow)))}catch{return}
                    guard let self,self.epoch==token else{return};self.pump()
                }
            };return
        }
        let job=queue.jobs[i],token=epoch
        var next=queue;next.jobs[i].phase = .active;next.jobs[i].error=nil
        guard save(next)else{return}
        activeID=job.id;stage="Preparando";progress=nil
        work=Task{[weak self] in
            guard let self else{return}
            var result:ImportJob.Phase = .failed
            var failure:String?,retryable=false
            do{
                let dir=try Self.folder(disk,job),input=dir.appendingPathComponent(job.inputName),encoded=dir.appendingPathComponent("encoded.mp3")
                var audio=encoded
                if !FileManager.default.fileExists(atPath:encoded.path){
                    if try await Self.suitableMP3(input,duration:job.duration){audio=input}
                    else{
                        guard let codec=Self.encoderURL else{throw NoiseError.invalidConfiguration("El codificador MP3 de iOS no está instalado. Prepara el framework o selecciona un MP3 de 128 kbps.")}
                        guard self.epoch==token,!Task.isCancelled else{throw CancellationError()}
                        self.stage="Comprimiendo";self.progress=0
                        try await NativeMP3.encode(input,to:encoded,library:codec){[weak self] value in
                            Task{@MainActor in
                                guard let self,self.epoch==token,self.activeID==job.id,self.stage=="Comprimiendo" else{return}
                                if abs(value-(self.progress ?? 0))>=0.01{self.progress=value}
                            }
                        }
                    }
                }
                try Task.checkCancellation()
                guard self.epoch==token,self.available else{throw CancellationError()}
                self.stage="Subiendo";self.progress=0
                let visible=try await client.submitImport(job,file:audio,cover:dir.appendingPathComponent("cover.jpg"),expectedUID:uid){[weak self] value in
                    Task{@MainActor in
                        guard let self,self.epoch==token,self.activeID==job.id,self.stage=="Subiendo" else{return}
                        if abs(value-(self.progress ?? 0))>=0.01{self.progress=value}
                    }
                }
                result=visible ? .published:.review
            }catch{
                if Task.isCancelled || error is CancellationError{result = .pending}
                else{failure=self.stage+": "+MobileTransferError.description(error);retryable=MobileTransferError.retryable(error)}
            }
            guard self.epoch==token else{return}
            self.work=nil;self.activeID=nil;self.stage="";self.progress=nil
            if let index=self.queue.jobs.firstIndex(where:{$0.id==job.id}){
                var current=self.queue
                if retryable,let failure{_ = current.jobs[index].postpone(failure)}
                else{current.jobs[index].phase=result;current.jobs[index].error=failure;current.jobs[index].retryAt=nil}
                if self.save(current){
                    if result == .published || result == .review{
                        if let dir=try? Self.folder(disk,job){try? FileManager.default.removeItem(at:dir)}
                        if result == .published{self.published?()}
                    }
                }else{self.queue=current;self.available=false}
            }
            self.pump()
        }
    }
}

@MainActor
struct MobileTransferButton:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var importer:MobileImporter
    var action:()->Void
    private var waiting:Int{model.downloadQueue.jobs.count+importer.queue.jobs.filter{[.active,.pending,.failed].contains($0.phase)}.count}
    private var failed:Bool{model.downloadQueue.jobs.contains{$0.phase == .failed} || importer.queue.jobs.contains{$0.phase == .failed}}
    private var icon:String{
        if failed{return "exclamationmark.icloud"}
        if importer.stage=="Comprimiendo"{return "gearshape"}
        if importer.stage=="Subiendo"{return "icloud.and.arrow.up"}
        if model.downloadActive != nil{return "icloud.and.arrow.down"}
        return "icloud"
    }
    var body:some View{
        Button(action:action){
            Image(systemName:icon).font(.system(size:19,weight:.medium))
                .foregroundStyle(failed ? Color.orange:Color.primary)
                .frame(width:36,height:40)
                .overlay(alignment:.topTrailing){
                    if waiting>0{Text("\(min(waiting,99))").font(.system(size:9,weight:.bold)).foregroundStyle(.white).padding(3).background(failed ? Color.orange:Color.indigo,in:Circle())}
                }
        }.buttonStyle(.plain).accessibilityLabel("Procesos, \(waiting) tareas")
    }
}

@MainActor
struct MobileDownloadJobs:View{
    @ObservedObject var model:MobileModel
    var body:some View{
        LazyVStack(alignment:.leading,spacing:9){
            HStack{
                Text("Descargas").font(.headline)
                Spacer()
                if model.member != nil{
                    Button(model.downloadQueue.paused ? "Reanudar":"Pausar"){model.pauseDownloads(!model.downloadQueue.paused)}.font(.subheadline)
                    if model.downloadQueue.jobs.contains(where:{$0.phase == .failed}){
                        Button{for job in model.downloadQueue.jobs where job.phase == .failed{model.retryDownload(job.id)}}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("Reintentar descargas")
                    }
                }
            }
            if model.downloadQueue.jobs.isEmpty{Text("Sin descargas pendientes").font(.caption).foregroundStyle(.secondary)}
            ForEach(model.downloadQueue.jobs){job in
                HStack(spacing:10){
                    MobileArt(model:model,track:job.track).frame(width:43,height:43)
                    VStack(alignment:.leading,spacing:4){
                        Text(job.track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(detail(job)).font(.caption).foregroundStyle(job.phase == .failed ? Color.orange:Color.secondary).lineLimit(2)
                        if model.downloadActive==job.id,let progress=model.progress{ProgressView(value:progress)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    if job.phase == .failed{Button{model.retryDownload(job.id)}label:{Image(systemName:"arrow.clockwise")}.buttonStyle(.borderless)}
                    Button{model.removeDownloadJob(job.id)}label:{Image(systemName:"xmark.circle")}.buttonStyle(.borderless).accessibilityLabel("Retirar descarga")
                }
            }
        }
    }
    private func detail(_ job:DownloadJob)->String{
        if job.phase == .failed{return job.error ?? "Error"}
        if model.downloadActive==job.id{return "Descargando"}
        if let time=job.retryAt{return "Reintento \(job.attempts)/3 · \(time.formatted(date:.omitted,time:.shortened))"}
        return model.downloadQueue.paused ? "En pausa":"En cola"
    }
}

@MainActor
struct MobileImportPage:View{
    @ObservedObject var importer:MobileImporter
    @State private var picking=false
    @State private var authorized=false
    @State private var editing:ImportJob?
    @State private var pickerError:String?
    var body:some View{
        List{
            Section("Añadir música"){
                Text("Importa archivos propios o con autorización desde Archivos. Los MP3 compatibles se suben sin volver a comprimir; los demás requieren el codificador nativo.").font(.caption).foregroundStyle(.secondary)
                if importer.checking{ProgressView("Comprobando permisos…")}
                else if importer.permission{
                    Toggle("Tengo autorización para subir estos archivos",isOn:$authorized)
                    Button{picking=true}label:{Label("Seleccionar archivos",systemImage:"plus")}.disabled(!authorized || importer.adding)
                    if importer.adding{ProgressView("Preparando archivos…")}
                }else{Button("Verificar permisos"){importer.check()}}
                if MobileImporter.encoderURL==nil{Label("Codificador iOS no instalado · admite MP3 de 128 kbps ya preparado",systemImage:"info.circle").font(.caption).foregroundStyle(.secondary)}
                NavigationLink("Importar desde Telegram"){MobileTelegramFilesInfo()}
            }
            Section("Cola de subidas"){
                HStack{
                    Button(importer.queue.paused ? "Subir / reanudar":"Pausar"){importer.pause(!importer.queue.paused)}
                        .disabled(!importer.permission || importer.adding || importer.queue.jobs.isEmpty)
                    Spacer()
                    if importer.queue.jobs.contains(where:{$0.phase == .failed}){
                        Button("Reintentar errores"){for job in importer.queue.jobs where job.phase == .failed{importer.retry(job.id)}}
                    }
                }.buttonStyle(.borderless)
                if importer.queue.jobs.isEmpty{Text("Sin archivos pendientes").foregroundStyle(.secondary)}
                ForEach(importer.queue.jobs){job in
                    VStack(alignment:.leading,spacing:5){
                        HStack{
                            VStack(alignment:.leading){Text(job.title).font(.headline).lineLimit(1);Text(job.artist+" · "+job.album).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                            Spacer()
                            if job.phase != .active{
                                Menu{
                                    if job.phase == .pending || job.phase == .failed{Button("Editar metadatos"){editing=job}}
                                    if job.phase == .failed{Button("Reintentar"){importer.retry(job.id)}}
                                    Button("Retirar de la cola",role:.destructive){importer.remove(job)}
                                }label:{Image(systemName:"ellipsis.circle")}
                            }
                        }
                        Text(importer.detail(job)).font(.caption).foregroundStyle(job.phase == .failed ? Color.orange:Color.secondary)
                        if job.phase == .active{
                            if let progress=importer.progress{ProgressView(value:progress)}else{ProgressView()}
                        }
                    }
                }
            }
            if !importer.status.isEmpty{Section{Text(importer.status).font(.caption).foregroundStyle(.secondary)}}
        }.navigationTitle("Añadir música")
            .task{importer.check()}
            .fileImporter(isPresented:$picking,allowedContentTypes:[.audio],allowsMultipleSelection:true){result in
                switch result{case .success(let files):importer.choose(files,authorized:authorized);authorized=false
                case .failure(let error):pickerError=MobileTransferError.description(error)}
            }
            .sheet(item:$editing){job in MobileImportEdit(job:job,save:{importer.edit($0);editing=nil})}
            .alert("Archivos",isPresented:Binding(get:{pickerError != nil},set:{if !$0{pickerError=nil}})){Button("Aceptar"){pickerError=nil}}message:{Text(pickerError ?? "")}
    }
}

private struct MobileImportEdit:View{
    @State var job:ImportJob
    var save:(ImportJob)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            Form{
                TextField("Título",text:$job.title);TextField("Artista",text:$job.artist);TextField("Álbum",text:$job.album)
            }.navigationTitle("Metadatos").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Cancelar"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Guardar"){save(job)}.disabled(!job.valid)}
            }
        }
    }
}

struct MobileTelegramFilesInfo:View{
    var body:some View{
        List{
            Section("Telegram"){
                Text("El cliente TDLib que se usa en macOS no está empaquetado para iOS. No se solicita ni almacena otra sesión de Telegram.")
                Text("Para importar un archivo de audio propio o autorizado que te enviaron, ábrelo en Telegram, guárdalo en Archivos y selecciónalo en Añadir música.").font(.subheadline)
                Link("Abrir Telegram",destination:URL(string:"https://t.me/")!)
            }
        }.navigationTitle("Telegram")
    }
}

@MainActor
struct MobileTransferDashboard:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var importer:MobileImporter
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            ScrollView{
                VStack(alignment:.leading,spacing:20){
                    MobileDownloadJobs(model:model)
                    Divider()
                    HStack{
                        Text("Subidas").font(.headline);Spacer()
                        NavigationLink("Administrar"){MobileImportPage(importer:importer)}
                    }
                    if importer.queue.jobs.isEmpty{Text("Sin subidas pendientes").font(.caption).foregroundStyle(.secondary)}
                    ForEach(importer.queue.jobs.filter{$0.phase != .published}){job in
                        HStack{
                            Image(systemName:job.phase == .failed ? "exclamationmark.icloud":job.phase == .review ? "clock":importer.stage=="Comprimiendo" && job.phase == .active ? "gearshape":"icloud.and.arrow.up")
                            VStack(alignment:.leading){Text(job.title).lineLimit(1);Text(importer.detail(job)).font(.caption).foregroundStyle(.secondary)}
                            Spacer()
                            if job.phase == .active,let progress=importer.progress{ProgressView(value:progress).frame(width:50)}
                        }
                    }
                    NavigationLink{MobileTelegramFilesInfo()}label:{Label("Importar archivos desde Telegram",systemImage:"paperplane")}
                }.padding(18)
            }.navigationTitle("Procesos").toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
        }
    }
}

@MainActor
struct MobileDownloadedMosaic:View{
    @ObservedObject var model:MobileModel
    var body:some View{
        let rows=model.localTracks
        let groups=ArtistLibrary.groups(rows)
        if !groups.isEmpty{
            LazyVGrid(columns:[GridItem(.adaptive(minimum:135),spacing:12)],spacing:12){
                ForEach(groups){group in
                    Button{if let first=group.tracks.first{model.play(first,in:group.tracks)}}label:{
                        VStack(alignment:.leading,spacing:6){
                            MobileArt(model:model,track:group.tracks.first).frame(maxWidth:.infinity)
                            Text(group.title).font(.subheadline.bold()).lineLimit(1)
                            Text("\(group.tracks.count) guardadas").font(.caption).foregroundStyle(.secondary)
                        }.padding(8).background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:13))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

@MainActor
struct MobileIntegratedArtist:View{
    @ObservedObject var model:MobileModel
    let artist:String
    let tracks:[Track]
    var openAlbum:(String)->Void
    var openRemote:(StoreItem)->Void
    @State private var remote:[StoreItem]=[]
    @State private var loading=false
    @State private var error:String?
    private var key:String{[artist,model.storeProvider.rawValue,model.member?.id ?? "",String(model.offline),String(model.online),String(model.storeIntegrated)].joined(separator:"|")}
    var body:some View{
        let groups=ArtistLibrary.split(tracks,artist:artist)
        let releases=ArtistReleaseCard.merge(local:groups.own,remote:remote,artist:artist)
        VStack(alignment:.leading,spacing:13){
            if model.member != nil{
                Toggle("Descargar canciones de mi biblioteca",isOn:Binding(get:{model.automaticDownloads.rules.contains("artist:"+artist.folded)},set:{model.setAutomaticRule("artist:"+artist.folded,enabled:$0)}))
                if loading{ProgressView("Cargando discografía…").font(.caption)}
                if let error{Text(error).font(.caption).foregroundStyle(.secondary)}
            }
            ForEach(ArtistReleaseKind.allCases,id:\.self){kind in
                let items=releases.filter{$0.kind==kind}
                if !items.isEmpty{
                    Text(kind == .album ? "Álbumes":kind == .ep ? "EP":kind == .single ? "Singles":"Otras publicaciones").font(.title2.bold())
                    ScrollView(.horizontal,showsIndicators:false){
                        LazyHStack(alignment:.top,spacing:12){ForEach(items){card in release(card)}}
                    }
                }
            }
            if !groups.appears.isEmpty{
                Text("También aparece en").font(.title2.bold())
                ScrollView(.horizontal,showsIndicators:false){
                    LazyHStack{ForEach(groups.appears){group in
                        Button{openAlbum(group.id)}label:{VStack(alignment:.leading,spacing:5){MobileArt(model:model,track:group.tracks.first).frame(width:110,height:110);Text(group.title).font(.caption.bold()).lineLimit(1)}.frame(width:110)}.buttonStyle(.plain)
                    }}
                }
            }
        }.task(id:key){
            remote=[];error=nil;loading=false
            guard model.storeIntegrated,model.member != nil,model.online,!model.offline else{return}
            let token=key;loading=true
            do{let found=try await model.artistReleases(artist);if !Task.isCancelled,key==token{remote=found}}
            catch{if !Task.isCancelled,key==token{self.error=MobileTransferError.description(error)}}
            if !Task.isCancelled,key==token{loading=false}
        }
    }
    private func release(_ card:ArtistReleaseCard)->some View{
        Button{
            // A partial collection opens the official catalog metadata; local
            // tracks remain playable and downloadable from Nøise.
            if card.completeLocal,let local=card.local{openAlbum(local.id)}
            else if let remote=card.remote{openRemote(remote)}
            else if let local=card.local{openAlbum(local.id)}
        }label:{
            VStack(alignment:.leading,spacing:5){
                Group{
                    if let song=card.local?.tracks.first{MobileArt(model:model,track:song)}
                    else{AsyncImage(url:card.remote?.cover){image in image.resizable().scaledToFill()}placeholder:{Image(systemName:"music.note").frame(maxWidth:.infinity,maxHeight:.infinity).background(.secondary.opacity(0.13))}}
                }.frame(width:115,height:115).clipShape(RoundedRectangle(cornerRadius:11))
                Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text([card.year>0 ? String(card.year):nil,card.completeLocal ? "Biblioteca":card.local==nil ? "Tienda":"Parcial"].compactMap{$0}.joined(separator:" · ")).font(.caption2).foregroundStyle(.secondary)
            }.frame(width:115,alignment:.leading)
        }.buttonStyle(.plain)
    }
}
