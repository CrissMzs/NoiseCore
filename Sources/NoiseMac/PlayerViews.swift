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
        HStack(spacing: large ? 12 : 0) {
            if !player.djMode{IconButton(symbol: "shuffle", label: "Aleatorio", color: player.shuffle ? accent : .secondary, size: large ? 21 : 15) { player.toggleShuffle() }}
            IconButton(symbol: "backward.end.fill", label: "Anterior", color: .primary, size: large ? 24 : 17) { player.previous() }
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(large ? accent:Color.white.opacity(0.14))
                    if !large{Circle().strokeBorder(.white.opacity(0.23),lineWidth:1)}
                    if player.loading { TransportLoadingRing(stroke:onAccent,diameter:large ? 22:15) }
                    else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: large ? 24 : 16, weight: .semibold)).foregroundStyle(onAccent) }
                }.frame(width: large ? 56 : 32, height: large ? 56 : 32)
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
    let player: NativePlayer
    var accent: Color
    var compact = false
    @State private var scrubbed: Double = 0
    @State private var dragging = false
    @State private var file:URL?
    @State private var editingID:String?
    @State private var lyricRevision=0
    @State private var sampledPosition:Double=0
    @State private var sampledDuration:Double=0
    @Environment(\.noiseWindowContentActive) private var contentActive
    private func sample(){
        guard contentActive else{return}
        let position=player.timelinePosition,duration=player.timelineDuration
        if sampledPosition != position{sampledPosition=position}
        if sampledDuration != duration{sampledDuration=duration}
    }
    var body: some View {
        let _=lyricRevision
        let current=dragging ? scrubbed:sampledPosition
        VStack(spacing:0){
        if !compact {
            PlaybackWaveform(file:file,progress:current/max(0.001,player.timelineDuration),accent:accent,sourceFraction:player.timelineDuration/max(0.001,player.duration))
                .task(id:(player.track?.id ?? "")+String(model.downloadIDs.contains(player.track?.id ?? ""))){
                    file=player.track.flatMap{model.localAudio($0)}
                }
        }
        HStack(spacing: compact ? 5:8) {
            Text(durationLabel(current)).frame(width:compact ? 35:39,alignment:.trailing)
            Slider(value: Binding(get: { dragging ? scrubbed : min(sampledPosition, max(0.001, sampledDuration)) }, set: {
                scrubbed = $0
                if !dragging { sampledPosition=$0;player.seekTimeline($0) }
            }), in: 0...max(0.001, sampledDuration), onEditingChanged: { editing in
                if editing { if !model.lyricsSidebar && model.lyricsTrackID != player.track?.id { model.loadLyrics(for:player.track) }; editingID=player.track?.id; scrubbed = player.timelinePosition; dragging = true }
                else { if dragging,editingID==player.track?.id {player.seekTimeline(scrubbed)}; dragging = false;editingID=nil }
            }).tint(accent).controlSize(compact ? .small:.regular).disabled(player.track == nil || player.timelineDuration <= 0)
                .modifier(DesktopSliderBezel()).accessibilityLabel("Posición de reproducción")
            Text(durationLabel(sampledDuration)).frame(width:compact ? 35:39,alignment:.leading)
        }.font(.system(size: compact ? 10:11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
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
                let rows=model.scrubLyricRows(trackID:editingID)
                let index=LyricPresentation.active(rows,position:scrubbed)
                let line=index.flatMap{rows.indices.contains($0) ? rows[$0].text:nil}
                Text([durationLabel(scrubbed),line].compactMap{$0}.joined(separator:"  "))
                    .font(.callout.weight(.medium)).lineLimit(2).padding(8)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:9))
                    .fixedSize(horizontal:false,vertical:true).offset(y:compact ? 18:-42).allowsHitTesting(false)
            }
        }
        .onAppear{sample()}
        .onChange(of:contentActive){_,value in if value{sample()}}
        // Transport publishes a precise PCM clock. Only this small slider
        // samples it, at 4 Hz, rather than rebuilding the player every tick.
        .onReceive(player.objectWillChange.receive(on:RunLoop.main).throttle(for:.milliseconds(250),scheduler:RunLoop.main,latest:true)){_ in sample()}
        .onReceive(player.$track.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in dragging=false;editingID=nil;sample()}
        .onReceive(model.$lyrics.receive(on:RunLoop.main)){_ in if dragging{lyricRevision+=1}}
    }
}
@MainActor
struct DesktopPlayerBar: View {
    let model:AppModel
    @State private var modelRevision=0
    let player:NativePlayer
    @State private var song:Track?
    @State private var playerError:String?
    var colors:NoiseColors
    var body:some View{
        let _=modelRevision
        VStack(spacing:4){
            HStack(spacing:12){
                trackIdentity.frame(minWidth:135,idealWidth:210,maxWidth:255,alignment:.leading)
                VStack(spacing:1){
                    PlayerTransport(player:player,accent:colors.accent,onAccent:colors.accent,expandAction:{model.openExpandedPlayer()})
                        .fixedSize(horizontal:true,vertical:false)
                    DesktopTimelineStrip(model:model,player:player,colors:colors)
                }.frame(minWidth:202,maxWidth:.infinity)
                trailingControls.fixedSize(horizontal:true,vertical:false)
            }
            if let error=playerError{Text(error).font(.caption2).foregroundStyle(.red).lineLimit(1)}
        }.padding(.horizontal,12).padding(.vertical,8).frame(maxWidth:.infinity)
            .desktopGlassCard(radius:15,strength:0.085)
            .onReceive(player.$track.removeDuplicates()){song=$0}
            .onReceive(player.$error.removeDuplicates()){playerError=$0}
            .onReceive(model.transportChanges){_ in modelRevision+=1}
    }
    private var trackIdentity:some View{
        HStack(spacing:9){
            TransportCover(model:model,player:player,radius:7).frame(width:43,height:43)
            VStack(alignment:.leading,spacing:2){
                if let song{
                    HStack(spacing:1){
                        Button{model.navigate(.album(song.albumKey))}label:{
                            Text(song.title).font(.system(size:13,weight:.semibold)).lineLimit(1)
                        }.buttonStyle(.plain).help("Ver álbum")
                        QuickLibraryButton(model:model,song:song,accent:colors.accent,inactive:colors.muted,size:13)
                            .frame(width:26,height:24)
                    }
                    if let label=model.remoteDeviceLabel{Text("Escuchando en "+label).font(.caption2).foregroundStyle(colors.muted).lineLimit(1)}
                    else if model.share.guest && model.share.mode == .single{Text("Nøise Share · Anfitrión").font(.caption2).foregroundStyle(colors.muted).lineLimit(1)}
                    else{ArtistLinks(model:model,song:song).font(.caption2).foregroundStyle(colors.muted).lineLimit(1)}
                }else{
                    Text("Nøise").font(.system(size:13,weight:.semibold))
                    Text("Elige una canción").font(.caption2).foregroundStyle(colors.muted)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private var trailingControls:some View{
        HStack(spacing:3){
            DesktopVolumeStrip(player:player,colors:colors)
            HStack(spacing:0){
                DesktopAirPlayControl(player:player,color:colors.muted)
                    .disabled(model.remoteDeviceLabel != nil || model.share.active)
                if model.account != nil{ShareControlButton(model:model,share:model.share,color:colors.muted)}
            }.padding(.horizontal,2).desktopGlassCard(radius:8,strength:0.08)
            IconButton(symbol:"quote.bubble",label:model.lyricsSidebar ? "Ocultar letras":"Mostrar letras",color:model.lyricsSidebar ? colors.accent:colors.muted,size:14){model.setLyricsSidebar(!model.lyricsSidebar)}
                .accessibilityIdentifier("noise.toggleLyricsSidebar")
            IconButton(symbol:"list.bullet",label:"Cola",color:colors.muted,size:14){model.toggleQueue()}
            ActivityCloudButton(model:model,color:colors.muted,anchorActive:!model.expandedPlayer)
            if let person=model.socialDirectory?.profile{
                ProfileToolbarButton(model:model,activity:model.friendActivity,share:model.share,person:person)
            }else{
                Menu{
                    if model.remoteDeviceLabel != nil{Button("Transferir a este Mac"){model.transferDeviceHere()}}
                    Button("Ajustes"){model.settings=true}
                }label:{Image(systemName:"person.crop.circle").font(.system(size:19)).frame(width:26,height:28)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
    }
}

@MainActor
private struct DesktopTimelineStrip:View{
    let model:AppModel
    let player:NativePlayer
    let colors:NoiseColors
    var body:some View{
        PlayerTimeline(model:model,player:player,accent:colors.accent,compact:true)
            .foregroundStyle(colors.muted)
    }
}
@MainActor
private struct DesktopVolumeStrip:View{
    let player:NativePlayer
    let colors:NoiseColors
    @State private var volume=0.9
    @State private var previousVolume=0.9
    var body:some View{
        HStack(spacing:1){
            Button{
                if volume>0.001{previousVolume=volume;player.volume=0}
                else{player.volume=max(0.05,previousVolume)}
            }label:{
                Image(systemName:volume<=0.001 ? "speaker.slash.fill":"speaker.wave.2")
                    .font(.system(size:13,weight:.medium)).frame(width:20,height:27)
            }.buttonStyle(.plain).help(volume<=0.001 ? "Activar sonido":"Silenciar").foregroundStyle(colors.muted)
            Slider(value:Binding(get:{volume},set:{value in volume=value;player.volume=value}),in:0...1)
                .controlSize(.small).tint(colors.accent).frame(width:60).accessibilityLabel("Volumen")
        }.onReceive(player.$volume.removeDuplicates()){volume=$0}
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
