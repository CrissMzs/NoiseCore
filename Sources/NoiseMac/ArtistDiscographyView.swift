import SwiftUI
import NoiseCore

/// Local releases remain visible while the selected provider is queried.
@MainActor
struct ArtistDiscographyView:View{
    let model:AppModel
    let artist:String
    let local:[ArtistAlbumGroup]
    let scope:String?
    @State private var remote:[StoreItem]=[]
    @State private var candidates:[StoreItem]=[]
    @State private var selected:StoreItem?
    @State private var selectionScope:String?
    @State private var loadedScope:String?
    @State private var loading=false
    @State private var error=""
    @State private var retry=0
    private var cards:[ArtistReleaseCard]{
        ArtistReleaseCard.merge(local:local,remote:scope != nil && loadedScope==scope ? remote:[],artist:artist)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:18){
            if scope != nil{
                HStack{
                    Text("Discografía integrada").font(.headline)
                    if loading{ProgressView().controlSize(.small);Text("Consultando catálogo…").font(.caption).foregroundStyle(.secondary)}
                    else if !remote.isEmpty,loadedScope==scope{Text(remote[0].id.hasPrefix("s") ? "Spotify":"Deezer").font(.caption).foregroundStyle(.secondary)}
                    Spacer()
                    if !loading && (!error.isEmpty || candidates.count>1){
                        Button("Actualizar"){selected=nil;retry+=1}.buttonStyle(.bordered)
                    }
                }
                if loadedScope==scope && !error.isEmpty{Text(error).font(.caption).foregroundStyle(.secondary)}
                if loadedScope==scope && !candidates.isEmpty{
                    Text("Selecciona el artista correcto").font(.caption)
                    ForEach(candidates){item in
                        Button{selected=item;selectionScope=scope;retry+=1}label:{
                            HStack{StoreArt(url:item.cover,size:36);Text(item.title);Spacer();Image(systemName:"chevron.right")}
                        }.buttonStyle(.plain)
                    }
                }
            }
            let all=cards
            releaseSection("Álbumes",all.filter{$0.kind == .album})
            releaseSection("EP",all.filter{$0.kind == .ep})
            releaseSection("Sencillos",all.filter{$0.kind == .single})
            releaseSection("Sin clasificar",all.filter{$0.kind == .unknown})
        }
        .task(id:(scope ?? "")+"|"+artist+"|"+String(retry)){
            await load(scope:scope,selection:selectionScope==scope ? selected:nil)
        }
    }
    @ViewBuilder private func releaseSection(_ title:String,_ rows:[ArtistReleaseCard])->some View{
        if !rows.isEmpty{
            SectionTitle(title:title)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
                ForEach(rows){card in
                    if let local=card.local{
                        CoverCard(model:model,song:local.tracks.first,title:card.title,subtitle:subtitle(card)){
                            // Always offer immediate access to existing local music.
                            model.navigate(.album(local.id))
                        }
                        .contextMenu{
                            if let item=card.remote{Button("Ver edición del servicio"){model.navigate(.storeCollection(item))}}
                        }
                    }else if let item=card.remote{
                        Button{model.navigate(.storeCollection(item))}label:{
                            VStack(alignment:.leading,spacing:7){
                                StoreArt(url:item.cover,size:140)
                                Text(card.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                                Text(subtitle(card)).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(width:140,alignment:.leading)
                        }.buttonStyle(NoiseCardSurface())
                    }
                }
            }
        }
    }
    private func subtitle(_ card:ArtistReleaseCard)->String{
        let year=card.year>0 ? String(card.year)+" · ":""
        if let local=card.local{
            if let count=card.remote?.trackCount,count>local.tracks.count{return year+"\(local.tracks.count) de \(count) en biblioteca"}
            return year+"\(local.tracks.count) canciones"
        }
        return year+(card.remote?.trackCount.map{"\($0) canciones · Catálogo"} ?? "Catálogo")
    }
    private func load(scope:String?,selection:StoreItem?)async{
        remote=[];candidates=[];error="";loadedScope=scope
        guard let scope else{loading=false;return}
        loading=true
        defer{if !Task.isCancelled{loading=false}}
        var providerHint:String?
        for attempt in 0...1{
            do{
                let item:StoreItem
                if let selection,attempt==0{item=selection}
                else{
                    let page=try await model.storeSearch(kind:.artist,query:artist,continuing:providerHint)
                    try Task.checkCancellation()
                    guard model.globalCatalogScope==scope else{return}
                    let key=ArtistReleaseCard.identity(artist)
                    let exact=page.items.filter{ArtistReleaseCard.identity($0.title)==key}
                    guard !exact.isEmpty else{
                        if attempt==0,model.provider == .automatic,page.items.first?.id.hasPrefix("s")==true{providerHint="d";continue}
                        error="No se encontró una coincidencia exacta en el servicio.";return
                    }
                    if exact.count>1{candidates=exact;return}
                    item=exact[0]
                }
                providerHint=item.id.hasPrefix("s") ? "s":"d"
                var offset=0,seen=Set<String>(),results:[StoreItem]=[]
                while true{
                    try Task.checkCancellation()
                    guard model.globalCatalogScope==scope else{return}
                    let page=try await model.storeCollection(item,index:offset)
                    try Task.checkCancellation()
                    guard model.globalCatalogScope==scope else{return}
                    let valid=page.items.filter{album in
                        album.kind == .album && (album.artistIDs.isEmpty || album.artistIDs.contains(item.id))
                    }
                    results += valid.filter{seen.insert($0.id).inserted}
                    remote=results
                    if !page.hasNext{break}
                    guard page.advance>0,offset+page.advance<=5000 else{
                        error="El servicio limitó la discografía. Se muestran las páginas disponibles.";break
                    }
                    offset+=page.advance
                }
                return
            }catch{
                guard !Task.isCancelled,model.globalCatalogScope==scope else{return}
                if attempt==0,selection==nil,model.provider == .automatic,providerHint=="s",remote.isEmpty{
                    providerHint="d";continue
                }
                self.error=error.localizedDescription;return
            }
        }
    }
}
