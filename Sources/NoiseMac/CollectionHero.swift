import SwiftUI
import NoiseCore

/// PWA immersive header: artwork occupies the whole hero, with text at the
/// bottom over the selected Nøise theme. Desktop transport remains outside it.
@MainActor
struct ImmersiveCollectionHero<Art:View>:View{
    @ObservedObject var model:AppModel
    let kind:String
    let title:String
    let subtitle:String
    let metadata:String
    var onSubtitle:(()->Void)?=nil
    var onBack:(()->Void)?=nil
    @ViewBuilder var art:()->Art
    @Environment(\.colorScheme) private var scheme
    var body:some View{
        let colors=NoiseColors(model:model,scheme:scheme)
        GeometryReader{g in
            ZStack(alignment:.bottomLeading){
                colors.panel
                art().accessibilityHidden(true).allowsHitTesting(false)
                LinearGradient(stops:[
                    .init(color:.black.opacity(0.24),location:0),
                    .init(color:.clear,location:0.22),
                    .init(color:.clear,location:0.40),
                    .init(color:colors.background.opacity(0.67),location:0.72),
                    .init(color:colors.background,location:1)
                ],startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading,spacing:7){
                    Text(LocalizedStringKey(kind)).font(.system(size:11,weight:.bold)).tracking(1.8)
                    Text(title).font(.system(size:min(46,max(30,g.size.width*0.057)),weight:.bold)).tracking(-1.3).lineLimit(2)
                    if !subtitle.isEmpty{
                        if let onSubtitle{Button(action:onSubtitle){HStack(spacing:5){Text(subtitle);Image(systemName:"chevron.right").font(.caption2)}}.buttonStyle(.plain).font(.system(size:14,weight:.semibold)).lineLimit(2)}
                        else{Text(subtitle).font(.system(size:14,weight:.semibold)).lineLimit(2)}
                    }
                    Text(metadata).font(.callout).foregroundStyle(colors.muted).lineLimit(2)
                }.foregroundStyle(colors.text)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,25).padding(.bottom,23).padding(.trailing,24)
            }.frame(width:g.size.width,height:g.size.height)
                .overlay(alignment:.topLeading){
                    if let onBack{Button(action:onBack){Label("Volver",systemImage:"chevron.left").font(.caption.weight(.semibold)).padding(.horizontal,12).padding(.vertical,8).background(.regularMaterial,in:Capsule())}.buttonStyle(.plain).padding(14)}
                }.clipShape(RoundedRectangle(cornerRadius:22))
        }.frame(height:330)
    }
}

@MainActor
struct HeroImageCrop<Art:View>:View{
    @ViewBuilder var art:()->Art
    var body:some View{
        GeometryReader{g in
            let side=max(g.size.width,g.size.height)
            art().frame(width:side,height:side)
                .position(x:g.size.width/2,y:g.size.height/2+(side-g.size.height)*0.14)
        }.clipped()
    }
}

/// Two tracks split the cover, three use a tall leading tile and two trailing
/// tiles, four form the original 2×2 mosaic. A personal cover always wins.
@MainActor
struct CollectionMosaic:View{
    let model:AppModel
    let tracks:[Track]
    let cover:String?
    var body:some View{
        let tiles=cover==nil ? CollectionArtwork.tiles(tracks):[]
        GeometryReader{g in
            let halfW=g.size.width/2,halfH=g.size.height/2
            if tiles.count==2{
                HStack(spacing:0){tile(tiles[0],width:halfW,height:g.size.height);tile(tiles[1],width:halfW,height:g.size.height)}
            }else if tiles.count==3{
                HStack(spacing:0){
                    tile(tiles[0],width:halfW,height:g.size.height)
                    VStack(spacing:0){tile(tiles[1],width:halfW,height:halfH);tile(tiles[2],width:halfW,height:halfH)}
                }
            }else if tiles.count==4{
                VStack(spacing:0){
                    HStack(spacing:0){tile(tiles[0],width:halfW,height:halfH);tile(tiles[1],width:halfW,height:halfH)}
                    HStack(spacing:0){tile(tiles[2],width:halfW,height:halfH);tile(tiles[3],width:halfW,height:halfH)}
                }
            }else{
                HeroImageCrop{SongArt(model:model,track:tiles.first ?? tracks.first,radius:0,personalCover:cover)}
            }
        }.clipped()
    }
    private func tile(_ track:Track,width:CGFloat,height:CGFloat)->some View{
        HeroImageCrop{SongArt(model:model,track:track,radius:0)}.frame(width:width,height:height)
    }
}

struct CollectionDesignSettings:View{
    @AppStorage("noiseLegacyAlbumDesign") private var album=false
    @AppStorage("noiseLegacyArtistDesign") private var artist=false
    @AppStorage("noiseLegacyPlaylistDesign") private var playlist=false
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Diseños").font(.headline)
            Toggle("Activar diseño anterior de álbum",isOn:$album)
            Toggle("Activar diseño anterior de artista",isOn:$artist)
            Toggle("Activar diseño anterior de playlist",isOn:$playlist)
        }
    }
}

@MainActor
struct PlaylistTrackPicker:View{
    @ObservedObject var model:AppModel
    let playlist:Playlist
    @State private var search=""
    @State private var chosen:Set<String>=[]
    private var available:[Track]{
        let existing=Set(model.playlist(playlist.id)?.trackIDs ?? playlist.trackIDs)
        return model.searchableTracks.filter{
            !existing.contains($0.id) && (search.isEmpty || ($0.title+" "+$0.artistLabel+" "+$0.albumLabel).folded.contains(search.folded))
        }
    }
    private var capacity:Int{max(0,999-(model.playlist(playlist.id)?.trackIDs.count ?? 999))}
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Agregar canciones").font(.title2.bold())
            Text(playlist.name).foregroundStyle(.secondary)
            TextField("Buscar música",text:$search).textFieldStyle(.roundedBorder)
            ScrollView{
                LazyVStack(alignment:.leading,spacing:2){
                    ForEach(available){track in
                        Button{
                            if chosen.contains(track.id){chosen.remove(track.id)}
                            else if chosen.count<capacity{chosen.insert(track.id)}
                        }label:{
                            HStack(spacing:9){
                                Image(systemName:chosen.contains(track.id) ? "checkmark.circle.fill":"circle")
                                    .foregroundStyle(chosen.contains(track.id) ? model.color:.secondary)
                                SongArt(model:model,track:track).frame(width:40)
                                VStack(alignment:.leading,spacing:3){Text(track.title).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                Spacer()
                            }.padding(5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack{
                Text("\(chosen.count) / \(capacity)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("Agregar"){
                    let ids=model.searchableTracks.filter{chosen.contains($0.id)}.map(\.id)
                    model.edit(LibraryOperation(.addTracks,target:playlist.id,trackIDs:ids))
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty || capacity<chosen.count)
            }
        }.padding(22).frame(width:510,height:510)
    }
}
