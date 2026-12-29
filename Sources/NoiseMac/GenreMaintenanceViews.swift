import SwiftUI
import NoiseCore

@MainActor
struct ImportGenreStatus:View{
    @ObservedObject var service:ImportGenreIndexer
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
