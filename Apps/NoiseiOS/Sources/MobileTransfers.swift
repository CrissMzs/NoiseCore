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
    let genres=ImportGenreIndexer()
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
    private var recentSubmitted:[Track]=[]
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
        genres.configure(disk:disk,context:{[weak self] in
            guard let self,self.available,self.permission,let client=self.client,let uid=self.uid else{return nil}
            return (client,uid)
        },onIndexed:{[weak self] _ in self?.published?()})
    }
    func reset(){
        genres.stop();recentSubmitted=[];epoch=UUID();permissionRun=UUID();available=false;permission=false;checking=false;adding=false
        permissionTask?.cancel();permissionTask=nil;ingestTask?.cancel();ingestTask=nil;work?.cancel();work=nil;wake?.cancel();wake=nil
        queue=ImportQueue();disk=nil;client=nil;uid=nil;activeID=nil;progress=nil;stage="";status="";published=nil;knownTracks=nil
    }
    func setAvailable(_ value:Bool){
        guard available != value else{if value{pump()};return}
        available=value
        if value{check();genres.pump()}
        else{genres.suspend();permissionRun=UUID();permissionTask?.cancel();permissionTask=nil;checking=false;permission=false;wake?.cancel();wake=nil;work?.cancel()}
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
                else{self.status="";self.genres.pump()}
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
    private static func ingest(_ url:URL,disk:OfflineStore)async throws->ImportJob{
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let props=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard props.isRegularFile==true,props.isSymbolicLink != true,let bytes=props.fileSize,(12...512*1024*1024).contains(bytes)else{throw NoiseError.invalidFile}
        let asset=AVURLAsset(url:url),duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>=0.5,duration*16000<89*1024*1024,
              try await asset.load(.isPlayable),!(try await asset.loadTracks(withMediaType:.audio)).isEmpty else{throw NoiseError.invalidFile}
        let metadata=try await asset.load(.commonMetadata)
        let job=try await NativeImportMetadata.read(asset,url:url,duration:duration)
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
        var next=queue;next.jobs[index]=job;if save(next){pump()}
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
            if job.needsArtistReview{return "Revisar artistas antes de subir"}
            if let date=job.retryAt{return "Reintento \(job.attempts ?? 1)/3 · \(date.formatted(date:.omitted,time:.shortened)) · \(job.error ?? "")"}
            return "En cola"
        case .failed:return job.error ?? "No se pudo completar"
        case .review:return "Pendiente de revisión"
        case .published:return job.duplicateOf != nil ? "Omitida · ya existe":"Publicada"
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
            var duplicateID:String?
            do{
                if let visible=try await client.confirmedImport(job,expectedUID:uid){
                    guard self.epoch==token,!Task.isCancelled else{throw CancellationError()}
                    guard self.genres.add(job) else{throw NoiseError.remote(503)}
                    self.recentSubmitted.append(job.track)
                    result=visible ? .published:.review
                }else{
                self.stage="Comprobando catálogo"
                let catalog=try await client.verifiedImportCatalog(known:self.knownTracks?() ?? [],expectedUID:uid)
                guard self.epoch==token,!Task.isCancelled else{throw CancellationError()}
                let peers=catalog+self.recentSubmitted
                let prepared=job.canonicalized(in:peers)
                if let duplicate=prepared.duplicate(in:peers){
                    duplicateID=duplicate.id;result = .published
                }else{
                guard prepared.valid,let index=self.queue.jobs.firstIndex(where:{$0.id==job.id}) else{throw NoiseError.invalidFile}
                var updated=self.queue;updated.jobs[index]=prepared
                guard self.save(updated) else{throw NoiseError.remote(503)}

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
                let visible=try await client.submitImport(prepared,file:audio,cover:dir.appendingPathComponent("cover.jpg"),fallbackCoverKey:prepared.fallbackCover(in:catalog),expectedUID:uid){[weak self] value in
                    Task{@MainActor in
                        guard let self,self.epoch==token,self.activeID==job.id,self.stage=="Subiendo" else{return}
                        if abs(value-(self.progress ?? 0))>=0.01{self.progress=value}
                    }
                }
                guard self.epoch==token,!Task.isCancelled else{throw CancellationError()}
                guard self.genres.add(prepared) else{throw NoiseError.remote(503)}
                self.recentSubmitted.append(prepared.track)
                result=visible ? .published:.review
                }
                }
            }catch{
                if Task.isCancelled || error is CancellationError{result = .pending}
                else{failure=self.stage+": "+MobileTransferError.description(error);retryable=MobileTransferError.retryable(error)}
            }
            guard self.epoch==token else{return}
            self.work=nil;self.activeID=nil;self.stage="";self.progress=nil
            if let index=self.queue.jobs.firstIndex(where:{$0.id==job.id}){
                var current=self.queue
                if retryable,let failure{_ = current.jobs[index].postpone(failure)}
                else{current.jobs[index].phase=result;current.jobs[index].error=failure;current.jobs[index].duplicateOf=duplicateID;current.jobs[index].retryAt=nil}
                if self.save(current){
                    if result == .published || result == .review{
                        if let dir=try? Self.folder(disk,job){try? FileManager.default.removeItem(at:dir)}
                        if result == .published && duplicateID==nil{self.published?()}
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
    @ObservedObject var telegram:MobileTelegramLink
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
                NavigationLink("Telegram"){MobileTelegramFilesInfo(service:telegram)}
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
            MobileImportGenreStatus(service:importer.genres)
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

private struct MobileImportGenreStatus:View{
    @ObservedObject var service:ImportGenreIndexer
    var body:some View{
        if !service.jobs.isEmpty{
            Section("Índice de géneros y metadatos"){
                if service.active{ProgressView("Consultando Deezer…")}
                Text("\(service.jobs.count) canciones por completar").font(.caption)
                if service.jobs.contains(where:{$0.failedAttempts>=4}){Button("Reintentar"){service.retry()}}
            }
        }
    }
}

private struct MobileImportEdit:View{
    @State var job:ImportJob
    @State private var collaboratorInput:String
    var save:(ImportJob)->Void
    init(job:ImportJob,save:@escaping (ImportJob)->Void){
        _job=State(initialValue:job);_collaboratorInput=State(initialValue:job.collaboratorsText);self.save=save
    }
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        NavigationStack{
            Form{
                TextField("Título",text:$job.title);TextField("Artista",text:$job.artist);TextField("Álbum",text:$job.album)
                TextField("Artistas (separados por ;)",text:$collaboratorInput).onChange(of:collaboratorInput){_,value in job.collaboratorsText=value}
                if job.suggestedCollaborators.count>1 && job.artists?.isEmpty != false {
                    Button("Separar colaboradores"){collaboratorInput=job.suggestedCollaborators.joined(separator:"; ");job.artists=job.suggestedCollaborators;job.artistReviewed=true}
                    Button("Conservar como un solo artista"){job.artists=nil;job.artistReviewed=true}
                } else if job.artistReviewed == true && job.artists?.isEmpty != false && job.suggestedCollaborators.count>1 {
                    Text("Se guardará como un solo artista").font(.caption).foregroundStyle(.secondary)
                }
                TextField("Artista del álbum",text:$job.albumArtistText)
                TextField("Número de pista",text:$job.trackText).keyboardType(.numberPad)
                TextField("Número de disco",text:$job.discText).keyboardType(.numberPad)
            }.navigationTitle("Metadatos").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Cancelar"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Guardar"){save(job)}.disabled(!job.valid || job.needsArtistReview)}
            }
        }
    }
}

/// Local account authorization and public bot identity. No chat or media polling.
@MainActor
final class MobileTelegramLink:ObservableObject{
    private struct Identity:Codable{
        var account:Int64
        var bot:String?
        var botID:Int64?
    }
    @Published private(set) var allowed=false
    @Published private(set) var available=false
    @Published private(set) var saved=false
    @Published private(set) var phase:TelegramAuthorizationPhase?
    @Published private(set) var accountName=""
    @Published private(set) var botName=""
    @Published private(set) var botVerified=false
    @Published private(set) var busy=false
    @Published private(set) var status=""
    static var nativeAvailable:Bool{
        guard let url=Bundle.main.privateFrameworksURL?.appendingPathComponent("NoiseTDLib.framework/NoiseTDLib") else{return false}
        return FileManager.default.fileExists(atPath:url.path)
    }
    private var disk:OfflineStore?
    private var vault:TelegramVault?
    private var identity:Identity?
    private var generation=UUID()
    private var key:UUID?
    private var work:Task<Void,Never>?
    private var closing:Task<Bool,Never>?
    private let client=TelegramClient.shared

    func configure(disk:OfflineStore,allowed:Bool){
        reset()
        self.allowed=allowed
        guard allowed else{return}
        self.disk=disk
        let vault=TelegramVault(scope:"ios-"+disk.root.lastPathComponent)
        self.vault=vault
        do{
            saved=try vault.read() != nil
            identity=try disk.read(Identity.self,name:"telegram-identity")
            botName=identity?.bot ?? ""
        }catch{status="No se pudo recuperar la vinculación local."}
    }
    func setAvailable(_ value:Bool){
        let next=value && allowed
        guard next != available else{return}
        available=next
        if !next{suspend()}
    }
    func reset(){
        suspend()
        allowed=false;available=false;saved=false;disk=nil;vault=nil;identity=nil;botName="";status=""
    }
    func suspend(){
        generation=UUID()
        let previous=work,session=key,priorClose=closing,client=self.client
        previous?.cancel();work=nil;key=nil
        phase=nil;busy=false;accountName="";botVerified=false;status=""
        // Serialize closure and handle a canceled begin before opening another client.
        if previous != nil || session != nil{
            closing=Task{
                let priorSucceeded=await priorClose?.value ?? true
                await previous?.value
                guard let session else{return priorSucceeded}
                do{try await client.close(session);return true}catch{return false}
            }
        }
    }
    private func current(_ id:UUID)throws{
        try Task.checkCancellation()
        guard generation==id,available else{throw NoiseError.changedAccount}
    }
    private func launch(_ operation:@escaping (UUID) async throws->Void){
        guard allowed,available,!busy else{return}
        let id=generation
        busy=true;status=""
        work=Task{[weak self] in
            guard let self else{return}
            defer{if self.generation==id{self.busy=false;self.work=nil}}
            do{try await operation(id)}
            catch{
                guard self.generation==id,!Task.isCancelled else{return}
                self.status=error.localizedDescription
            }
        }
    }
    func connect(apiID:String="",apiHash:String=""){
        guard Self.nativeAvailable else{status="Falta incorporar TDLib para iOS al proyecto.";return}
        guard key==nil,let vault,let disk else{return}
        launch{[weak self] id in
            guard let self else{return}
            _ = await self.closing?.value
            try self.current(id)
            let credentials:TelegramCredentials
            if let existing=try vault.read(){credentials=existing}
            else{
                guard let number=Int32(apiID.trimmingCharacters(in:.whitespacesAndNewlines)) else{throw NoiseError.invalidConfiguration("Introduce un API ID válido.")}
                credentials=try TelegramCredentials.create(apiID:number,apiHash:apiHash.trimmingCharacters(in:.whitespacesAndNewlines))
                try vault.save(credentials)
                self.saved=true
            }
            let session=try await self.client.begin()
            do{try self.current(id)}catch{try? await self.client.close(session);throw error}
            self.key=session;self.closing=nil
            do{
                let state=try await self.client.authorization(session)
                try self.current(id)
                if state["@type"].string==TelegramAuthorizationPhase.parameters.rawValue{
                    try await self.client.initialize(session,credentials:credentials,directory:disk.root.appendingPathComponent("telegram-ios",isDirectory:true))
                }
                try await self.advance(id,session:session,after:.parameters)
            }catch{
                if self.generation==id,self.key==session{self.key=nil;self.phase=nil;let client=self.client;self.closing=Task{do{try await client.close(session);return true}catch{return false}}}
                throw error
            }
        }
    }
    func submit(_ value:String){
        guard let key,let phase,let submission=phase.submission(value) else{return}
        launch{[weak self] id in
            guard let self else{return}
            _ = try await self.client.request(key,submission.method,submission.body)
            try await self.advance(id,session:key,after:phase)
        }
    }
    func refresh(){
        guard let key else{return}
        launch{[weak self] id in guard let self else{return};try await self.advance(id,session:key,after:nil)}
    }
    private func advance(_ id:UUID,session:UUID,after:TelegramAuthorizationPhase?)async throws{
        // TDLib state changes can arrive after its acknowledgement. Poll only briefly
        // while an explicit authentication action is running, never in background.
        for attempt in 0..<25{
            try current(id)
            let value=try await client.authorization(session)
            try current(id)
            guard let next=TelegramAuthorizationPhase(rawValue:value["@type"].string ?? "") else{
                status="Estado de autenticación no compatible. Actualiza TDLib."
                return
            }
            phase=next
            if next == .ready{
                do{try await confirmAccount(id,session:session)}
                catch{if generation==id{accountName="";botVerified=false;phase=nil;key=nil;let client=self.client;closing=Task{do{try await client.close(session);return true}catch{return false}}};throw error}
                return
            }
            if next == .closed{key=nil;phase=nil;status="Conexión cerrada.";let client=self.client;closing=Task{do{try await client.close(session);return true}catch{return false}};return}
            if next != after || attempt==24{return}
            try await Task.sleep(for:.milliseconds(200))
        }
    }
    private func confirmAccount(_ id:UUID,session:UUID)async throws{
        let user=try await client.request(session,"getMe")
        try current(id)
        guard let account=TelegramValue.integer(user["id"]),account>0 else{throw NoiseError.invalidResponse}
        guard identity==nil || identity?.account==account else{throw NoiseError.invalidConfiguration("La cuenta no coincide con la vinculación guardada.")}
        guard let disk else{throw NoiseError.changedAccount}
        let stored=identity ?? Identity(account:account)
        try disk.write(stored,name:"telegram-identity")
        identity=stored
        accountName=[user["first_name"].string,user["last_name"].string].compactMap{$0}.joined(separator:" ")
        if accountName.isEmpty{accountName="Cuenta de Telegram"}
        if let bot=stored.bot{
            do{try await verify(id,session:session,name:bot,expected:stored.botID)}
            catch{try current(id);status="Cuenta conectada; no se pudo comprobar el bot guardado."}
        }
    }
    func verifyBot(_ value:String){
        guard let session=key,phase == .ready,!accountName.isEmpty else{return}
        guard let name=TelegramValue.botUsername(value) else{status="Introduce un @usuario de bot válido.";return}
        launch{[weak self] id in guard let self else{return};try await self.verify(id,session:session,name:name,expected:nil)}
    }
    private func verify(_ id:UUID,session:UUID,name:String,expected:Int64?)async throws{
        let chat=try await client.request(session,"searchPublicChat",["username":.string(name)])
        try current(id)
        guard chat["type"]["@type"].string=="chatTypePrivate",let number=TelegramValue.integer(chat["type"]["user_id"]),number>0 else{throw NoiseError.invalidConfiguration("El usuario no identifica un bot.")}
        let user=try await client.request(session,"getUser",["user_id":.number(Double(number))])
        try current(id)
        guard let bot=TelegramValue.verifiedBotID(chat:chat,user:user,username:name),expected==nil || expected==bot else{throw NoiseError.invalidConfiguration("La identidad del bot no coincide.")}
        guard var identity,let disk else{throw NoiseError.changedAccount}
        identity.bot=name;identity.botID=bot
        try disk.write(identity,name:"telegram-identity")
        self.identity=identity;botName=name;botVerified=true;status="Bot identificado correctamente."
    }
    func forget(){
        guard !busy,key==nil,let vault,let disk else{return}
        // Delete locally only once the client has completely released its database.
        launch{[weak self] id in
            guard let self else{return}
            let closed=await self.closing?.value ?? true
            let idle=await self.client.isIdle()
            try self.current(id)
            guard closed,idle else{throw NoiseError.invalidConfiguration("Cierra y vuelve a abrir Nøise antes de eliminar la sesión.")}
            let folder=disk.root.appendingPathComponent("telegram-ios",isDirectory:true)
            if FileManager.default.fileExists(atPath:folder.path){try FileManager.default.removeItem(at:folder)}
            try disk.removeState(name:"telegram-identity")
            try vault.remove()
            self.saved=false;self.identity=nil;self.botName="";self.status="Vinculación local eliminada."
        }
    }
}

@MainActor
struct MobileTelegramFilesInfo:View{
    @ObservedObject var service:MobileTelegramLink
    @State private var apiID=""
    @State private var apiHash=""
    @State private var input=""
    @State private var bot=""
    @State private var confirmForget=false
    private var prompt:String{
        switch service.phase{
        case .phone:return "Número con prefijo internacional"
        case .code,.emailCode:return "Código de verificación"
        case .password:return "Contraseña de dos pasos"
        case .email:return "Correo electrónico"
        default:return ""
        }
    }
    var body:some View{
        List{
            Section("Cuenta de Telegram"){
                if !service.allowed{Text("Disponible para la cuenta propietaria de Nøise.").foregroundStyle(.secondary)}
                else if !MobileTelegramLink.nativeAvailable{
                    Label("Falta TDLib para iOS",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                    Text("En el Mac, prepara el framework TDLib según Apps/NoiseiOS/README.md y vuelve a compilar.").font(.caption)
                }else if !service.available{Text("Conecta a internet para vincular Telegram.")}
                else if service.phase == .ready,!service.accountName.isEmpty{
                    Label(service.accountName,systemImage:"checkmark.circle.fill").foregroundStyle(.green)
                }else if !prompt.isEmpty{
                    if service.phase == .password{SecureField(prompt,text:$input)}
                    else{TextField(prompt,text:$input).textContentType(service.phase == .code ? .oneTimeCode:nil).textInputAutocapitalization(.never).autocorrectionDisabled()}
                    Button("Continuar"){let value=input;input="";service.submit(value)}.disabled(input.isEmpty || service.busy)
                }else if service.phase != nil{
                    Text("Completa la verificación en Telegram si se solicita.").font(.subheadline)
                    Button("Comprobar estado"){service.refresh()}.disabled(service.busy)
                }else if service.saved{
                    Button("Recuperar sesión"){service.connect()}.disabled(service.busy)
                }else{
                    TextField("API ID",text:$apiID).keyboardType(.numberPad)
                    SecureField("API hash",text:$apiHash)
                    Link("Obtener credenciales de Telegram",destination:URL(string:"https://my.telegram.org")!)
                    Button("Vincular cuenta"){let hash=apiHash;apiHash="";service.connect(apiID:apiID,apiHash:hash)}.disabled(apiID.isEmpty || apiHash.isEmpty || service.busy)
                }
                if service.busy{ProgressView("Conectando…")}
                if service.phase != nil || service.busy{Button("Cerrar conexión"){service.suspend();input=""}}
                else if service.saved{Button("Eliminar vinculación local",role:.destructive){confirmForget=true}.disabled(!service.available)}
            }
            if service.allowed{
                Section("Bot"){
                    if !service.botName.isEmpty{
                        Label("@"+service.botName,systemImage:service.botVerified ? "checkmark.seal.fill":"person.crop.circle.badge.checkmark")
                        Text(service.botVerified ? "Identidad comprobada":"Identidad guardada · pendiente de comprobar").font(.caption).foregroundStyle(.secondary)
                    }
                    if service.phase == .ready,!service.accountName.isEmpty{
                        TextField("@usuario del bot",text:$bot).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Verificar y vincular bot"){service.verifyBot(bot)}.disabled(bot.isEmpty || service.busy)
                    }
                    Text("Vinculación de identidad; no envía mensajes ni solicita archivos al bot.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !service.status.isEmpty{Section{Text(service.status).font(.caption)}}
            Section("Archivos propios o autorizados"){
                Text("Guarda el audio que recibiste en Telegram en Archivos, después selecciónalo en Añadir música.").font(.subheadline)
                Link("Abrir Telegram",destination:URL(string:"https://t.me/")!)
            }
        }.navigationTitle("Telegram")
            .onAppear{bot=service.botName;if service.saved,service.available,MobileTelegramLink.nativeAvailable{service.connect()}}
            .onDisappear{service.suspend();input="";apiHash=""}
            .onChange(of:service.phase){_,_ in input=""}
            .onChange(of:service.available){_,active in if active,service.saved,MobileTelegramLink.nativeAvailable{service.connect()}}
            .confirmationDialog("¿Eliminar la sesión local?",isPresented:$confirmForget,titleVisibility:.visible){
                Button("Eliminar",role:.destructive){service.forget()}
                Button("Cancelar",role:.cancel){}
            }message:{Text("Puedes revocar la sesión del dispositivo desde Ajustes de Telegram.")}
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
                        NavigationLink("Administrar"){MobileImportPage(importer:importer,telegram:model.telegramLink)}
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
                    NavigationLink{MobileTelegramFilesInfo(service:model.telegramLink)}label:{Label("Importar archivos desde Telegram",systemImage:"paperplane")}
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
