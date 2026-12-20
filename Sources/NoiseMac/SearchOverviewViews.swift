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
        let recent=Array(model.recents.filter{!model.offlinePrefs.offlineOnly || $0.isLocal || model.downloadIDs.contains($0.id)}.prefix(10))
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
