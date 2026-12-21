import SwiftUI
import NoiseCore

@MainActor
struct DownloadStatusButton:View{
    @ObservedObject var model:AppModel
    var track:Track
    var body:some View{
        if let job=model.downloadJob(track.id){
            Button{model.toggleDownload(track)}label:{
                ZStack{
                    switch job.phase{
                    case .active:
                        if let value=model.downloadProgress[track.id]{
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
            IconButton(symbol:model.downloadIDs.contains(track.id) ? "checkmark.circle.fill":"arrow.down.circle",
                       label:model.downloadIDs.contains(track.id) ? "Quitar descarga":"Descargar",
                       color:model.downloadIDs.contains(track.id) ? model.color:.secondary){model.toggleDownload(track)}
        }
    }
}
@MainActor
struct DownloadQueuePanel:View{
    @ObservedObject var model:AppModel
    @State private var expanded=true
    var body:some View{
        if model.account != nil{
            VStack(alignment:.leading,spacing:12){
                HStack{
                    VStack(alignment:.leading,spacing:4){
                        Text("Descargas").font(.title3.bold())
                        Text(model.downloadQueue.paused ? "Cola pausada":model.isOffline ? "Modo sin conexión":"\(model.downloadQueue.jobs.count) pendientes o en proceso")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Sin conexión",isOn:Binding(get:{model.offlinePrefs.offlineOnly},set:{value in
                        var prefs=model.offlinePrefs;prefs.offlineOnly=value;model.setOfflinePreferences(prefs)
                    })).toggleStyle(.switch).controlSize(.small)
                    Button(model.downloadQueue.paused ? "Reanudar":"Pausar"){
                        model.pauseDownloads(!model.downloadQueue.paused)
                    }.buttonStyle(.bordered).disabled(model.downloadQueue.jobs.isEmpty)
                }
                if !model.downloadQueue.jobs.isEmpty{
                    DisclosureGroup("Cola de descargas",isExpanded:$expanded){
                        ScrollView{
                            LazyVStack(spacing:10){
                                ForEach(model.downloadQueue.jobs){job in
                                    HStack(spacing:10){
                                        SongArt(model:model,track:job.track,radius:7).frame(width:40,height:40)
                                        VStack(alignment:.leading,spacing:5){
                                            Text(job.track.title).font(.callout.weight(.semibold)).lineLimit(1)
                                            switch job.phase{
                                            case .active:
                                                if let value=model.downloadProgress[job.id]{
                                                    ProgressView(value:value).tint(model.color)
                                                    Text("\(Int(value*100)) %").font(.caption2).foregroundStyle(.secondary)
                                                }else{Text("Descargando…").font(.caption).foregroundStyle(.secondary)}
                                            case .pending:
                                                Text(job.error == nil ? "En cola":"En cola · reintento pendiente").font(.caption).foregroundStyle(.secondary)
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
        }
    }
}
@MainActor
struct OfflineSettingsPanel:View{
    @ObservedObject var model:AppModel
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Descargas y calidad").font(.headline)
            if model.account != nil{
                Toggle("Descargar toda la música",isOn:Binding(get:{model.automaticDownloads.all},set:{model.setAutomaticAll($0)}))
                if model.automaticDownloads.enabled{Text(model.automaticStatus).font(.caption).foregroundStyle(.secondary)}
                Text("Incluye las nuevas canciones de las colecciones activadas.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Calidad de descarga",selection:binding(\.downloadQuality)){
                ForEach(AudioQuality.allCases){Text($0.label).tag($0)}
            }
            Picker("Calidad de streaming",selection:binding(\.streamQuality)){
                ForEach(AudioQuality.allCases){Text($0.label).tag($0)}
            }
            Toggle("Procesos de bajo consumo",isOn:binding(\.lowConsumption))
            Toggle("Ajuste inteligente",isOn:Binding(get:{model.offlinePrefs.adaptive != false},set:{ value in
                var prefs=model.offlinePrefs
                prefs.adaptive=value
                model.setOfflinePreferences(prefs)
            }))
            if model.offlinePrefs.adaptive != false {
                Text("Reduce las descargas nuevas si hay presión de memoria, exceso de temperatura o ahorro de energía.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Máximo de \(model.downloadLimit) descargas simultáneas. Los archivos locales siempre tienen prioridad.").font(.caption).foregroundStyle(.secondary)
            Toggle("Modo sin conexión",isOn:binding(\.offlineOnly))
            Divider()
            if model.isOffline && !model.offlinePrefs.offlineOnly{Text("Sin red. La sincronización volverá automáticamente cuando haya conexión.").font(.caption).foregroundStyle(.secondary)}
            StorageUsageView(model:model)
        }
    }
    private func binding<Value>(_ key:WritableKeyPath<OfflinePreferences,Value>)->Binding<Value>{
        Binding(get:{model.offlinePrefs[keyPath:key]},set:{value in
            var prefs=model.offlinePrefs;prefs[keyPath:key]=value;model.setOfflinePreferences(prefs)
        })
    }
}
