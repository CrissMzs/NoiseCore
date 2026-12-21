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
    var body:some View{
        VStack(alignment:.leading,spacing:17){
            Text("Tienda integrada").font(.largeTitle.bold())
            if !model.storeEnabled{
                EmptyMessage(icon:"music.note.list",title:"Tienda desactivada",detail:"Activa la búsqueda de catálogo.")
                Button("Activar tienda"){model.setStoreEnabled(true)}.buttonStyle(.borderedProminent)
            }else if model.isOffline{
                EmptyMessage(icon:"wifi.slash",title:"Sin conexión",detail:"Tu biblioteca y descargas siguen disponibles.")
            }else{
                if selected == nil, model.spotify != nil { SpotifyImport(model:model) }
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
                ForEach(items){item in row(item)}
                if hasNext{Button("Cargar más"){search(more:true)}.buttonStyle(.bordered).disabled(loading)}
            }
        }.task(id:initialSelection){if let initialSelection{selected=initialSelection;search()}}.onDisappear{task?.cancel()}
    }
    private func row(_ item:StoreItem)->some View{
        let local=matches[item.id]
        return HStack(spacing:10){
            Button{
                if item.kind == .track{if let local{model.play(local,in:[local])}else{model.startPreview(item)}}
                else if initialSelection != nil{model.navigate(.storeCollection(item))}else{selected=item;search()}
            }label:{
                ZStack{StoreArt(url:item.cover,size:49)
                    if item.kind == .track && preview.item?.id==item.id{Circle().stroke(.white.opacity(0.25),lineWidth:2);Circle().trim(from:0,to:preview.progress).stroke(.white,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90));Image(systemName:"pause.fill").foregroundStyle(.white)}
                }.frame(width:49,height:49)
            }.buttonStyle(.plain).disabled(item.kind == .track && local==nil && item.preview==nil)
            VStack(alignment:.leading,spacing:4){Text(item.title).font(.headline).lineLimit(1);Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
            if item.explicit{Text("E").font(.caption2.bold()).padding(3).background(.secondary.opacity(0.13),in:RoundedRectangle(cornerRadius:3)).help("Contenido explícito")}
            Spacer()
            if let local{
                Label("En biblioteca",systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(.secondary)
                IconButton(symbol:"play.fill",label:"Reproducir"){model.play(local,in:[local])}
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
        loading=true;error=""
        task=Task{
            do{
                let page:StorePageResult
                if let selection{page=try await model.storeCollection(selection,index:index)}
                else{page=try await model.storeSearch(kind:kind,query:text,index:index)}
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
