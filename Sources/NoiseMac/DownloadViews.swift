import SwiftUI
import Combine
import NoiseCore

@MainActor
struct DownloadStatusButton:View{
    let model:AppModel
    @State private var job:DownloadJob?
    @State private var progress:Double?
    @State private var downloaded=false
    @State private var appearanceRevision=0
    var track:Track
    var body:some View{
        let _=appearanceRevision
        Group{if let job{
            Button{model.toggleDownload(track)}label:{
                ZStack{
                    switch job.phase{
                    case .active:
                        if let value=progress{
                            Circle().stroke(model.color.opacity(0.2),lineWidth:2.5).frame(width:20,height:20)
                            Circle().trim(from:0,to:max(0,min(1,value))).stroke(model.color,style:StrokeStyle(lineWidth:2.5,lineCap:.round)).rotationEffect(.degrees(-90)).frame(width:20,height:20)
                            Image(systemName:"xmark").font(.system(size:8,weight:.semibold)).foregroundStyle(model.color)
                        }else{ProgressView().controlSize(.small)}
                    case .pending:
                        Image(systemName:"clock.arrow.circlepath").foregroundStyle(.secondary)
                    case .failed:
                        Image(systemName:"arrow.clockwise.circle").foregroundStyle(.orange)
                    }
                }.frame(width:32,height:32)
            }.buttonStyle(.plain).help(job.phase == .failed ? "Reintentar descarga":"Cancelar descarga").accessibilityLabel(job.phase == .failed ? "Reintentar descarga":"Cancelar descarga")
        }else{
            IconButton(symbol:downloaded ? "checkmark.circle.fill":"arrow.down.circle",
                       label:downloaded ? "Quitar descarga":"Descargar",
                       color:downloaded ? model.color:.secondary){model.toggleDownload(track)}
        }}.onAppear{job=model.downloadJob(track.id);downloaded=model.downloadIDs.contains(track.id);progress=model.downloadProgress[track.id]}
        .onReceive(model.$downloadQueue.receive(on:RunLoop.main).map{_ in model.downloadJob(track.id)}.removeDuplicates()){job=$0}
        .onReceive(model.$downloadProgress.map{$0[track.id]}.removeDuplicates()){progress=$0}
        .onReceive(model.$downloadIDs.map{$0.contains(track.id)}.removeDuplicates()){downloaded=$0}
        .onReceive(model.artworkChanges){_ in appearanceRevision+=1}
    }
}
@MainActor
struct DownloadsCenterView:View{
    let model:AppModel
    let rows:[Track]
    @State private var albumID:String?
    @State private var playlistID:String?
    private var saved:Set<String>{Set(rows.map(\.id))}
    private var selected:[Track]{
        if let albumID{return rows.filter{$0.albumKey==albumID}}
        if let playlistID,let playlist=model.playlist(playlistID){let ids=saved;return model.items(playlist).filter{ids.contains($0.id)}}
        return rows
    }
    var body:some View{
        VStack(alignment:.leading,spacing:20){
            VStack(alignment:.leading,spacing:5){
                Text("Centro de descargas").font(.system(size:31,weight:.bold))
                Text("\(rows.count) canciones disponibles sin internet").font(.callout).foregroundStyle(.secondary)
            }
            if model.account != nil{
                HStack{
                    Label("Descargas",systemImage:"arrow.down.circle").font(.headline)
                    Button("Subidas"){model.navigate(.imports)}.buttonStyle(.bordered)
                    Spacer()
                    Button{model.settings=true}label:{Label("Ajustes",systemImage:"gearshape")}.buttonStyle(.bordered)
                }
                DownloadQueuePanel(model:model)
            }
            if albumID != nil || playlistID != nil{
                Button{albumID=nil;playlistID=nil}label:{Label("Todas las descargas",systemImage:"chevron.left")}.buttonStyle(.plain)
                SectionTitle(title:playlistID.flatMap{model.playlist($0)?.name} ?? selected.first?.albumLabel ?? "Descargas")
            }else{
                let ids=saved
                let playlists=model.playlists.filter{$0.trackIDs.contains(where:{ids.contains($0)})}
                if !playlists.isEmpty{
                    SectionTitle(title:"Playlists descargadas")
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
                        ForEach(playlists){playlist in
                            let available=model.items(playlist).filter{ids.contains($0.id)}
                            CoverCard(model:model,song:available.first,title:playlist.name,subtitle:"\(available.count) de \(playlist.trackIDs.count) guardadas",personalCover:playlist.cover,collection:available){
                                playlistID=playlist.id;albumID=nil
                            }
                        }
                    }
                }
                let albums=ArtistLibrary.groups(rows)
                if !albums.isEmpty{
                    SectionTitle(title:"Álbumes descargados")
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
                        ForEach(albums){album in
                            CoverCard(model:model,song:album.tracks.first,title:album.title,subtitle:"\(album.tracks.count) guardadas"){
                                albumID=album.id;playlistID=nil
                            }
                        }
                    }
                }
                SectionTitle(title:"Canciones descargadas")
            }
            HStack{
                Button{if let first=selected.first{model.play(first,in:selected)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
                Button{let shuffled=selected.shuffled();if let first=shuffled.first{model.play(first,in:shuffled)}}label:{Label("Aleatorio",systemImage:"shuffle")}.buttonStyle(.bordered).disabled(selected.isEmpty)
            }
            TrackList(model:model,tracks:selected)
        }
    }
}
@MainActor
struct DownloadQueuePanel:View{
    let model:AppModel
    @State private var queue=DownloadQueue()
    @State private var progress:[String:Double]=[:]
    @State private var expanded=true
    private func metrics(_ title:String,_ count:Int,_ icon:String,_ color:Color)->some View{
        VStack(alignment:.leading,spacing:7){
            Label(title,systemImage:icon).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(String(count)).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
            .background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:10))
    }
    var body:some View{
        if model.account != nil{
            VStack(alignment:.leading,spacing:12){
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text("Descargas").font(.title3.bold())
                        Text(queue.paused ? "Cola pausada":model.isOffline ? "Modo sin conexión":"\(queue.jobs.count) pendientes o en proceso")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Sin conexión",isOn:Binding(get:{model.offlinePrefs.offlineOnly},set:{value in
                        var prefs=model.offlinePrefs;prefs.offlineOnly=value;model.setOfflinePreferences(prefs)
                    })).toggleStyle(.switch).controlSize(.small)
                    Button(queue.paused ? "Reanudar":"Pausar"){
                        model.pauseDownloads(!queue.paused)
                    }.buttonStyle(.bordered).disabled(queue.jobs.isEmpty)
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:115),spacing:8)],spacing:8){
                    metrics("Activas",queue.jobs.filter{$0.phase == .active}.count,"arrow.down.circle",model.color)
                    metrics("Pendientes",queue.jobs.filter{$0.phase == .pending}.count,"clock",.primary)
                    metrics("Fallidas",queue.jobs.filter{$0.phase == .failed}.count,"exclamationmark.triangle",.orange)
                    metrics("Guardadas",model.downloadIDs.count,"checkmark.circle",.primary)
                }
                if queue.jobs.isEmpty{
                    Label("Nada descargando",systemImage:"checkmark.circle").font(.caption).foregroundStyle(.secondary)
                }
                if !queue.jobs.isEmpty{
                    DisclosureGroup("Cola de descargas",isExpanded:$expanded){
                        ScrollView{
                            LazyVStack(spacing:10){
                                ForEach(queue.jobs){job in
                                    HStack(spacing:10){
                                        SongArt(model:model,track:job.track,radius:7).frame(width:40,height:40)
                                        VStack(alignment:.leading,spacing:5){
                                            Text(job.track.title).font(.callout.weight(.semibold)).lineLimit(1)
                                            switch job.phase{
                                            case .active:
                                                if let value=progress[job.id]{
                                                    ProgressView(value:value).tint(model.color)
                                                    Text("\(Int(value*100)) %").font(.caption2).foregroundStyle(.secondary)
                                                }else{Text("Descargando…").font(.caption).foregroundStyle(.secondary)}
                                            case .pending:
                                                Text(queue.paused ? "En pausa":model.isOffline ? "Esperando conexión":job.error == nil ? "En cola":"En cola · reintento pendiente").font(.caption).foregroundStyle(.secondary)
                                            case .failed:
                                                Text(job.error ?? "No se pudo descargar").font(.caption).foregroundStyle(.orange).lineLimit(2)
                                            }
                                        }
                                        Spacer(minLength:5)
                                        if job.phase == .failed{IconButton(symbol:"arrow.clockwise",label:"Reintentar"){model.retryDownload(job.id)}}
                                        IconButton(symbol:"xmark",label:"Quitar de la cola"){model.cancelDownload(job.id)}
                                    }
                                }
                            }.padding(.vertical,7)
                        }.frame(maxHeight:240)
                    }
                }
            }.padding(15).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:14))
            .onAppear{queue=model.downloadQueue;progress=model.downloadProgress}
            .onReceive(model.$downloadQueue.removeDuplicates().receive(on:RunLoop.main)){queue=$0}
            .onReceive(model.$downloadProgress.removeDuplicates().throttle(for:.milliseconds(150),scheduler:RunLoop.main,latest:true)){progress=$0}
        }
    }
}
@MainActor
struct OfflineSettingsPanel:View{
    let model:AppModel
    private struct Snapshot:Equatable {
        let prefs:OfflinePreferences
        let account:Bool,all:Bool,automatic:Bool,offline:Bool
        let status:String
        let limit:Int
        @MainActor init(_ model:AppModel){
            prefs=model.offlinePrefs;account=model.account != nil;all=model.automaticDownloads.all
            automatic=model.automaticEnabled;offline=model.isOffline
            status=automatic ? model.automaticStatus:"";limit=model.downloadLimit
        }
    }
    @State private var snapshot:Snapshot?
    private var state:Snapshot{snapshot ?? Snapshot(model)}
    private func refresh(){let next=Snapshot(model);if snapshot != next{snapshot=next}}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Descargas y calidad").font(.headline)
            if state.account{
                Toggle("Descargar toda la música",isOn:Binding(get:{state.all},set:{model.setAutomaticAll($0)}))
                if state.automatic{Text(state.status).font(.caption).foregroundStyle(.secondary)}
                Text("Incluye las nuevas canciones de las colecciones activadas.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Calidad de descarga",selection:binding(\.downloadQuality)){
                ForEach(AudioQuality.allCases){Text($0.label).tag($0)}
            }
            Picker("Calidad de streaming",selection:binding(\.streamQuality)){
                ForEach(AudioQuality.allCases){Text($0.label).tag($0)}
            }
            Toggle("Procesos de bajo consumo",isOn:binding(\.lowConsumption))
            Toggle("Ajuste inteligente",isOn:Binding(get:{state.prefs.adaptive != false},set:{ value in
                var prefs=model.offlinePrefs
                prefs.adaptive=value
                model.setOfflinePreferences(prefs)
            }))
            if state.prefs.adaptive != false {
                Text("Reduce las descargas nuevas si hay presión de memoria, exceso de temperatura o ahorro de energía.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Máximo de \(state.limit) descargas simultáneas. Los archivos locales siempre tienen prioridad.").font(.caption).foregroundStyle(.secondary)
            Toggle("Modo sin conexión",isOn:binding(\.offlineOnly))
            Divider()
            if state.offline && !state.prefs.offlineOnly{Text("Sin red. La sincronización volverá automáticamente cuando haya conexión.").font(.caption).foregroundStyle(.secondary)}
            StorageUsageView(model:model)
        }.onAppear{refresh()}
        .onReceive(model.$offlinePrefs.removeDuplicates().receive(on:RunLoop.main)){_ in refresh()}
        .onReceive(model.$automaticDownloads.removeDuplicates().receive(on:RunLoop.main)){_ in refresh()}
        .onReceive(model.offlineSettingsChanges){_ in refresh()}
    }
    private func binding<Value>(_ key:WritableKeyPath<OfflinePreferences,Value>)->Binding<Value>{
        Binding(get:{state.prefs[keyPath:key]},set:{value in
            var prefs=model.offlinePrefs;prefs[keyPath:key]=value;model.setOfflinePreferences(prefs)
        })
    }
}
