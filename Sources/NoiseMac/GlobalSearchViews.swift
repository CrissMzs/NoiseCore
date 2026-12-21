import SwiftUI
import NoiseCore

struct GlobalQuery:Equatable,Hashable{
    let scope:String,term:String
}
@MainActor
final class GlobalCatalogController:ObservableObject{
    @Published private(set) var key:GlobalQuery?
    @Published private(set) var result:GlobalCatalogResult?
    @Published private(set) var loading=false
    @Published private(set) var error:String?
    @Published private(set) var matches:[String:Track]=[:]
    private var generation=UUID()
    func clear(){
        generation=UUID();key=nil;result=nil;loading=false;error=nil;matches=[:]
    }
    func load(_ query:GlobalQuery,model:AppModel,direct:Bool,force:Bool=false)async{
        if key==query,result != nil,!force{return}
        generation=UUID();let epoch=generation;key=query;result=nil;matches=[:];error=nil;loading=true
        defer{if generation==epoch{loading=false}}
        do{
            if direct,!force{try await Task.sleep(for:.milliseconds(550))}
            guard isCurrent(query,model:model,epoch:epoch)else{return}
            let value=try await withThrowingTaskGroup(of:GlobalCatalogResult.self){group in
                group.addTask{
                    try await GlobalCatalogResult.lookup(query:query.term){kind,term in
                        try await model.storeSearch(kind:kind,query:term)
                    }
                }
                group.addTask{
                    try await Task.sleep(for:.seconds(28));throw SearchTimeout()
                }
                defer{group.cancelAll()}
                guard let first=try await group.next()else{throw NoiseError.invalidResponse}
                return first
            }
            guard isCurrent(query,model:model,epoch:epoch)else{return}
            let songs=value.rows[.track] ?? [],catalog=model.tracks
            let search=Task.detached(priority:.utility){()->[String:Track] in
                let index=StoreMatchIndex(catalog:catalog)
                var found:[String:Track]=[:]
                for song in songs{if let local=index.match(song){found[song.id]=local}}
                return found
            }
            let found=await withTaskCancellationHandler(operation:{await search.value},onCancel:{search.cancel()})
            guard isCurrent(query,model:model,epoch:epoch)else{return}
            matches=found;result=value
        }catch{
            if isCurrent(query,model:model,epoch:epoch){self.error=error.localizedDescription}
        }
    }
    private func isCurrent(_ query:GlobalQuery,model:AppModel,epoch:UUID)->Bool{
        generation==epoch && !Task.isCancelled && model.route == .search && model.globalCatalogScope==query.scope && model.search.trimmingCharacters(in:.whitespacesAndNewlines)==query.term
    }
    private struct SearchTimeout:LocalizedError{var errorDescription:String?{"La consulta tardó demasiado. Vuelve a intentarlo."}}
}
@MainActor
struct GlobalSearchResults:View{
    @ObservedObject var model:AppModel
    @ObservedObject var state:GlobalCatalogController
    @ObservedObject var preview:NativePreview
    let query:GlobalQuery,filter:String,direct:Bool
    let close:()->Void
    @State private var retry=0
    private struct Trigger:Hashable{let query:GlobalQuery;let retry:Int}
    private var kinds:[StoreKind]{filter=="Todo" ? GlobalCatalogResult.types:GlobalCatalogResult.types.filter{$0.label==filter}}
    var body:some View{
        VStack(alignment:.leading,spacing:19){
            HStack{
                VStack(alignment:.leading,spacing:4){
                    Text("Búsqueda global").font(.title2.bold())
                    Text(model.provider.rawValue+" · "+query.term).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !direct{Button("Biblioteca",action:close).buttonStyle(.bordered)}
            }
            if state.key != query || state.loading || state.result==nil && state.error==nil{
                VStack(spacing:10){ProgressView();Text("Buscando en la tienda…").font(.headline)}.frame(maxWidth:.infinity,minHeight:130)
            }else if let error=state.error{
                EmptyMessage(icon:"icloud.slash",title:"No se pudo completar la búsqueda",detail:error)
                Button("Reintentar"){retry+=1}.buttonStyle(.borderedProminent)
            }else if let result=state.result{
                ForEach(kinds){kind in
                    let rows=result.rows[kind] ?? []
                    if !rows.isEmpty{
                        SectionTitle(title:kind.label)
                        if kind == .track{
                            ForEach(rows){item in GlobalSongRow(model:model,preview:preview,player:model.player,item:item,local:state.matches[item.id])}
                        }else{
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:15)],alignment:.leading,spacing:16){
                                ForEach(rows){item in
                                    Button{model.navigate(.storeCollection(item))}label:{
                                        VStack(alignment:.leading,spacing:5){
                                            StoreArt(url:item.cover,size:140)
                                                .clipShape(RoundedRectangle(cornerRadius:kind == .artist ? 70:12))
                                            Text(item.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                                            Text(kind == .artist ? "Artista":item.artist.isEmpty ? kind == .playlist ? "Playlist":"Álbum":item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }.frame(width:140,alignment:.leading)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                let failures=kinds.filter{result.errors[$0] != nil}
                if !failures.isEmpty{
                    HStack{
                        Text("No se pudo consultar: "+failures.map(\.label).joined(separator:", ")).font(.caption).foregroundStyle(.secondary)
                        Spacer();Button("Reintentar"){retry+=1}
                    }.padding(10).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                }
                if kinds.allSatisfy({result.rows[$0]?.isEmpty != false}){
                    EmptyMessage(icon:"magnifyingglass",title:"Sin resultados",detail:filter=="Géneros" ? "La búsqueda global no incluye géneros. Elige otra categoría.":"Prueba con otro nombre.")
                }
            }
        }.task(id:Trigger(query:query,retry:retry)){await state.load(query,model:model,direct:direct,force:retry>0)}
    }
}
@MainActor
private struct GlobalSongRow:View{
    @ObservedObject var model:AppModel
    @ObservedObject var preview:NativePreview
    @ObservedObject var player:NativePlayer
    let item:StoreItem,local:Track?
    var body:some View{
        HStack(spacing:10){
            Button{play()}label:{
                ZStack{
                    StoreArt(url:item.cover,size:45)
                    if let local,player.track?.id==local.id{
                        RoundedRectangle(cornerRadius:8).fill(.black.opacity(0.4));NoiseMark().padding(9).foregroundStyle(.white)
                    }else if preview.item?.id==item.id{
                        Circle().stroke(.white.opacity(0.25),lineWidth:2)
                        Circle().trim(from:0,to:preview.progress).stroke(.white,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(-90))
                        Image(systemName:"pause.fill").foregroundStyle(.white)
                    }
                }.frame(width:45,height:45)
            }.buttonStyle(.plain).disabled(local==nil && item.preview==nil).help(local != nil ? "Reproducir":"Preview")
            VStack(alignment:.leading,spacing:4){
                HStack(spacing:4){
                    Text(item.title).font(.callout.weight(.semibold)).lineLimit(1)
                    if item.explicit{Text("E").font(.system(size:9,weight:.bold)).padding(3).background(.secondary.opacity(0.15),in:RoundedRectangle(cornerRadius:3)).help("Contenido explícito")}
                }
                Text([item.artist,item.album].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength:4)
            if let local{
                Image(systemName:"checkmark.circle.fill").foregroundStyle(model.color).help("En biblioteca")
                IconButton(symbol:model.isLiked(local) ? "heart.fill":"heart",label:"Favorita",color:model.isLiked(local) ? model.color:.secondary){model.toggleFavorite(local)}
            }else{
                if item.preview != nil{IconButton(symbol:preview.item?.id==item.id ? "stop.circle":"play.circle",label:"Preview"){play()}}
                if model.telegram.owner,let link=item.telegramLink {IconButton(symbol:"paperplane",label:"Solicitar en Telegram"){model.telegram.enqueue(link);model.navigate(.telegram)}}
            }
        }.padding(6)
    }
    private func play(){if let local{model.play(local,in:[local])}else{model.startPreview(item)}}
}
