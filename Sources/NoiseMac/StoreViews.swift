import SwiftUI
import NoiseCore

@MainActor
struct StoreView:View{
    @ObservedObject var model:AppModel
    @ObservedObject var preview:NativePreview
    var initialSelection:StoreItem?=nil
    @State private var query=""
    @State private var kind:StoreKind = .track
    @State private var items:[StoreItem]=[]
    @State private var matches:[String:Track]=[:]
    @State private var selected:StoreItem?
    @State private var loading=false
    @State private var hasNext=false
    @State private var error=""
    @State private var offset=0
    @State private var task:Task<Void,Never>?
    private var matchedTracks:[Track] {
        var seen=Set<String>()
        return items.compactMap { matches[$0.id] }.filter { seen.insert($0.id).inserted }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:17){
            Text("Tienda integrada").font(.largeTitle.bold())
            if !model.storeEnabled{
                EmptyMessage(icon:"music.note.list",title:"Tienda desactivada",detail:"Activa la búsqueda de catálogo.")
                Button("Activar tienda"){model.setStoreEnabled(true)}.buttonStyle(.borderedProminent)
            }else if model.isOffline{
                Label("Sin conexión · Solo música disponible en este Mac",systemImage:"wifi.slash")
                TextField("Buscar en tu música",text:$query).textFieldStyle(.roundedBorder)
                let rows = query.isEmpty ? model.searchableTracks : model.rankedSearch(query)
                TrackList(model:model,tracks:rows)
            }else{
                if selected == nil, model.spotify != nil { SpotifyImport(model:model) }
                if model.telegram.owner { Button { model.navigate(.telegram) } label: { Label("Telegram",systemImage:"paperplane") } }
                if let selected{
                    HStack{
                        IconButton(symbol:"chevron.left",label:"Volver a resultados"){
                            if selected==initialSelection{model.back()}else{self.selected=initialSelection;search()}
                        }
                        StoreArt(url:selected.cover,size:76)
                        VStack(alignment:.leading){Text(selected.title).font(.title2.bold());Text(selected.artist).foregroundStyle(.secondary)}
                    }
                }else{
                    HStack{TextField("Buscar en "+model.providerName,text:$query).textFieldStyle(.roundedBorder).onSubmit{search()};Button("Buscar"){search()}.buttonStyle(.borderedProminent)}
                    Picker("Catálogo",selection:$kind){ForEach(StoreKind.allCases){Text($0.label).tag($0)}}.pickerStyle(.segmented).onChange(of:kind){_,_ in search()}
                }
                if loading{ProgressView().controlSize(.small)}
                if !error.isEmpty{Text(error).font(.callout).foregroundStyle(.secondary)}
                if let selected, selected.kind == .album || selected.kind == .playlist {
                    if model.telegram.owner,let link=selected.telegramLink,!hasNext,!loading {
                        let missing=items.filter{matches[$0.id]==nil}
                        if !missing.isEmpty {
                            Button("Solicitar "+String(missing.count)+" faltantes en Telegram"){
                                if missing.count<=5 {model.telegram.enqueueLinks(missing.compactMap(\.telegramLink))}
                                else {model.telegram.enqueue(link)}
                                model.navigate(.telegram)
                            }
                        }
                    }
                    StoreCollectionActions(model:model,item:selected,tracks:matchedTracks,total:items.count,partial:hasNext,loading:loading)
                } else if selected == nil, let first=items.first {
                    Text(first.id.hasPrefix("s") ? "Spotify" : "Deezer").font(.caption.bold()).foregroundStyle(.secondary)
                }
                LazyVStack(spacing:8) { ForEach(items){item in row(item)} }
                if hasNext{Button("Cargar más"){search(more:true)}.buttonStyle(.bordered).disabled(loading)}
            }
        }.task(id:initialSelection){if let initialSelection{selected=initialSelection;search()}}.onDisappear{task?.cancel()}
            .onChange(of:model.isOffline) { _,offline in
                if offline { task?.cancel();loading=false }
                else if selected != nil || !query.isEmpty { search() }
            }
    }
    private func row(_ item:StoreItem)->some View{
        let local=matches[item.id]
        return HStack(spacing:10){
            Button{
                if item.kind == .track{if let local{model.play(local,in:selected == nil ? [local] : matchedTracks)}else{model.startPreview(item)}}
                else if initialSelection != nil{model.navigate(.storeCollection(item))}else{selected=item;search()}
            }label:{
                ZStack{StoreArt(url:item.cover,size:49)
                    if item.kind == .track && preview.item?.id==item.id{Circle().stroke(.white.opacity(0.25),lineWidth:2);Circle().trim(from:0,to:preview.progress).stroke(.white,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90));Image(systemName:"pause.fill").foregroundStyle(.white)}
                }.frame(width:49,height:49)
            }.buttonStyle(.plain).disabled(item.kind == .track && local==nil && item.preview==nil)
            VStack(alignment:.leading,spacing:4){Text(item.title).font(.headline).lineLimit(1);Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
            if item.explicit{Text("E").font(.caption2.bold()).padding(3).background(.secondary.opacity(0.13),in:RoundedRectangle(cornerRadius:3)).help("Contenido explícito")}
            Spacer()
            if local==nil,item.kind == .track,model.telegram.owner,let link=item.telegramLink {
                IconButton(symbol:"paperplane",label:"Solicitar en Telegram"){model.telegram.enqueue(link);model.navigate(.telegram)}
            }
            if let local{
                DownloadStatusButton(model:model,track:local)
                Label("En biblioteca",systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(.secondary)
                IconButton(symbol:"play.fill",label:"Reproducir"){model.play(local,in:selected == nil ? [local] : matchedTracks)}
            }else if item.kind == .track, item.preview != nil{
                IconButton(symbol:preview.item?.id==item.id ? "stop.circle":"play.circle",label:"Preview"){model.startPreview(item)}
            }else if item.kind != .track{
                IconButton(symbol:"chevron.right",label:"Abrir"){if initialSelection != nil{model.navigate(.storeCollection(item))}else{selected=item;search()}}
            }
        }.padding(6)
    }
    private func search(more:Bool=false){
        task?.cancel();if !more{items=[];matches=[:];offset=0;hasNext=false}
        let text=query.trimmingCharacters(in:.whitespacesAndNewlines),selection=selected,kind=self.kind,index=offset
        guard selection != nil || !text.isEmpty else{loading=false;return}
        let continuation=more ? items.first?.id:nil
        loading=true;error=""
        task=Task{
            do{
                let page:StorePageResult
                if let selection{page=try await model.storeCollection(selection,index:index)}
                else{page=try await model.storeSearch(kind:kind,query:text,index:index,continuing:continuation)}
                guard !Task.isCancelled else{return}
                let catalog=model.tracks
                let work=Task.detached(priority:.utility){()->[String:Track] in
                    let index=StoreMatchIndex(catalog:catalog)
                    var found:[String:Track]=[:]
                    for item in page.items{found[item.id]=index.match(item)}
                    return found
                }
                let found=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled else{return}
                var seen=Set(items.map(\.id));items+=page.items.filter{seen.insert($0.id).inserted};matches.merge(found){_,new in new}
                offset+=page.advance;hasNext=page.hasNext
            }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
            if !Task.isCancelled{loading=false}
        }
    }
}
struct StoreArt:View{
    let url:URL?,size:CGFloat
    var body:some View{
        AsyncImage(url:url){image in image.resizable().scaledToFill()}placeholder:{
            RoundedRectangle(cornerRadius:8).fill(.secondary.opacity(0.12)).overlay(Image(systemName:"music.note").foregroundStyle(.secondary))
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:8))
    }
}
@MainActor
struct PreviewToast:View{
    @ObservedObject var preview:NativePreview
    var body:some View{
        if let item=preview.item{
            HStack(spacing:10){
                IconButton(symbol:"xmark",label:"Cerrar preview"){preview.stop(resume:true)}
                VStack(alignment:.leading,spacing:4){Text("Preview").font(.caption).foregroundStyle(.secondary);Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)}
                ZStack{
                    StoreArt(url:item.cover,size:43).clipShape(Circle())
                    Circle().stroke(.secondary.opacity(0.3),lineWidth:2)
                    Circle().trim(from:0,to:preview.progress).stroke(.primary,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90))
                }.frame(width:43,height:43)
            }.padding(8).padding(.leading,3).background(.regularMaterial,in:Capsule()).shadow(radius:10,y:5)
        }
    }
}

@MainActor
private struct StoreCollectionActions:View {
    @ObservedObject var model:AppModel
    let item:StoreItem
    let tracks:[Track]
    let total:Int
    let partial:Bool
    let loading:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("\(tracks.count) disponibles en Nøise de \(total) consultadas").font(.callout).foregroundStyle(.secondary)
            if !tracks.isEmpty {
                HStack {
                    Button("Reproducir") { if let first=tracks.first { model.play(first,in:tracks) } }.buttonStyle(.borderedProminent)
                    Button("Descargar disponibles") { model.enqueueDownloads(tracks) }
                        .disabled(tracks.allSatisfy { model.downloadIDs.contains($0.id) })
                    Button("Guardar playlist") {
                        do { try model.saveImport(item.title,ids:tracks.map(\.id),download:false) }
                        catch { model.notification=error.localizedDescription }
                    }.disabled(partial || loading).help(partial ? "Carga todas las páginas antes de guardar." : "Guarda solo las canciones disponibles en Nøise.")
                }
            }
        }.padding(.bottom,6)
    }
}
