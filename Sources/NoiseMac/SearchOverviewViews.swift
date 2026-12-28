import SwiftUI
import NoiseCore

@MainActor
struct SearchFeaturedCollection:View{
    @ObservedObject var model:AppModel
    let group:SearchCollection
    var body:some View{
        if group.kind == .artist{
            SearchFeaturedArtist(model:model,name:group.label)
        }else{
            VStack(alignment:.leading,spacing:10){
                SectionTitle(title:"Destacado")
                CoverCard(model:model,song:group.tracks.first,title:group.label,subtitle:group.kind.rawValue){
                    model.navigate(group.kind == .album ? .album(group.key):.genre(group.key))
                }
            }
        }
    }
}
@MainActor
struct GenreCardsView:View{
    @ObservedObject var model:AppModel
    let genres:[SearchCollection]
    let limit:Int?
    var body:some View{
        LazyVGrid(columns:[GridItem(.adaptive(minimum:145),spacing:12)],alignment:.leading,spacing:12){
            ForEach(Array(genres.prefix(limit ?? genres.count))){genre in
                Button{model.navigate(.genre(genre.key))}label:{
                    Text(genre.label).font(.system(size:15,weight:.semibold)).lineLimit(2)
                        .frame(maxWidth:.infinity,minHeight:72,alignment:.bottomLeading)
                        .padding(13).foregroundStyle(.white)
                        .background(LinearGradient(colors:[model.color.opacity(0.85),Color.black.opacity(0.85)],startPoint:genre.key.count%2==0 ? .topLeading:.topTrailing,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(.plain)
            }
        }
    }
}
@MainActor
struct SearchOverviewCollections:View{
    @ObservedObject var model:AppModel
    var body:some View{
        let recent=Array(model.recents.filter{!model.isOffline || $0.isLocal || model.availableLocally($0.id)}.prefix(10))
        if !recent.isEmpty{
            SectionTitle(title:"Escuchado recientemente")
            TrackList(model:model,tracks:recent)
        }
        let genres=model.searchCollections(.genre).sorted{a,b in a.tracks.count==b.tracks.count ? a.label.localizedStandardCompare(b.label) == .orderedAscending:a.tracks.count>b.tracks.count}
        HStack{
            SectionTitle(title:"Explorar categorías")
            if genres.count>18{Button("Ver todo"){model.navigate(.genres)}.buttonStyle(.plain).foregroundStyle(model.color)}
        }
        if genres.isEmpty{Text("Los géneros estarán disponibles al sincronizar tu biblioteca.").foregroundStyle(.secondary)}
        else{GenreCardsView(model:model,genres:genres,limit:18)}
    }
}

@MainActor
struct SearchResultsPage:View{
    @ObservedObject var model:AppModel
    let filter:String
    @Binding var limit:Int
    var onGlobal:()->Void = {}
    private func show(_ name:String)->Bool{filter=="Todo" || filter==name}
    var body:some View{
        let tracks=filter=="Playlists" ? []:model.rankedSearch(model.search)
        let albums=show("Álbumes") ? SearchCollection.groups(tracks,kind:.album):[]
        let artists=show("Artistas") ? SearchCollection.groups(tracks,kind:.artist):[]
        let genres=show("Géneros") ? rankedGenres():[]
        let playlists=show("Playlists") ? rankedPlaylists():[]
        let featured=model.featuredSearch(model.search,filter:filter)
        let counts=[show("Canciones") ? tracks.count:0,albums.count,artists.count,genres.count,playlists.count]
        if GlobalCatalogResult.prompt(term:model.search,localCount:tracks.count+genres.count+playlists.count+(featured == nil ? 0:1),enabled:model.globalCatalogScope != nil,online:model.online,account:model.account != nil,loading:model.busy,direct:false){
            VStack(spacing:9){
                Image(systemName:"magnifyingglass").font(.title).foregroundStyle(model.color)
                Text("Búsqueda global").font(.headline)
                Text("No encontramos coincidencias en tu biblioteca. ¿Quieres buscar en el catálogo de la Tienda?").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Ok",action:onGlobal).buttonStyle(.borderedProminent)
            }.frame(maxWidth:.infinity).padding(20)
        }else{
        if let featured{SearchFeaturedCollection(model:model,group:featured)}
        if show("Canciones"),!tracks.isEmpty || filter=="Canciones"{
            SectionTitle(title:"Canciones")
            if tracks.isEmpty{empty("music.note","Sin canciones")}
            else{TrackList(model:model,tracks:Array(tracks.prefix(limit)))}
        }
        if show("Álbumes"),!albums.isEmpty || filter=="Álbumes"{
            SectionTitle(title:"Álbumes")
            if albums.isEmpty{empty("square.stack","Sin álbumes")}else{SearchCollectionGrid(model:model,rows:Array(albums.prefix(limit)))}
        }
        if show("Artistas"),!artists.isEmpty || filter=="Artistas"{
            SectionTitle(title:"Artistas")
            if artists.isEmpty{empty("person.crop.circle","Sin artistas")}else{SearchCollectionGrid(model:model,rows:Array(artists.prefix(limit)))}
        }
        if show("Géneros"),!genres.isEmpty || filter=="Géneros"{
            SectionTitle(title:"Géneros")
            if genres.isEmpty{empty("music.note","Sin géneros")}else{SearchCollectionGrid(model:model,rows:Array(genres.prefix(limit)))}
        }
        if show("Playlists"),!playlists.isEmpty || filter=="Playlists"{
            SectionTitle(title:"Playlists")
            if playlists.isEmpty{empty("music.note.list","Sin playlists")}
            else{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
                    ForEach(Array(playlists.prefix(limit))){p in
                        CoverCard(model:model,song:model.items(p).first,title:p.name,subtitle:"\(p.trackIDs.count) canciones",personalCover:p.cover,collection:model.items(p)){model.navigate(.playlist(p.id))}
                    }
                }
            }
        }
        if filter=="Todo",featured==nil,counts.allSatisfy({$0==0}){EmptyMessage(icon:"magnifyingglass",title:"Sin resultados",detail:model.isOffline ? "Busca entre tus descargas.":"Prueba con otro nombre.")}
        if SearchWindow.more(limit,counts:counts){
            Button(filter=="Canciones" ? "Mostrar más · \(tracks.count) resultados":"Mostrar más"){limit=SearchWindow.next(limit)}.buttonStyle(.bordered)
        }
        }
    }
    private func empty(_ icon:String,_ title:String)->some View{
        EmptyMessage(icon:icon,title:title,detail:"No encontramos coincidencias.")
    }
    private func rankedGenres()->[SearchCollection]{
        var query=MusicSearchQuery(model.search)
        return query.rankNames(model.searchCollections(.genre),label:{$0.label})
    }
    private func rankedPlaylists()->[Playlist]{
        var query=MusicSearchQuery(model.search)
        let rows=model.playlists.filter{!model.isOffline || $0.trackIDs.contains(where:{model.availableLocally($0)})}
        return query.rankNames(rows,label:{$0.name})
    }
}
@MainActor
struct SearchCollectionGrid:View{
    let model:AppModel
    let rows:[SearchCollection]
    var libraryStyle=false
    @State private var visibleLimit=80
    var body:some View{
        LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
            ForEach(Array(rows.prefix(visibleLimit))){group in
                if group.kind == .artist{
                    Button{model.navigate(.artist(group.key))}label:{
                        VStack(alignment:.leading,spacing:7){
                            ArtistPortrait(model:model,name:group.label,fallback:group.tracks.first,radius:13)
                                .clipShape(libraryStyle ? AnyShape(Circle()):AnyShape(RoundedRectangle(cornerRadius:13)))
                            Text(group.label).font(.system(size:13,weight:.semibold)).lineLimit(1)
                            Text("\(group.tracks.count) canciones").font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(width:140,alignment:.leading)
                    }.buttonStyle(.plain)
                }else{
                    let subtitle=group.kind == .album ? (group.tracks.first?.albumArtist ?? group.tracks.first?.artistLabel ?? ""):"\(group.tracks.count) canciones"
                    CoverCard(model:model,song:group.tracks.first,title:group.label,subtitle:subtitle){model.navigate(group.kind == .album ? .album(group.key):.genre(group.key))}
                }
            }
        }
        if rows.count>visibleLimit{
            Button("Mostrar más · \(rows.count-visibleLimit) restantes"){visibleLimit+=80}.buttonStyle(.bordered)
        }
    }
}
