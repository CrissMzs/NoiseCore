import SwiftUI
import Combine
import NoiseCore

@MainActor
struct QuickLibraryButton:View{
    let model:AppModel
    @State private var revision=0
    let song:Track
    let accent:Color
    let inactive:Color
    let size:CGFloat
    @State private var expanded=false
    @State private var all=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View{
        let _=revision
        let liked=model.isLiked(song)
        IconButton(symbol:liked ? "heart.fill":"heart",label:"Favoritas y playlists",color:liked ? accent:inactive,size:size){
            if !liked{model.toggleFavorite(song)}
            expanded=true
        }
        .popover(isPresented:$expanded,arrowEdge:.bottom){
            VStack(alignment:.leading,spacing:10){
                HStack{
                    SongArt(model:model,track:song,radius:8).frame(width:42,height:42)
                    VStack(alignment:.leading){Text(song.title).font(.headline);Text(song.artistLabel).foregroundStyle(.secondary)}.lineLimit(1)
                }
                Divider()
                Button{model.toggleFavorite(song)}label:{
                    HStack{
                        Image(systemName:"heart.fill").foregroundStyle(accent)
                        Text("Favoritas");Spacer()
                        Image(systemName:liked ? "checkmark.circle.fill":"circle").foregroundStyle(liked ? accent:Color.secondary)
                    }.padding(.vertical,5).contentShape(Rectangle())
                }.buttonStyle(.plain)
                let lists=model.playlists
                if !lists.isEmpty{
                    ScrollView{
                        LazyVStack(spacing:8){
                            ForEach(Array(lists.prefix(all ? lists.count:2))){list in
                                let has=list.trackIDs.contains(song.id)
                                Button{
                                    model.edit(LibraryOperation(has ? .removeTrack:.addTrack,target:list.id,text:song.id))
                                }label:{
                                    HStack{
                                        CollectionCover(model:model,tracks:model.items(list),cover:list.cover,radius:6).frame(width:30,height:30)
                                        Text(list.name).lineLimit(1)
                                        Spacer()
                                        Image(systemName:has ? "checkmark.circle.fill":"circle").foregroundStyle(has ? accent:Color.secondary)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(!has && list.trackIDs.count>=999)
                            }
                        }
                    }.frame(height:CGFloat(min(lists.count,all ? 6:2))*38)
                    if lists.count>2{Button(all ? "Mostrar menos":"Todas las playlists"){withAnimation(reduceMotion ? nil:.easeOut(duration:0.2)){all.toggle()}}.buttonStyle(.link)}
                }
                if model.isOffline,model.account != nil{Text("Los cambios se sincronizarán al reconectar.").font(.caption).foregroundStyle(.secondary)}
            }.padding(16).frame(width:290)
        }
        .onReceive(model.$libraryRevision.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.artworkChanges){_ in revision+=1}
        .onChange(of:song.id){_,_ in expanded=false;all=false}
        .onChange(of:expanded){_,value in if !value{all=false}}
    }
}

struct LibraryPinTip:View {
    @AppStorage("noise.playlistPinTutorial.v1") private var dismissed=false
    var body:some View{
        if !dismissed{
            HStack(spacing:10){
                Image(systemName:"pin.fill").foregroundStyle(Color.accentColor)
                Text("En el menú de tres puntos puedes fijar hasta cuatro playlists.").font(.callout)
                Spacer()
                Button("Entendido"){dismissed=true}
            }.padding(12).background(.quaternary.opacity(0.4),in:RoundedRectangle(cornerRadius:12))
        }
    }
}
