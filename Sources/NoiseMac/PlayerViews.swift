import SwiftUI
import Combine
import AppKit
import NoiseCore

@MainActor
struct PlayerTransport: View {
    @ObservedObject var player: NativePlayer
    var accent: Color
    var large = false
    var onAccent:Color = .white
    var expandAction:(()->Void)? = nil
    var body: some View {
        HStack(spacing: large ? 12 : 3) {
            if !player.djMode{IconButton(symbol: "shuffle", label: "Aleatorio", color: player.shuffle ? accent : .secondary, size: large ? 21 : 15) { player.toggleShuffle() }}
            IconButton(symbol: "backward.end.fill", label: "Anterior", color: .primary, size: large ? 24 : 17) { player.previous() }
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(accent)
                    if player.loading { ProgressView().controlSize(.small).tint(onAccent) }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: large ? 24 : 16, weight: .semibold)).foregroundStyle(onAccent) }
                }.frame(width: large ? 56 : 34, height: large ? 56 : 34)
            }.buttonStyle(.plain).help(player.playing ? "Pausar" : "Reproducir")
            IconButton(symbol: "forward.end.fill", label: "Siguiente", color: .primary, size: large ? 24 : 17) { player.next() }
            if let expandAction {
                IconButton(symbol:"arrow.up.left.and.arrow.down.right",label:"Reproductor a pantalla completa",color:.primary,size:16,action:expandAction)
                    .accessibilityIdentifier("noise.expandPlayer")
            }
            if !player.djMode{IconButton(symbol: player.repeatMode == .one ? "repeat.1" : "repeat", label: "Repetir: " + player.repeatMode.rawValue, color: player.repeatMode == .off ? .secondary : accent, size: large ? 21 : 15) {
                player.cycleRepeat()
            }}
        }.disabled(player.track == nil)
    }
}
@MainActor
struct PlayerTimeline: View {
    @ObservedObject var model: AppModel
    @ObservedObject var player: NativePlayer
    var accent: Color
    var compact = false
    @State private var scrubbed: Double = 0
    @State private var dragging = false
    @State private var file:URL?
    @State private var editingID:String?
    var body: some View {
        let current=dragging ? scrubbed:player.timelinePosition
        VStack(spacing:0){
        if !compact {
            PlaybackWaveform(file:file,progress:current/max(0.001,player.timelineDuration),accent:accent,sourceFraction:player.timelineDuration/max(0.001,player.duration))
                .task(id:(player.track?.id ?? "")+String(model.downloadIDs.contains(player.track?.id ?? ""))){
                    file=player.track.flatMap{model.localAudio($0)}
                }
        }
        HStack(spacing: 8) {
            if !compact {Text(durationLabel(dragging ? scrubbed : player.timelinePosition)).frame(width:39,alignment:.trailing)}
            Slider(value: Binding(get: { dragging ? scrubbed : min(player.timelinePosition, max(0.001, player.timelineDuration)) }, set: {
                scrubbed = $0
                if !dragging { player.seekTimeline($0) }
            }), in: 0...max(0.001, player.timelineDuration), onEditingChanged: { editing in
                if editing { if model.lyricsTrackID != player.track?.id { model.loadLyrics(for:player.track) }; editingID=player.track?.id; scrubbed = player.timelinePosition; dragging = true }
                else { if dragging,editingID==player.track?.id {player.seekTimeline(scrubbed)}; dragging = false;editingID=nil }
            }).tint(accent).disabled(player.track == nil || player.timelineDuration <= 0)
            if !compact {Text(durationLabel(player.timelineDuration)).frame(width:39,alignment:.leading)}
        }.font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
        if !compact,let id=player.track?.id,player.timelineDuration>0 {
            let bookmarks=model.bookmarks.filter{$0.track==id && $0.time<player.timelineDuration}
            if !bookmarks.isEmpty {
                GeometryReader {geo in
                    ZStack(alignment:.leading){
                        ForEach(bookmarks){bookmark in
                            Button{player.seekTimeline(bookmark.time)}label:{Capsule().fill(accent.opacity(0.92)).frame(width:3,height:9).padding(.horizontal,4)}
                                .buttonStyle(.plain).help((bookmark.label.isEmpty ? "Marcador":bookmark.label)+" · "+durationLabel(bookmark.time))
                                .position(x:max(5,min(geo.size.width-5,geo.size.width*bookmark.time/player.timelineDuration)),y:5)
                        }
                    }
                }.padding(.horizontal,47).frame(height:10)
            }
        }
        }
        .overlay(alignment:.top){
            if dragging {
                let rows=model.lyricsDisplay
                let index=LyricPresentation.active(rows,position:scrubbed)
                let line=index.flatMap{rows.indices.contains($0) ? rows[$0].text:nil}
                Text([durationLabel(scrubbed),model.lyricsTrackID==editingID ? line:nil].compactMap{$0}.joined(separator:"  "))
                    .font(.callout.weight(.medium)).lineLimit(2).padding(8)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:9))
                    .fixedSize(horizontal:false,vertical:true).offset(y:compact ? 18:-42).allowsHitTesting(false)
            }
        }
        .onChange(of:player.track?.id){_,_ in dragging=false;editingID=nil}
    }
}
@MainActor
struct DesktopPlayerBar: View {
    let model:AppModel
    @State private var modelRevision=0
    let player:NativePlayer
    @State private var song:Track?
    @State private var muted=false
    @State private var playerError:String?
    var colors:NoiseColors
    @State private var volumePopover=false
    var body:some View{
        let _=modelRevision
        VStack(spacing:7){
            HStack(spacing:12){
                HStack(spacing:9){
                    TransportCover(model:model,player:player,radius:7).frame(width:40,height:40)
                    VStack(alignment:.leading,spacing:4){
                        if let song{
                            Button{model.navigate(.album(song.albumKey))}label:{
                                Text(song.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                            }.buttonStyle(.plain).help("Ver álbum")
                            if let label=model.remoteDeviceLabel{Text("Escuchando en "+label).font(.caption).foregroundStyle(colors.muted).lineLimit(1)}
                            else if model.share.guest && model.share.mode == .single{Text("Nøise Share · Escucha en el anfitrión").font(.caption).foregroundStyle(colors.muted)}
                            else{ArtistLinks(model:model,song:song).font(.caption).foregroundStyle(colors.muted)}
                        }else{
                            Text("Nøise").font(.headline)
                            Text("Elige una canción").font(.caption).foregroundStyle(colors.muted)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(minWidth:110,maxWidth:230)
                Spacer(minLength:2)
                PlayerTransport(player:player,accent:colors.accent,onAccent:accentInk(colors.accent),expandAction:{model.openExpandedPlayer()})
                    .fixedSize(horizontal:true,vertical:false)
                Spacer(minLength:2)
                HStack(spacing:0){
                    ActivityCloudButton(model:model,color:colors.muted,anchorActive:!model.expandedPlayer)
                    IconButton(symbol:"quote.bubble",label:model.lyricsSidebar ? "Ocultar letras":"Mostrar letras",color:model.lyricsSidebar ? colors.accent:colors.muted){model.lyricsSidebar.toggle()}
                    IconButton(symbol:"list.bullet",label:"Cola",color:colors.muted){model.navigate(.queue)}
                    if let song{
                        QuickLibraryButton(model:model,song:song,accent:colors.accent,inactive:colors.muted,size:14).frame(width:28)
                    }
                    IconButton(symbol:muted ? "speaker.slash":"speaker.wave.2",label:"Volumen",color:colors.muted){volumePopover.toggle()}
                        .popover(isPresented:$volumePopover){DesktopVolumePanel(player:player,accent:colors.accent)}
                    Menu{
                        if model.remoteDeviceLabel != nil{Button("Transferir a este Mac"){model.transferDeviceHere()}}
                        Button("Ajustes"){model.settings=true}
                    }label:{Image(systemName:"ellipsis.circle").font(.system(size:18)).frame(width:28,height:32)}
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    if model.account != nil{ShareControlButton(model:model,share:model.share,color:colors.muted)}
                    if let person=model.socialDirectory?.profile{
                        ProfileToolbarButton(model:model,activity:model.friendActivity,share:model.share,person:person)
                    }else{IconButton(symbol:"person.crop.circle",label:"Perfil y ajustes",color:colors.muted,size:20){model.settings=true}}
                }.fixedSize()
            }
            DesktopTimelineStrip(model:model,player:player,colors:colors)
            if let error=playerError{Text(error).font(.caption2).foregroundStyle(.red).lineLimit(1)}
        }.padding(.horizontal,16).padding(.vertical,9).frame(maxWidth:.infinity).background(colors.panel)
        .onReceive(player.$track.removeDuplicates()){song=$0}
        .onReceive(player.$volume.map{$0<0.01}.removeDuplicates()){muted=$0}
        .onReceive(player.$error.removeDuplicates()){playerError=$0}
        .onReceive(model.transportChanges){_ in modelRevision+=1}
    }
}

@MainActor
private struct DesktopTimelineStrip:View{
    let model:AppModel
    @ObservedObject var player:NativePlayer
    let colors:NoiseColors
    var body:some View{
        HStack(spacing:10){
            Text(durationLabel(player.timelinePosition)).frame(width:40,alignment:.trailing)
            PlayerTimeline(model:model,player:player,accent:colors.accent,compact:true)
            Text(durationLabel(player.timelineDuration)).frame(width:40,alignment:.leading)
        }.font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(colors.muted)
    }
}
@MainActor
private struct DesktopVolumePanel:View{
    @ObservedObject var player:NativePlayer
    let accent:Color
    var body:some View{
        HStack{Image(systemName:"speaker.wave.2");Slider(value:$player.volume,in:0...1).tint(accent)}.padding(16).frame(width:220)
    }
}

@MainActor
struct DesktopLyricsSidebar:View{
    @Environment(\.noiseVisualsActive) private var visualsActive
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    let colors:NoiseColors
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label("Letras",systemImage:"quote.bubble").font(.headline)
                Spacer()
                IconButton(symbol:"xmark",label:"Ocultar letras",color:colors.muted){model.lyricsSidebar=false}
            }
            if let song=player.track{
                VStack(alignment:.leading,spacing:3){
                    Text(song.title).font(.subheadline.bold()).lineLimit(2)
                    Text(song.artistLabel).font(.caption).foregroundStyle(colors.muted).lineLimit(1)
                }
                Divider()
                if visualsActive{LyricsPanel(model:model,player:player,colors:colors)}
            }else{EmptyMessage(icon:"quote.bubble",title:"Letras",detail:"Reproduce una canción.")}
        }.padding(14).frame(maxHeight:.infinity,alignment:.topLeading).background(colors.panel).clipped()
            .task(id:[player.track?.id ?? "",model.account?.id ?? "",String(model.isOffline),String(visualsActive)].joined(separator:"|")){
                guard visualsActive else{return}
                if model.lyricsTrackID != player.track?.id || (model.lyrics == nil && !model.lyricsLoading){model.loadLyrics(for:player.track)}
            }
    }
}

/// The expanded player is a small independent presentation. Its title and
/// controls subscribe only to the fields they display, not to library updates.
@MainActor
struct FullPlayer: View {
    let model:AppModel
    let player:NativePlayer
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.colorScheme) private var scheme
    @State private var song:Track?
    @State private var themeRevision=0
    init(model:AppModel,player:NativePlayer){
        self.model=model;self.player=player
        _song=State(initialValue:player.track)
    }
    private var colors:NoiseColors{NoiseColors(model:model,scheme:scheme,forceDark:true)}
    var body:some View{
        let _=themeRevision
        GeometryReader{g in
            let left=max(150,min(430,g.size.width*0.43-40))
            let cover=max(60,min(left,g.size.height-260))
            VStack(spacing:0){
                HStack{
                    IconButton(symbol:"arrow.down.right.and.arrow.up.left",label:"Cerrar pantalla completa",color:.white,size:20){model.closeExpandedPlayer()}
                        .keyboardShortcut(.cancelAction).accessibilityIdentifier("noise.closeExpandedPlayer")
                    Spacer()
                }.padding(.horizontal,18).padding(.top,9)
                HStack(alignment:.center,spacing:36){
                    VStack(alignment:.leading,spacing:12){
                        // Keep the already-supported song-change/mix transition,
                        // but never start a second video decoder in this view.
                        TransportCover(model:model,player:player,radius:18)
                            .frame(width:cover,height:cover).frame(maxWidth:.infinity)
                        if let song{
                            ExpandedSongHeading(model:model,player:player,song:song,colors:colors)
                        }
                        ExpandedTimeline(player:player,accent:colors.accent)
                        ExpandedPlaybackControls(player:player,accent:colors.accent)
                    }.frame(width:left)
                    if visualsActive{
                        LyricsPanel(model:model,player:player,colors:colors,minimal:true)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                    }else{Color.clear}
                }.padding(.horizontal,32).padding(.vertical,18).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .foregroundStyle(.white).environment(\.colorScheme,.dark)
            .background(colors.background)
            .onReceive(player.$track.removeDuplicates()){song=$0}
            .onReceive(model.artworkChanges){_ in themeRevision+=1}
            .task(id:[song?.id ?? "",model.account?.id ?? "",String(model.isOffline),String(visualsActive)].joined(separator:"|")){
                guard visualsActive,!Task.isCancelled else{return}
                // Let the first layout finish before requesting optional content.
                await Task.yield()
                guard !Task.isCancelled else{return}
                if model.lyricsTrackID != song?.id || (model.lyrics == nil && !model.lyricsLoading){model.loadLyrics(for:song)}
            }
    }
}

@MainActor
private struct ExpandedSongHeading:View{
    let model:AppModel
    let player:NativePlayer
    let song:Track
    let colors:NoiseColors
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("noiseDisableWaves") private var disableWaves=false
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var playing=false
    @State private var liked=false
    var body:some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:3){
                Button{model.closeExpandedPlayer();model.navigate(.album(song.albumKey))}label:{
                    Text(song.title).font(.system(size:22,weight:.bold)).lineLimit(1)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .background(alignment:.center){
                            if visualsActive,playing,!disableWaves,!disableMotion,!reduceMotion{
                                ExpandedTitleRibbons(color:colors.accent,amplitude:{player.visualAmplitude})
                                    .frame(height:34).clipped().allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }.buttonStyle(.plain)
                ArtistLinks(model:model,song:song,closeExpanded:true)
                    .font(.system(size:14,weight:.medium)).foregroundStyle(.white.opacity(0.70))
            }
            IconButton(symbol:liked ? "heart.fill":"heart",label:"Favorito",color:liked ? colors.accent:.white,size:21){model.toggleFavorite(song)}
        }
        .onAppear{playing=player.playing;liked=model.isLiked(song)}
        .onChange(of:song.id){_,_ in liked=model.isLiked(song)}
        .onReceive(player.$playing.removeDuplicates()){playing=$0}
        .onReceive(model.$libraryRevision.receive(on:RunLoop.main).map{_ in model.isLiked(song)}.removeDuplicates()){liked=$0}
    }
}

/// A small, stateless, two-ribbon canvas at 15 Hz. No feedback through @State,
/// no offscreen window-size surface and no installation of audio taps.
@MainActor
private struct ExpandedTitleRibbons:View{
    let color:Color
    let amplitude:()->Double
    var body:some View{
        TimelineView(.animation(minimumInterval:1.0/15)){clock in
            let phase=clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:120)*2
            let raw=amplitude()
            let energy=raw.isFinite ? min(1,max(0,raw*5)):0
            Canvas{context,size in
                for layer in 0..<2{
                    var path=Path()
                    for step in 0...28{
                        let t=Double(step)/28
                        let height=size.height*CGFloat(0.50+sin(t*Double.pi*3+phase+Double(layer)*1.5)*(0.13+energy*0.13))
                        let point=CGPoint(x:size.width*CGFloat(t),y:height)
                        if step==0{path.move(to:point)}else{path.addLine(to:point)}
                    }
                    context.stroke(path,with:.color(color.opacity(layer==0 ? 0.22:0.10)),lineWidth:layer==0 ? 2:4)
                }
            }
        }
    }
}
@MainActor
private struct ExpandedTimeline:View{
    @ObservedObject var player:NativePlayer
    let accent:Color
    @State private var scrubbed=0.0
    @State private var dragging=false
    @State private var dragTrack:String?
    var body:some View{
        HStack(spacing:8){
            Text(durationLabel(dragging ? scrubbed:player.timelinePosition))
            Slider(value:Binding(get:{dragging ? min(scrubbed,max(0.001,player.timelineDuration)):player.timelinePosition},set:{value in
                scrubbed=value
                if !dragging{player.seekTimeline(value)}
            }),in:0...max(0.001,player.timelineDuration),onEditingChanged:{editing in
                if editing{dragTrack=player.track?.id;scrubbed=player.timelinePosition;dragging=true}
                else{if dragging,dragTrack==player.track?.id{player.seekTimeline(scrubbed)};dragging=false;dragTrack=nil}
            }).tint(accent).disabled(player.track==nil || player.timelineDuration<=0)
            Text(durationLabel(player.timelineDuration))
        }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.70))
            .onChange(of:player.track?.id){_,_ in dragging=false;dragTrack=nil}
    }
}
@MainActor
private struct ExpandedPlaybackControls:View{
    let player:NativePlayer
    let accent:Color
    @State private var playing=false
    @State private var loading=false
    @State private var error:String?
    var body:some View{
        VStack(spacing:6){
            HStack(spacing:24){
                IconButton(symbol:"backward.end.fill",label:"Anterior",color:.white,size:24){player.previous()}
                Button{player.toggle()}label:{
                    ZStack{Circle().fill(accent).frame(width:54,height:54)
                        if loading{ProgressView().controlSize(.small)}
                        else{Image(systemName:playing ? "pause.fill":"play.fill").font(.title2.bold()).foregroundStyle(accentInk(accent))}
                    }
                }.buttonStyle(.plain).help(playing ? "Pausar":"Reproducir")
                IconButton(symbol:"forward.end.fill",label:"Siguiente",color:.white,size:24){player.next()}
            }.frame(maxWidth:.infinity)
            if let error{Text(error).font(.caption2).foregroundStyle(.red).lineLimit(2)}
        }
        .onReceive(player.$playing.removeDuplicates()){playing=$0}
        .onReceive(player.$loading.removeDuplicates()){loading=$0}
        .onReceive(player.$error.removeDuplicates()){error=$0}
    }
}
@MainActor
struct LyricsPanel: View {
    let model: AppModel
    let player: NativePlayer
    var colors: NoiseColors
    var minimal=false
    @State private var confirmDownload=false
    @State private var sharing=false
    @State private var document:LyricsDocument?
    @State private var loading:Bool
    @State private var downloaded:Bool
    init(model:AppModel,player:NativePlayer,colors:NoiseColors,minimal:Bool=false){
        self.model=model;self.player=player;self.colors=colors;self.minimal=minimal
        _document=State(initialValue:model.lyricsTrackID==player.track?.id ? model.lyrics:nil)
        _loading=State(initialValue:model.lyricsLoading || model.lyricsTrackID != player.track?.id)
        _downloaded=State(initialValue:model.lyricsDownloaded)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            if let doc=document{
                if !minimal{HStack{
                    if let source=doc.source{Text(source.label).font(.caption2).foregroundStyle(colors.muted)}
                    Spacer()
                    IconButton(symbol:"square.and.arrow.up",label:"Compartir fragmento",color:colors.muted){sharing=true}.disabled(!doc.hasText)
                    IconButton(symbol:downloaded ? "checkmark.circle.fill":"arrow.down.circle",label:downloaded ? "Eliminar letra descargada":"Descargar letra",color:downloaded ? colors.accent:colors.muted){
                        confirmDownload=true
                    }.disabled(!downloaded && !doc.hasText)
                }}
                if doc.instrumental{EmptyMessage(icon:"music.note",title:"Instrumental",detail:"")}
                else if !doc.lines.isEmpty{SyncedLyricsView(model:model,player:player,colors:colors,lightweight:minimal)}
                else{ScrollView{Text(doc.plain).font(.title3).frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)}}
            }else if loading{
                ProgressView("Buscando letra…").frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{EmptyMessage(icon:"quote.bubble",title:"Sin letra disponible",detail:"")}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .sheet(isPresented:$sharing){
                if let song=player.track,let doc=model.lyrics{LyricExcerpt(track:song,document:doc)}
            }
            .onReceive(model.$lyrics.removeDuplicates()){document=$0}
            .onReceive(model.$lyricsLoading.removeDuplicates()){loading=$0}
            .onReceive(model.$lyricsDownloaded.removeDuplicates()){downloaded=$0}
            .onReceive(player.$track.map{$0?.id}.removeDuplicates()){id in
                sharing=false;confirmDownload=false
                if model.lyricsTrackID != id{document=nil;loading=id != nil}
            }
            .confirmationDialog(downloaded ? "¿Eliminar letra descargada?":"¿Descargar letra?",isPresented:$confirmDownload,titleVisibility:.visible){
                Button(downloaded ? "Eliminar":"Descargar",role:downloaded ? .destructive:nil){model.toggleDownloadedLyrics()}
                Button("Cancelar",role:.cancel){}
            }message:{Text(downloaded ? "Se eliminará la copia guardada en este dispositivo.":"Podrás consultar esta letra sin conexión.")}
    }
}
@MainActor
struct QueueView: View {
    let model: AppModel
    let player: NativePlayer
    @State private var revision=0
    var body: some View {
        let _=revision
        let rows=model.visibleQueue()
        VStack(alignment: .leading, spacing: 15) {
            SectionTitle(title:player.flowMode ? "Nøise Flow":"Cola de reproducción")
            if player.track != nil,!model.queueReadOnly{
                DisclosureGroup("Configurar reproducción automática"){AutoplaySettingsPanel(model:model).padding(.vertical,10)}
                if model.recommendationWorking{ProgressView("Preparando canciones…").controlSize(.small)}
                else if !model.recommendationStatus.isEmpty{Text(model.recommendationStatus).font(.caption).foregroundStyle(.secondary)}
            }
            if model.queueReadOnly{Text("Cola del dispositivo o anfitrión · solo lectura").font(.caption).foregroundStyle(.secondary)}
            if rows.isEmpty { EmptyMessage(icon: "list.bullet", title: "Tu cola está vacía", detail: "Añade canciones para reproducirlas a continuación.") }
            else {
                LazyVStack(spacing:6){
                ForEach(rows) { row in
                    let index=row.id, song=row.track
                    HStack(spacing: 12) {
                        Button { if !model.queueReadOnly{player.jump(to: index)} } label: {
                            HStack {
                                SongArt(model: model, track: song).frame(width: 43)
                                VStack(alignment: .leading, spacing: 4) { Text(song.title).font(.headline).lineLimit(1); Text(song.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if index == model.visibleQueueIndex { PlayingNoiseMark(playing:player.playing).frame(width:25,height:25).foregroundStyle(model.color).accessibilityLabel("Actual") }
                        else if !model.queueReadOnly {
                            if player.automaticIDs.contains(song.id){Image(systemName:"sparkles").font(.caption).foregroundStyle(model.color).help("Reproducir a continuación")}
                            if index>player.index,!player.shareSession,!player.remoteDisplay {
                                IconButton(symbol:"chevron.up",label:"Subir en la cola"){if !player.moveUpcoming(from:index,to:index-1){model.notification="Espera a que termine la transición para ordenar la cola."}}.disabled(index==player.index+1)
                                IconButton(symbol:"chevron.down",label:"Bajar en la cola"){if !player.moveUpcoming(from:index,to:index+1){model.notification="Espera a que termine la transición para ordenar la cola."}}.disabled(index==player.queue.count-1)
                            }
                            IconButton(symbol: "xmark", label: "Quitar de la cola") { player.remove(at: index) } }
                    }.padding(8).background(index == model.visibleQueueIndex ? model.color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                }
            }
        }
        .onReceive(player.$queue.removeDuplicates()){_ in revision+=1}
        .onReceive(player.$index.removeDuplicates()){_ in revision+=1}
        .onReceive(player.$automaticIDs.removeDuplicates()){_ in revision+=1}
        .onReceive(player.$flowMode.removeDuplicates()){_ in revision+=1}
        .onReceive(model.$displayedRemoteQueue.removeDuplicates()){_ in revision+=1}
        .onReceive(model.$recommendationWorking.removeDuplicates()){_ in revision+=1}
        .onReceive(model.$recommendationStatus.removeDuplicates()){_ in revision+=1}
        .onReceive(model.transportChanges){_ in revision+=1}
        .onReceive(model.artworkChanges){_ in revision+=1}
    }
}
