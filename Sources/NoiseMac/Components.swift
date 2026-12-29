import SwiftUI
import Combine
import AppKit
import NoiseCore

@MainActor
struct NoiseColors {
    var dark: Bool
    var oled: Bool
    var monochrome: Bool
    var accent: Color
    private var palette:AppearancePalette?
    var background: Color { if monochrome {return Color(hex:0x191b20)}; return Color(hex: palette?.background ?? (oled ? 0x000000 : dark ? 0x171520 : 0xfaf9fd)) }
    var panel: Color { if monochrome {return Color.white.opacity(0.065)}; return Color(hex: palette?.panel ?? (oled ? 0x000000 : dark ? 0x211e2c : 0xffffff)) }
    var raised: Color { if monochrome {return Color.white.opacity(0.095)}; return Color(hex: palette?.raised ?? (oled ? 0x101010 : dark ? 0x252132 : 0xffffff)) }
    var soft: Color { if monochrome {return Color.white.opacity(0.095)}; return Color(hex: palette?.soft ?? (oled ? 0x151515 : dark ? 0x282435 : 0xf0edf7)) }
    var line: Color { if monochrome {return Color.white.opacity(0.11)}; return Color(hex: palette?.line ?? (oled ? 0x292929 : dark ? 0x353041 : 0xe9e5f0)) }
    var text: Color { if monochrome {return Color(hex:0xffffff)}; return Color(hex: palette?.text ?? (dark ? 0xf9f7ff : 0x171521)) }
    var muted: Color { if monochrome {return Color(hex:0xbfc1c7)}; return Color(hex: palette?.muted ?? (dark ? 0xb6b0c2 : 0x696576)) }
    var selected: Color { if monochrome {return Color.white.opacity(0.13)}; return Color(hex: palette?.selected ?? (oled ? 0x251c3b : dark ? 0x3b315c : 0xece7ff)) }
    init(model: AppModel, scheme: ColorScheme,forceDark:Bool=false) {
        monochrome = model.theme == .monochrome
        oled = model.theme == .oled
        dark = forceDark || monochrome || oled || model.theme == .dark || (model.theme == .system && scheme == .dark)
        palette=model.appearance(dark:dark)
        accent=monochrome ? .white : Color(hex:palette?.accent ?? (dark ? 0xb5a3ff:0x7761cc))
    }
}
@MainActor
struct NoiseMark: View {
    var body: some View {
        GeometryReader { g in
            HStack(spacing: g.size.width * 0.052) {
                ForEach([0.30, 0.56, 0.86, 0.56, 0.30].indices, id: \.self) { i in
                    Capsule().frame(width: g.size.width * 0.085, height: g.size.height * [0.30, 0.56, 0.86, 0.56, 0.30][i])
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityHidden(true)
    }
}
/// The PWA's active-song mark animates only for the current playing track.
@MainActor
struct PlayingNoiseMark: View {
    let playing: Bool
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    var body: some View {
        if visualsActive && playing && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0/10.0)) { context in
                GeometryReader { g in
                    let time=context.date.timeIntervalSinceReferenceDate
                    HStack(spacing:g.size.width*0.052) {
                        ForEach(0..<5,id:\.self) { i in
                            let envelope=[0.55,0.78,1.0,0.78,0.55][i]
                            let wave=0.48+0.46*(0.5+0.5*sin(time*7.0+Double(i)*1.7))
                            Capsule().frame(width:g.size.width*0.085,height:g.size.height*CGFloat(envelope*wave))
                        }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        } else {
            NoiseMark()
        }
    }
}
@MainActor
struct ArtistPortrait:View{
    let model:AppModel
    @State private var appearanceRevision=0
    @Environment(\.noiseWindowContentActive) private var artworkActive
    let name:String
    var fallback:Track?
    var radius:CGFloat=10
    var profile=false
    @State private var image:NSImage?
    var body:some View{
        let _=appearanceRevision
        ZStack{
            if let image{
                GeometryReader{g in Image(nsImage:image).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()}
            }else{SongArt(model:model,track:fallback,radius:radius)}
        }.clipShape(RoundedRectangle(cornerRadius:radius))
        .aspectRatio(1,contentMode:.fit)
        .task(id:(model.account?.id ?? "local")+"|"+name+"|"+String(profile)+"|"+model.artistPhotoRevision.uuidString+"|"+String(artworkActive)+"|"+String(model.isOffline)+"|"+String(model.artworkRecoveryRevision)){
            guard !Task.isCancelled else{return}
            image=nil
            guard artworkActive else{return}
            let cached=await model.cachedArtistPhoto(name)
            if !Task.isCancelled{image=cached}
            guard !Task.isCancelled else{return}
            if let updated=await model.refreshArtistPhoto(name,profile:profile),!Task.isCancelled{image=updated}
        }
        .onReceive(model.artworkChanges){_ in appearanceRevision+=1}
        .onReceive(model.$artistPhotoRevision.removeDuplicates().receive(on:RunLoop.main)){_ in appearanceRevision+=1}
    }
}
@MainActor
struct SongArt: View {
    let model: AppModel
    @State private var appearanceRevision=0
    var track: Track?
    var radius: CGFloat = 10
    var personalCover:String?=nil
    @State private var image: NSImage?
    @State private var loadedKey: String?
    @State private var pixelSize=128
    @Environment(\.displayScale) private var displayScale
    @Environment(\.noiseWindowContentActive) private var artworkActive
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    private var artworkKey:String{
        let account=model.account?.id ?? "local"
        let trackID=track?.id ?? ""
        let key=track?.coverKey ?? ""
        let cover=personalCover ?? ""
        return [account,trackID,key,cover].joined(separator:"|")
    }
    private var taskKey:String{artworkKey+"|"+String(model.isOffline)+"|"+String(pixelSize)+"|"+String(artworkActive)+"|"+String(model.artworkRecoveryRevision)}
    private func measure(_ size:CGSize){
        let pixels=max(size.width,size.height)*displayScale
        guard pixels.isFinite,pixels>0 else{return}
        let tier=[128,256,512,1024].first{CGFloat($0)>=pixels} ?? 1024
        if pixelSize != tier{pixelSize=tier}
    }
    private func loadImage()async{
        guard !Task.isCancelled else{return}
        guard artworkActive else{image=nil;loadedKey=nil;return}
        let key=artworkKey+"|"+String(pixelSize),size=pixelSize
        if loadedKey != key { image=nil;loadedKey=nil }
        var result:NSImage?
        if loadedKey==key,image != nil{return}
        for attempt in 0..<2{
            if let personalCover{result=await model.personalArtwork(personalCover,maxPixel:size)}
            if result == nil,let track{result=await model.artwork(track,maxPixel:size)}
            if result != nil || model.isOffline || Task.isCancelled || attempt==1 || (track?.coverKey==nil && personalCover==nil){break}
            do{try await Task.sleep(for:.seconds(1.5))}catch{return}
            guard artworkActive,artworkKey+"|"+String(pixelSize)==key else{return}
        }
        guard !Task.isCancelled,artworkActive,artworkKey+"|"+String(pixelSize)==key else{return}
        if let result{
            withAnimation(reduceMotion ? nil:.easeOut(duration:0.20)){image=result;loadedKey=key}
        }
    }
    var body: some View {
        let _=appearanceRevision
        ZStack {
            RoundedRectangle(cornerRadius: radius).fill(LinearGradient(colors: [model.color.opacity(0.38), model.color.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if loadedKey == artworkKey+"|"+String(pixelSize), let image { GeometryReader { g in Image(nsImage: image).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped() }.transition(.opacity) }
            else { GeometryReader{g in NoiseMark().padding(min(15,g.size.width*0.18)).foregroundStyle(model.color.opacity(0.62))} }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .aspectRatio(1, contentMode: .fit)
        .background{GeometryReader{g in Color.clear.onAppear{measure(g.size)}.onChange(of:g.size){_,size in measure(size)}}}
        .task(id:taskKey){await loadImage()}
        .onReceive(model.artworkChanges){_ in appearanceRevision+=1}
    }
}
@MainActor
struct IconButton: View {
    var symbol: String
    var label: String
    var color: Color = .secondary
    var size: CGFloat = 16
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(color).help(label).accessibilityLabel(label)
    }
}
@MainActor
struct SectionTitle: View {
    var title: String
    var body: some View { Text(LocalizedStringKey(title)).font(.system(size: 20, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading) }
}
@MainActor
struct EmptyMessage: View {
    var icon: String
    var title: String
    var detail: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(LocalizedStringKey(title)).font(.title3.bold())
            Text(LocalizedStringKey(detail)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(36)
    }
}
func accentInk(_ accent:Color)->Color {
    guard let color=NSColor(accent).usingColorSpace(.sRGB) else{return .white}
    func channel(_ x:CGFloat)->Double{let v=Double(x);return v<=0.04045 ? v/12.92:pow((v+0.055)/1.055,2.4)}
    let luminance=0.2126*channel(color.redComponent)+0.7152*channel(color.greenComponent)+0.0722*channel(color.blueComponent)
    return luminance>0.179 ? .black:.white
}
func durationLabel(_ time: Double) -> String {
    guard time.isFinite && time >= 0 && time < Double(Int.max / 2) else { return "0:00" }
    let seconds = Int(time)
    return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60) : String(format: "%d:%02d", seconds/60, seconds%60)
}
@MainActor
struct TrackRow: View {
    let model: AppModel
    let player: NativePlayer
    var song: Track
    var context: [Track]
    var showNumber: Bool = false
    var removableFrom: String? = nil
    @State private var hover = false
    @State private var creditsOpen=false
    @State private var playbackState=0
    @State private var liked=false
    @State private var downloaded=false
    @State private var signedIn=false
    @State private var appearanceRevision=0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    var body: some View {
        let _=appearanceRevision
        HStack(spacing: 8) {
            HStack(spacing:8){
                Button{model.play(song,in:context,playlistID:removableFrom)}label:{
                    HStack(spacing:8){
                        if showNumber{Text(song.trackNumber.map{String($0)} ?? "—").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width:16)}
                        ZStack{
                            SongArt(model:model,track:song,radius:6).frame(width:34,height:34)
                            if playbackState != 0 {
                                RoundedRectangle(cornerRadius:6).fill(.black.opacity(0.38))
                                PlayingNoiseMark(playing:playbackState==2).padding(6).foregroundStyle(.white)
                            }else if hover{Image(systemName:"play.fill").foregroundStyle(.white).shadow(radius:4)}
                        }.frame(width:34,height:34)
                    }
                }.buttonStyle(.plain)
                VStack(alignment:.leading,spacing:2){
                    Button{model.play(song,in:context,playlistID:removableFrom)}label:{
                        HStack(spacing:5){
                            Text(song.title).font(.system(size:12,weight:.semibold)).lineLimit(1)
                            if song.explicit_lyrics==true{Text("E").font(.system(size:9,weight:.bold)).padding(3).background(.secondary.opacity(0.2),in:RoundedRectangle(cornerRadius:3))}
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    HStack(spacing:4){
                        if downloaded{Image(systemName:"arrow.down.circle.fill").foregroundStyle(model.color)}
                        ArtistLinks(model:model,song:song)
                        Text("·").foregroundStyle(.secondary).allowsHitTesting(false)
                        Button(song.albumLabel){model.navigate(.album(song.albumKey))}.buttonStyle(.plain).lineLimit(1)
                    }.font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text(durationLabel(song.duration)).monospacedDigit().font(.system(size: 11)).foregroundStyle(.secondary).allowsHitTesting(false)
            IconButton(symbol: liked ? "heart.fill" : "heart", label: "Favorito", color: liked ? model.color : .secondary) { model.toggleFavorite(song) }
            if !song.isLocal,signedIn{DownloadStatusButton(model:model,track:song)}
            IconButton(symbol:"info.circle",label:"Información y créditos",size:13){creditsOpen=true}
                .popover(isPresented:$creditsOpen,arrowEdge:.bottom){SongCreditsView(model:model,song:song)}
            Menu {
                if model.share.party != nil,!song.isLocal{Button("Proponer en Nøise Party"){model.share.propose(song)}}
                Button("Marcadores musicales"){model.openBookmarks(song)}
                Button("Reproducir a continuación") { player.addNext(song) }
                Button("Añadir a la cola") { player.enqueue(song) }
                Button("Ver álbum") { model.navigate(.album(song.albumKey)) }
                Button("Ver artista") { model.navigate(.artist(song.artist.folded)) }
                if model.account != nil,!song.isLocal{Button("Compartir canción"){model.shareSong(song)}}
                if !model.playlists.isEmpty {
                    Menu("Añadir a playlist") {
                        ForEach(model.playlists) { p in
                            Button(p.name) { model.edit(LibraryOperation(.addTrack, target: p.id, text: song.id)) }
                                .disabled(p.trackIDs.contains(song.id) || p.trackIDs.count >= 999)
                        }
                    }
                }
                if let id = removableFrom { Button("Quitar de la playlist", role: .destructive) { model.edit(LibraryOperation(.removeTrack, target: id, text: song.id)) } }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 32) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Opciones")
        }.padding(.horizontal, 8).padding(.vertical, 4)
            .background{
                // This button covers the entire painted row, behind the
                // real foreground controls. Tapping a gap/duration plays
                // the song, while nested artists, album, hearts and menus
                // keep their own independent mouse targets.
                Button{model.play(song,in:context,playlistID:removableFrom)}label:{
                    RoundedRectangle(cornerRadius:7).fill(hover || playbackState != 0 ? model.color.opacity(0.11):Color.clear)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHidden(true)
            }
            .overlay(alignment:.bottom){
                Rectangle().fill(.white.opacity(0.06)).frame(height:1).padding(.horizontal,5).allowsHitTesting(false)
            }
            .onHover { value in withAnimation(reduceMotion ? nil:.easeOut(duration:0.12)){hover=value} }
            .onAppear{liked=model.isLiked(song);downloaded=model.downloadIDs.contains(song.id);signedIn=model.account != nil}
            .onReceive(model.$libraryRevision.receive(on:RunLoop.main).map{_ in model.isLiked(song)}.removeDuplicates()){liked=$0}
            .onReceive(model.$downloadIDs.map{$0.contains(song.id)}.removeDuplicates()){downloaded=$0}
            .onReceive(model.$account.map{$0 != nil}.removeDuplicates()){signedIn=$0}
            .onReceive(model.artworkChanges){_ in appearanceRevision+=1}
            .onReceive(player.$track.combineLatest(player.$playing)
                .map { state in state.0?.id == song.id ? (state.1 ? 2:1):0 }
                .removeDuplicates()) { state in
                    if playbackState != state {playbackState=state}
                }
    }
}
@MainActor
struct TrackList: View {
    let model: AppModel
    var tracks: [Track]
    var numbered: Bool = false
    var playlistID: String? = nil
    var playbackContext:[Track]?=nil
    @State private var visibleLimit=80
    var body: some View {
        if tracks.isEmpty { EmptyMessage(icon: "music.note", title: "No hay canciones", detail: "Las canciones disponibles aparecerán aquí.") }
        else {
            LazyVStack(spacing: 1) {
                ForEach(Array(tracks.prefix(visibleLimit))) { song in TrackRow(model: model, player: model.player, song: song, context: playbackContext ?? tracks, showNumber: numbered, removableFrom: playlistID) }
                if tracks.count>visibleLimit{
                    Button("Mostrar más · \(tracks.count-visibleLimit) restantes"){visibleLimit+=80}.buttonStyle(.bordered)
                        .padding(.vertical,8)
                }
            }
        }
    }
}
@MainActor
struct CoverCard: View {
    let model: AppModel
    var song: Track?
    var title: String
    var subtitle: String
    var personalCover:String?=nil
    var collection:[Track]?=nil
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                if let collection{CollectionCover(model:model,tracks:collection,cover:personalCover,radius:13)}else{SongArt(model: model, track: song, radius: 13,personalCover:personalCover)}
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 140, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(NoiseCardSurface())
    }
}

/// One navigation target per credited artist, as in the PWA. No playback side effect.
@MainActor
struct ArtistLinks:View{
    let model:AppModel
    let song:Track
    var closeExpanded=false
    private var names:[String]{
        let credits=song.artists?.isEmpty==false ? song.artists!:[song.artist]
        var seen=Set<String>()
        return credits.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty && seen.insert($0.folded).inserted}
    }
    var body:some View{
        HStack(spacing:0){
            ForEach(Array(names.enumerated()),id:\.offset){i,name in
                if i>0{Text(", ")}
                Button(name){
                    if closeExpanded{model.closeExpandedPlayer()}
                    model.navigate(.artist(name.folded))
                }.buttonStyle(.plain).help("Ver artista: "+name).lineLimit(1)
            }
        }.lineLimit(1)
    }
}
