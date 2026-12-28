import SwiftUI
import Combine
import AppKit
import NoiseCore

@MainActor
struct PlayerTransport: View {
    let player:NativePlayer
    @State private var revision=0
    var accent: Color
    var large = false
    var onAccent:Color = .white
    var expandAction:(()->Void)? = nil
    var body: some View {
        let _=revision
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
        .onReceive(player.$track.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$playing.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$loading.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$shuffle.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$repeatMode.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$djMode.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
    }
}
@MainActor
struct PlayerTimeline: View {
    let model:AppModel
    @ObservedObject var player: NativePlayer
    var accent: Color
    var compact = false
    @State private var scrubbed: Double = 0
    @State private var dragging = false
    @State private var file:URL?
    @State private var editingID:String?
    @State private var lyricRevision=0
    var body: some View {
        let _=lyricRevision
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
        .onReceive(model.$lyrics.receive(on:RunLoop.main)){_ in if dragging{lyricRevision+=1}}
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
                    IconButton(symbol:"list.bullet",label:"Cola",color:colors.muted){model.toggleQueue()}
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
    let player:NativePlayer
    let colors:NoiseColors
    var body:some View{
        HStack(spacing:10){
            DesktopTimelineTime(player:player,remaining:false)
            PlayerTimeline(model:model,player:player,accent:colors.accent,compact:true)
            DesktopTimelineTime(player:player,remaining:true)
        }.font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(colors.muted)
    }
}
@MainActor
private struct DesktopTimelineTime:View{
    let player:NativePlayer
    let remaining:Bool
    @State private var seconds:Double=0
    var body:some View{
        Text(durationLabel(seconds)).frame(width:40,alignment:remaining ? .leading:.trailing)
            .onReceive(player.objectWillChange.receive(on:RunLoop.main).throttle(for:.milliseconds(250),scheduler:RunLoop.main,latest:true)){_ in
                let value=(remaining ? player.timelineDuration:player.timelinePosition).rounded(.down)
                if value != seconds{seconds=value}
            }
            .onAppear{seconds=remaining ? player.timelineDuration:player.timelinePosition}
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
    let model:AppModel
    let player:NativePlayer
    @State private var revision=0
    var body:some View{
        let _=revision
        VStack(alignment:.leading,spacing:14){
            HStack{
                SectionTitle(title:player.flowMode ? "Nøise Flow":"Cola de reproducción")
                Spacer()
                IconButton(symbol:"xmark",label:"Cerrar cola"){model.closeQueue()}
            }
            if player.track != nil,!model.queueReadOnly{
                DisclosureGroup("Configurar reproducción automática"){AutoplaySettingsPanel(model:model).padding(.vertical,10)}
                if model.recommendationWorking{ProgressView("Preparando canciones…").controlSize(.small)}
                else if !model.recommendationStatus.isEmpty{Text(model.recommendationStatus).font(.caption).foregroundStyle(.secondary)}
            }
            if model.queueReadOnly{Text("Cola del dispositivo o anfitrión · solo lectura").font(.caption).foregroundStyle(.secondary)}
            if player.queue.isEmpty && model.displayedRemoteQueue==nil{
                EmptyMessage(icon:"list.bullet",title:"Tu cola está vacía",detail:"Añade canciones para reproducirlas a continuación.")
            }
            NativeQueueList(model:model).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
        .padding(.horizontal,30).padding(.top,25).padding(.bottom,15)
        .onReceive(player.$track.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(player.$flowMode.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$recommendationWorking.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$recommendationStatus.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.transportChanges){_ in revision+=1}
    }
}
