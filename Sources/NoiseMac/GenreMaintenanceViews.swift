import SwiftUI
import NoiseCore

/// Local, per-account queue. A failed genre lookup cannot block publication of
/// the audio and never overwrites an existing shared index record.
@MainActor
final class ImportGenreCoordinator:ObservableObject{
    @Published private(set) var jobs:[ImportGenreJob]=[]
    @Published private(set) var active=false
    private weak var model:AppModel?
    private var disk:OfflineStore?
    private var epoch=UUID()
    private var task:Task<Void,Never>?
    private var cache:[String:JSONValue]=[:]
    func configure(_ model:AppModel){
        stop();self.model=model;disk=model.store
        jobs=(try? model.store.read([ImportGenreJob].self,name:"import-genres")) ?? []
        pump()
    }
    func stop(){epoch=UUID();task?.cancel();task=nil;active=false;cache=[:]}
    func suspend(){epoch=UUID();task?.cancel();task=nil;active=false}
    private func save(_ next:[ImportGenreJob])->Bool{
        do{try disk?.write(next,name:"import-genres");jobs=next;return true}catch{return false}
    }
    func add(_ job:ImportJob){
        guard !jobs.contains(where:{$0.id==job.id}) else{return}
        var track=Track(id:job.id,title:job.title,artist:job.artist,album:job.album,duration:job.duration)
        track.artists=[job.artist]
        _=save(jobs+[ImportGenreJob(track:track)]);pump()
    }
    func retry(){
        var copy=jobs
        for i in copy.indices{copy[i].failedAttempts=0;copy[i].retryAt=nil}
        if save(copy){pump()}
    }
    func pump(){
        guard task==nil,let model,model.account != nil,!model.isOffline,!model.catalogMutation,let client=model.socialClient,let uid=model.account?.id,
              jobs.contains(where:{$0.failedAttempts<4}) else{return}
        let key=epoch
        task=Task{[weak self] in
            guard let self else{return}
            defer{if epoch==key{active=false;task=nil}}
            while epoch==key,!Task.isCancelled,!model.isOffline,!model.catalogMutation{
                guard let index=jobs.firstIndex(where:{$0.failedAttempts<4 && ($0.retryAt ?? .distantPast)<=Date()})else{
                    active=false
                    if let next=jobs.filter({$0.failedAttempts<4}).compactMap(\.retryAt).min(){
                        do{try await Task.sleep(for:.seconds(max(1,next.timeIntervalSinceNow)))}catch{return}
                        continue
                    }
                    return
                }
                let job=jobs[index]
                active=true
                do{
                    if let group=GenreGroup.groups([job.track]).first{
                        let album:JSONValue
                        if let cached=cache[group.id]{album=cached}
                        else{
                            album=try await client.deezerGenreAlbum(group,expectedUID:uid)
                            guard epoch==key,!Task.isCancelled else{return}
                            if cache.count>=32,let first=cache.keys.first{cache.removeValue(forKey:first)}
                            cache[group.id]=album
                        }
                        let rows=GenreMatch.deezer(group,album:album)
                        if !rows.isEmpty{_=try await client.publishGenreRows(rows,upload:true,expectedUID:uid)}
                    }
                    guard epoch==key,!Task.isCancelled else{return}
                    if !save(jobs.filter{$0.id != job.id}){return}
                    if model.catalog.contains(where:{$0.id==job.id}){model.receiveCatalogApproval([job.id])}
                }catch{
                    guard epoch==key,!Task.isCancelled else{return}
                    var copy=jobs
                    guard let i=copy.firstIndex(where:{$0.id==job.id})else{continue}
                    copy[i].failedAttempts+=1
                    copy[i].retryAt=Date().addingTimeInterval(Double([60,180,600,3600][min(3,copy[i].failedAttempts-1)]))
                    if !save(copy){return}
                }
                active=false
                do{try await Task.sleep(for:.milliseconds(1250))}catch{return}
            }
        }
    }
}

@MainActor
struct ImportGenreStatus:View{
    @ObservedObject var service:ImportGenreCoordinator
    var body:some View{
        if !service.jobs.isEmpty{
            HStack{
                Label("\(service.jobs.count) metadatos por completar",systemImage:"music.note.list").font(.caption)
                Spacer()
                if service.active{ProgressView().controlSize(.small)}
                if service.jobs.contains(where:{$0.failedAttempts>=4}){Button("Reintentar"){service.retry()}.buttonStyle(.bordered)}
            }.foregroundStyle(.secondary)
        }
    }
}

@MainActor
struct GenreMaintenancePanel:View{
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var job:GenreSyncJob?
    @State private var work:Task<Void,Never>?
    @State private var status=""
    @State private var provider=""
    @State private var publishing=false
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack{Text("Índice de géneros y datos").font(.title2.bold());Spacer();Button("Cerrar"){work?.cancel();dismiss()}.disabled(publishing).keyboardShortcut(.cancelAction)}
            Text("Consulta álbumes que aún no tienen una referencia guardada. Spotify se intenta primero cuando está vinculado; Deezer completa los faltantes. Los resultados permanecen locales hasta publicarlos.").font(.callout).foregroundStyle(.secondary)
            if let job{
                ProgressView(value:Double(job.cursor),total:Double(max(1,job.groups.count)))
                HStack{Text("\(job.cursor) / \(job.groups.count) álbumes");Spacer();Text("\(job.rows.count) canciones confirmadas")}.font(.caption).monospacedDigit()
                if job.missing>0{Text("\(job.missing) canciones sin coincidencia segura.").font(.caption).foregroundStyle(.secondary)}
                if !provider.isEmpty{Text(provider).font(.caption).foregroundStyle(.secondary)}
                if !job.failures.isEmpty{Text(job.failures.last ?? "").font(.caption).foregroundStyle(.secondary)}
                if job.finished{
                    Button("Publicar índice"){publish()}.buttonStyle(.borderedProminent).disabled(job.rows.isEmpty || publishing || model.isOffline || model.catalogMutation)
                    Button("Descartar búsqueda"){model.discardGenreSync();self.job=nil}.disabled(publishing)
                }else if work==nil{
                    Button("Reanudar búsqueda"){start()}.buttonStyle(.borderedProminent).disabled(model.isOffline || model.catalogMutation)
                    Button("Descartar búsqueda"){model.discardGenreSync();self.job=nil}.disabled(publishing)
                }
            }else{
                Button("Buscar géneros faltantes"){start()}.buttonStyle(.borderedProminent).disabled(work != nil || publishing || model.isOffline || model.catalogMutation)
            }
            if work != nil{Button("Pausar"){work?.cancel()}}
            if publishing{ProgressView("Publicando índice…").controlSize(.small)}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
        }.padding(24).frame(width:560).interactiveDismissDisabled(publishing)
            .onAppear{job=model.savedGenreSync()}
            .onDisappear{work?.cancel()}
    }
    private func start(){
        status="";provider=""
        work=Task{defer{work=nil}
            do{job=try await model.continueGenreSync(job){current,label in job=current;provider=label}}
            catch{if !Task.isCancelled{status=error.localizedDescription};job=model.savedGenreSync()}
        }
    }
    private func publish(){
        guard let job else{return}
        publishing=true
        Task{defer{publishing=false}
            do{let n=try await model.publishGenreSync(job);self.job=nil;status="Índice actualizado · \(n) canciones."}
            catch{status=error.localizedDescription}
        }
    }
}
