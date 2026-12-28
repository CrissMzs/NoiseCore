import SwiftUI
import UIKit
import UniformTypeIdentifiers
import NoiseCore

@main
@MainActor
struct NoiseiOSApp:App{
    @StateObject private var model=MobileModel()
    @AppStorage("ios.theme") private var theme="Monocromático"
    @Environment(\.scenePhase) private var phase
    var body:some Scene{
        WindowGroup{
            MobileRoot(model:model)
                .preferredColorScheme(theme=="Claro" ? .light:theme=="Sistema" ? nil:.dark)
                .task{await model.startup()}
                .onChange(of:phase){_,new in
                    if new == .background{model.player.persist();model.saveListening()}
                    if new == .active{model.refresh();model.pump();model.syncStats()}
                }
        }
    }
}
struct NoiseLogo:View{
    var body:some View{HStack(spacing:3){ForEach([8,15,25,15,8].indices,id:\.self){i in Capsule().frame(width:3,height:CGFloat([8,15,25,15,8][i]))}}.accessibilityHidden(true)}
}
struct MobileSurface{
    var theme:String
    var dark:Bool
    var background:Color{theme=="Monocromático" ? Color(white:0.125):theme=="OLED" ? .black:dark ? Color(red:0.09,green:0.08,blue:0.13):Color(white:0.97)}
    var panel:Color{theme=="Monocromático" ? Color(white:0.19):theme=="OLED" ? Color(white:0.10):dark ? Color(red:0.17,green:0.15,blue:0.22):.white}
    var accent:Color{theme=="Monocromático" ? .white:dark ? Color(red:0.72,green:0.64,blue:1):Color(red:0.47,green:0.38,blue:0.8)}
}
private enum MobileRoute:Hashable{case favorites,downloads,playlist(String),album(String),artist(String),settings,experience(MobileExperience)}
@MainActor
struct MobileRoot:View{
    @ObservedObject var model:MobileModel
    @Environment(\.colorScheme) private var scheme
    @AppStorage("ios.theme") private var theme="Monocromático"
    @State private var tab=0
    @State private var search=""
    @State private var showPlayer=false
    @State private var showSettings=false
    @State private var showShare=false
    @State private var showImport=false
    @State private var annual:AnnualWrapped?
    @State private var monthly=false
    @State private var newPlaylist=false
    @State private var name=""
    @State private var path:[MobileRoute]=[]
    private var colors:MobileSurface{MobileSurface(theme:theme,dark:scheme == .dark)}
    var body:some View{
        NavigationStack(path:$path){
            ScrollView{
                VStack(alignment:.leading,spacing:18){
                    switch tab{
                    case 0:home
                    case 1:searchPage
                    default:libraryPage
                    }
                }.padding(18).frame(maxWidth:900)
            }
            .background(colors.background)
            .toolbar{
                ToolbarItem(placement:.principal){HStack(spacing:6){NoiseLogo();Text("Nøise").font(.title2.bold())}}
                ToolbarItem(placement:.topBarLeading){if model.member != nil{Button{showShare=true}label:{Image(systemName:"person.2.wave.2")}.accessibilityLabel("Nøise Share")}}
                ToolbarItem(placement:.topBarTrailing){Button{showSettings=true}label:{Image(systemName:"gearshape")}.accessibilityLabel("Ajustes")}
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for:MobileRoute.self){route in
                if case .experience(let experience)=route{MobileExperiencePage(model:model,experience:experience).background(colors.background)}else{ScrollView{destination(route).padding(18)}.background(colors.background)}
            }
            .safeAreaInset(edge:.bottom,spacing:0){
                VStack(spacing:0){
                    MobileMiniPlayer(model:model,player:model.player,surface:colors){showPlayer=true}
                    Divider()
                    HStack{
                        tabButton(0,"Inicio","house")
                        tabButton(1,"Buscar","magnifyingglass")
                        tabButton(2,"Biblioteca","square.stack")
                    }.padding(.horizontal,8).padding(.vertical,7).background(colors.panel)
                }.background(colors.background)
            }
        }
        .tint(colors.accent)
        .sheet(isPresented:$showSettings){MobileSettings(model:model)}
        .sheet(isPresented:$showShare){NavigationStack{MobileSharePage(model:model)}}
        .fullScreenCover(item:$annual){summary in AnnualStoryDeck(summary:summary,artwork:{id in MobileArt(model:model,track:model.rows([id]).first)},close:{annual=nil},capsule:{model.edit(.init(.createCapsule,target:UUID().uuidString.lowercased(),text:summary.recap.capsuleName,trackIDs:summary.recap.capsule.map(\.trackID)));annual=nil;tab=2})}
        .fullScreenCover(isPresented:$monthly){MobileMonthlyStories(model:model,summary:WrappedSummary(rows:model.listening.rows))}
        .fullScreenCover(isPresented:$showPlayer){MobileNowPlaying(model:model,player:model.player,surface:colors){showPlayer=false}}
        .fileImporter(isPresented:$showImport,allowedContentTypes:[.audio],allowsMultipleSelection:true){result in
            switch result{case .success(let urls):Task{await model.importFiles(urls)};case .failure(let error):model.notice=error.localizedDescription}
        }
        .alert("Nueva playlist",isPresented:$newPlaylist){TextField("Nombre",text:$name);Button("Crear"){model.createPlaylist(name);name=""};Button("Cancelar",role:.cancel){}}
        .alert("Nøise",isPresented:Binding(get:{model.notice != nil},set:{if !$0{model.notice=nil}})){Button("Aceptar"){model.notice=nil}}message:{Text(model.notice ?? "")}
    }
    private func tabButton(_ value:Int,_ title:String,_ symbol:String)->some View{
        Button{withAnimation(.easeInOut(duration:0.19)){tab=value;path=[]}}label:{
            VStack(spacing:4){Image(systemName:symbol).font(.system(size:21,weight:.medium));Text(title).font(.caption2.bold())}
                .frame(maxWidth:.infinity).padding(.vertical,7).background(tab==value ? colors.accent.opacity(0.13):.clear,in:RoundedRectangle(cornerRadius:15)).foregroundStyle(tab==value ? colors.accent:.secondary)
        }.buttonStyle(.plain).accessibilityAddTraits(tab==value ? .isSelected:[])
    }
    private var home:some View{
        VStack(alignment:.leading,spacing:16){
            Text(MomentPeriod.at().greeting).font(.system(size:34,weight:.heavy)).tracking(-1)
            TimelineView(.periodic(from:Date(),by:60)){clock in
                let preview=model.annualPreview && model.annualPreviewOwner
                if AnnualWindow.visible(clock.date,preview:preview){
                    let window=AnnualWindow(now:clock.date,forcePreview:preview)
                    Button{annual=AnnualWrapped(rows:model.listening.rows,now:clock.date,preview:preview)}label:{
                        HStack{VStack(alignment:.leading,spacing:8){Text("NØISE / WRAPPED ANUAL").font(.caption.bold());Text("Un año. Tu universo.").font(.title.bold());Text(window.preview ? "Vista previa":"Tu historia en música").font(.caption)};Spacer();Text(String(window.year)).font(.title.bold())}.padding(20).foregroundStyle(.white).background(LinearGradient(colors:[.indigo,.purple,.black],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                    }.buttonStyle(.plain)
                }
                if WrappedSummary(rows:model.listening.rows,now:clock.date).available{Button{monthly=true}label:{HStack{Image(systemName:"sparkles");Text("Tu resumen mensual").font(.headline);Spacer();Image(systemName:"chevron.right")}.padding(20).foregroundStyle(.white).background(LinearGradient(colors:[.purple,.indigo],startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:18))}.buttonStyle(.plain)}
            }
            if !model.visible.isEmpty{
                MobileFeatureHero(model:model,colors:colors)
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){
                    ForEach([MobileExperience.flow,.dj,.moments,.wrapped,.friends,.store],id:\.self){item in
                        NavigationLink(value:MobileRoute.experience(item)){
                            HStack(spacing:10){
                                Image(systemName:item.icon).font(.headline).frame(width:40,height:44).background(colors.accent.opacity(0.16))
                                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer(minLength:4)
                            }.background(colors.panel,in:RoundedRectangle(cornerRadius:11)).clipShape(RoundedRectangle(cornerRadius:11))
                        }.buttonStyle(.plain)
                    }
                }
            }
            if model.member==nil && model.catalog.isEmpty{
                VStack(alignment:.leading,spacing:13){
                    Text("Tu música, en tu iPhone").font(.title2.bold())
                    Text("Inicia sesión con tu Nøise o importa tus archivos de audio.").foregroundStyle(.secondary)
                    Button("Iniciar sesión"){showSettings=true}.buttonStyle(.borderedProminent)
                    Button("Importar archivos"){showImport=true}.buttonStyle(.bordered)
                }.padding(19).frame(maxWidth:.infinity,alignment:.leading).background(colors.panel,in:RoundedRectangle(cornerRadius:18))
            }
            if !model.playlists.isEmpty{
                Text("Tus playlists").font(.title2.bold())
                ScrollView(.horizontal,showsIndicators:false){HStack(spacing:13){ForEach(model.playlists.prefix(10)){p in
                    NavigationLink(value:MobileRoute.playlist(p.id)){VStack(alignment:.leading,spacing:6){MobileArt(model:model,playlist:p).frame(width:125,height:125);Text(p.name).font(.subheadline.bold()).lineLimit(1)}.frame(width:125)}
                        .buttonStyle(.plain)
                }}}
            }
            if model.busy{ProgressView("Sincronizando biblioteca…")}
            Text("Música").font(.title2.bold())
            songList(Array(model.visible.prefix(80)))
        }
    }
    private var searchPage:some View{
        VStack(alignment:.leading,spacing:14){
            Text("Buscar").font(.largeTitle.bold())
            HStack{Image(systemName:"magnifyingglass");TextField("Canciones, artistas y álbumes",text:$search).autocorrectionDisabled();if !search.isEmpty{Button{search=""}label:{Image(systemName:"xmark.circle.fill")}}}
                .padding(12).background(colors.panel,in:RoundedRectangle(cornerRadius:12))
            if !search.isEmpty{songList(Array(model.visible.filter{$0.matches(search)}.prefix(200)))}
            else{Text("Encuentra música en tu biblioteca.").foregroundStyle(.secondary)}
        }
    }
    private var libraryPage:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{Text("Biblioteca").font(.largeTitle.bold());Spacer();Button{newPlaylist=true}label:{Image(systemName:"plus.circle").font(.title2)}}
            NavigationLink(value:MobileRoute.favorites){libraryRow("Favoritas",symbol:"heart.fill",detail:"\(model.favorites.count) canciones")}
            NavigationLink(value:MobileRoute.downloads){libraryRow("Descargadas",symbol:"arrow.down.circle",detail:"\(model.localTracks.count) disponibles")}
            if model.member==nil{Button{showImport=true}label:{libraryRow("Importar archivos",symbol:"folder",detail:"Almacenamiento local")}}
            ForEach([MobileExperience.wrapped,.dna,.connections,.universe,.friends,.store,.sessions],id:\.self){item in
                NavigationLink(value:MobileRoute.experience(item)){libraryRow(item.title,symbol:item.icon,detail:item.subtitle)}
            }
            ForEach(model.playlists){p in
                NavigationLink(value:MobileRoute.playlist(p.id)){
                    HStack(spacing:12){MobileArt(model:model,playlist:p).frame(width:54,height:54);VStack(alignment:.leading){Text(p.name).font(.headline);Text("\(p.trackIDs.count) canciones").font(.caption).foregroundStyle(.secondary)};Spacer();if p.pinned{Image(systemName:"pin.fill")}}
                }.buttonStyle(.plain)
            }
        }.buttonStyle(.plain)
    }
    private func libraryRow(_ name:String,symbol:String,detail:String)->some View{
        HStack(spacing:12){Image(systemName:symbol).font(.title2).frame(width:54,height:54).background(colors.panel,in:RoundedRectangle(cornerRadius:10));VStack(alignment:.leading){Text(name).font(.headline);Text(detail).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}
    }
    @ViewBuilder private func destination(_ route:MobileRoute)->some View{
        switch route{
        case .favorites:collection("Favoritas",rows:model.favorites)
        case .downloads:
            VStack(alignment:.leading,spacing:13){
                Text("Descargadas").font(.largeTitle.bold())
                if !model.pendingDownloads.isEmpty{
                    HStack{Text("\(model.pendingDownloads.count) pendientes");Spacer();Button("Reanudar"){model.pump()}}
                    if let progress=model.progress{ProgressView(value:progress)}
                }
                songList(model.localTracks)
            }
        case .playlist(let id):
            if let p=model.playlists.first(where:{$0.id==id}){
                VStack(alignment:.leading,spacing:14){
                    MobileArt(model:model,playlist:p).frame(maxWidth:220,maxHeight:220).frame(maxWidth:.infinity)
                    collection(p.name,rows:model.rows(p.trackIDs),playlist:p)
                    MobileMixEditor(model:model,playlist:p)
                    if model.member != nil{Toggle("Descargar automáticamente en este iPhone",isOn:Binding(get:{model.automaticDownloads.rules.contains("playlist:"+p.id)},set:{model.setAutomatic(p.id,enabled:$0)}))}
                    Menu("Administrar playlist"){
                        Button(p.pinned ? "Desfijar":"Fijar"){model.edit(.init(.pin,target:p.id,flag:!p.pinned))}
                        Button(p.isPublic ? "Hacer privada":"Hacer pública"){model.edit(.init(.visibility,target:p.id,flag:!p.isPublic))}
                        Button(p.mix.enabled ? "Desactivar mezclas":"Activar mezclas"){model.edit(.init(.mixEnabled,target:p.id,flag:!p.mix.enabled))}
                    }
                }
            }
        case .album(let key):let rows=model.catalog.filter{$0.albumKey==key};collection(rows.first?.albumLabel ?? "Álbum",rows:rows)
        case .artist(let key):let rows=model.catalog.filter{$0.artist.folded==key};collection(rows.first?.artistLabel ?? "Artista",rows:rows)
        case .settings:MobileSettings(model:model)
        case .experience(let experience):MobileExperiencePage(model:model,experience:experience)
        }
    }
    private func collection(_ title:String,rows:[Track],playlist:Playlist?=nil)->some View{
        VStack(alignment:.leading,spacing:14){
            Text(title).font(.largeTitle.bold())
            HStack{
                Button{if let first=rows.first(where:{model.playable($0)}){model.play(first,in:rows,playlist:playlist)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)
                if model.member != nil{Button{model.enqueue(rows,playlist:playlist)}label:{Image(systemName:"arrow.down.circle")}.buttonStyle(.bordered)}
            }
            songList(rows,playlist:playlist)
        }
    }
    private func songList(_ rows:[Track],playlist:Playlist?=nil)->some View{
        LazyVStack(spacing:12){
            ForEach(rows){song in
                HStack(spacing:11){
                    Button{model.play(song,in:rows,playlist:playlist)}label:{
                        HStack(spacing:11){MobileArt(model:model,track:song).frame(width:46,height:46)
                            VStack(alignment:.leading,spacing:3){Text(song.title).font(.subheadline.bold()).lineLimit(1);Text(song.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)};Spacer(minLength:0)}
                    }.buttonStyle(.plain)
                    if model.localURL(song) != nil{Image(systemName:"arrow.down.circle.fill").font(.caption).foregroundStyle(.secondary)}
                    Menu{
                        Button(model.library.favorites.contains(song.id) ? "Quitar favorita":"Agregar a favoritas"){model.favorite(song)}
                        if model.member != nil,model.localURL(song)==nil{Button("Descargar"){model.enqueue([song])}}
                        Menu("Agregar a playlist"){ForEach(model.playlists){p in Button(p.name){model.edit(.init(.addTrack,target:p.id,text:song.id))}}}
                        NavigationLink("Ver álbum",value:MobileRoute.album(song.albumKey))
                        NavigationLink("Ver artista",value:MobileRoute.artist(song.artist.folded))
                    }label:{Image(systemName:"ellipsis").frame(width:34,height:42)}
                }
            }
        }
    }
}
@MainActor
struct MobileArt:View{
    @ObservedObject var model:MobileModel
    var track:Track?=nil
    var playlist:Playlist?=nil
    @State private var image:UIImage?
    @State private var loaded:String?
    private var key:String{
        let account=model.member?.id ?? "guest"
        let identifier=playlist?.id ?? track?.id ?? ""
        let cover=playlist?.cover ?? track?.coverKey ?? ""
        let songs=playlist?.trackIDs.joined(separator:",") ?? ""
        return [account,identifier,cover,songs].joined(separator:"|")
    }
    var body:some View{
        ZStack{
            RoundedRectangle(cornerRadius:9).fill(.secondary.opacity(0.18))
            if let image,loaded==key{GeometryReader{g in Image(uiImage:image).resizable().scaledToFill().frame(width:g.size.width,height:g.size.height).clipped()}}
            else{NoiseLogo().foregroundStyle(.secondary)}
        }.aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:9))
            .task(id:key+"|"+String(model.online)+"|"+String(model.offline)){
                let current=key
                let result:UIImage?
                if let playlist{result=await model.playlistArt(playlist)}else if let track{result=await model.artwork(track)}else{result=nil}
                guard !Task.isCancelled,current==key else{return}
                if let result{image=result;loaded=current}
            }
    }
}
@MainActor
private struct MobileMiniPlayer:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    var surface:MobileSurface
    var expand:()->Void
    var body:some View{
        if let track=player.track{
            VStack(spacing:0){
                HStack(spacing:10){
                    Button(action:expand){HStack(spacing:10){MobileArt(model:model,track:track).frame(width:42,height:42);VStack(alignment:.leading){Text(track.title).font(.subheadline.bold()).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)};Spacer(minLength:0)}}.buttonStyle(.plain)
                    Button{player.toggle()}label:{Image(systemName:player.playing || player.loading ? "pause.fill":"play.fill").frame(width:34,height:42)}
                    Button{player.next()}label:{Image(systemName:"forward.end.fill").frame(width:34,height:42)}
                }.padding(8)
                ProgressView(value:min(1,player.position/max(1,player.duration))).tint(surface.accent)
            }.background(surface.panel,in:RoundedRectangle(cornerRadius:12)).clipShape(RoundedRectangle(cornerRadius:12)).padding(.horizontal,9).padding(.bottom,6)
        }
    }
}
@MainActor
private struct MobileNowPlaying:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    var surface:MobileSurface
    var close:()->Void
    @State private var page=0
    @State private var seeking=false
    @State private var draft=0.0
    @State private var experience:MobileExperience?
    @State private var carMode=false
    @State private var showQueue=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View{
        VStack(spacing:15){
            HStack{Button(action:close){Image(systemName:"chevron.down").font(.title2)};Spacer();Text("Reproduciendo").font(.subheadline.bold());Spacer();Button{withAnimation(.easeInOut(duration:0.22)){page=page==0 ? 1:0}}label:{Image(systemName:page==1 ? "music.note":"quote.bubble").font(.title2)}}.padding(.top,14)
            if page==0{
                MobileAnimatedArt(model:model,track:player.track).frame(maxWidth:400,maxHeight:400).frame(maxHeight:.infinity)
            }else{
                MobileLyrics(model:model,player:player).frame(maxHeight:.infinity)
                if model.wavesEnabled && !reduceMotion{LyricRibbons(active:player.playing,color:surface.accent,amplitude:{player.visualAmplitude}).frame(height:55)}
            }
            if let song=player.track{
                HStack{
                    VStack(alignment:.leading,spacing:4){Text(song.title).font(.title2.bold()).lineLimit(1);Text(song.artistLabel).foregroundStyle(.secondary).lineLimit(1)}
                    Spacer()
                    Button{model.favorite(song)}label:{Image(systemName:model.library.favorites.contains(song.id) ? "heart.fill":"heart").font(.title2)}
                }
            }
            Slider(value:Binding(get:{seeking ? draft:min(player.position,max(1,player.duration))},set:{draft=$0;if !seeking{player.seek($0)}}),in:0...max(1,player.duration),onEditingChanged:{active in if active{draft=player.position;seeking=true}else{player.seek(draft);seeking=false}})
            HStack{Text(format(player.position));Spacer();Text(format(player.duration))}.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing:22){
                Button{player.shuffle.toggle()}label:{Image(systemName:"shuffle").foregroundStyle(player.shuffle ? surface.accent:.secondary)}
                Button{player.previous()}label:{Image(systemName:"backward.end.fill").font(.title)}
                Button{player.toggle()}label:{ZStack{Circle().fill(surface.accent).frame(width:68,height:68);if player.loading{ProgressView().tint(.black)}else{Image(systemName:player.playing ? "pause.fill":"play.fill").font(.title).foregroundStyle(surface.background)}}}
                Button{player.next()}label:{Image(systemName:"forward.end.fill").font(.title)}
                Button{player.cycleRepeat()}label:{Image(systemName:player.repeatMode == .one ? "repeat.1":"repeat").foregroundStyle(player.repeatMode == .off ? .secondary:surface.accent)}
            }.frame(maxWidth:.infinity)
            HStack{
                Button{withAnimation(.easeInOut(duration:0.22)){page=page==1 ? 0:1}}label:{Image(systemName:"quote.bubble")}.accessibilityLabel("Letras")
                Spacer()
                Button{experience = .connections}label:{Image(systemName:"globe.americas")}.accessibilityLabel("Nøise Connections")
                Spacer()
                Button{experience = .data}label:{Image(systemName:"sparkles")}.accessibilityLabel("Nøise Data")
                Spacer()
                Button{carMode=true}label:{Image(systemName:"car")}.accessibilityLabel("Modo carro")
                Spacer()
                Button{showQueue=true}label:{Image(systemName:"list.bullet")}.accessibilityLabel("Cola")
            }.font(.title3)
            if let error=player.error{Text(error).font(.caption).foregroundStyle(.red)}
        }.padding(24).background(surface.background.ignoresSafeArea()).tint(surface.accent)
            .sheet(item:$experience){experience in NavigationStack{MobileExperiencePage(model:model,experience:experience)}}
            .sheet(isPresented:$showQueue){NavigationStack{MobileQueuePage(model:model)}}
            .fullScreenCover(isPresented:$carMode){MobileCarView(model:model,player:player)}
            .onAppear{player.useVisualMeter(model.wavesEnabled && page==1 && !reduceMotion)}
            .onDisappear{player.useVisualMeter(false)}
            .onChange(of:page){_,value in player.useVisualMeter(value==1 && model.wavesEnabled && !reduceMotion)}
    }
    private func format(_ seconds:Double)->String{let t=Int(max(0,seconds.isFinite ? seconds:0));return String(format:"%d:%02d",t/60,t%60)}
}
@MainActor
struct MobileQueuePage:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var revision=0
    var readOnly=false
    var body:some View{
        let _=revision
        let canEdit = !readOnly && !model.queueReadOnly
        let rows=model.visibleQueue(),current=model.visibleQueueIndex
        List{
            if !canEdit{Text("Cola compartida · solo lectura").font(.caption).foregroundStyle(.secondary)}
            if rows.isEmpty{Text(model.queueReadOnly ? "Esperando la cola del anfitrión o dispositivo…":"Tu cola está vacía").foregroundStyle(.secondary)}
            ForEach(rows.filter{$0.id>=current}){row in
                HStack(spacing:10){
                    MobileArt(model:model,track:row.track).frame(width:45,height:45)
                    VStack(alignment:.leading,spacing:3){
                        Text(row.track.title).lineLimit(1)
                        Text(row.track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if row.id==current{Image(systemName:"waveform").foregroundStyle(.tint)}
                    else if canEdit{Button{model.player.removeUpcoming(row.id)}label:{Image(systemName:"xmark")}.buttonStyle(.borderless).accessibilityLabel("Quitar de la cola")}
                }.contentShape(Rectangle()).onTapGesture{if canEdit{model.player.jump(row.id)}}
            }
        }.navigationTitle("Cola de reproducción")
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
            .onReceive(model.player.$queue.removeDuplicates()){_ in revision+=1}
            .onReceive(model.player.$index.removeDuplicates()){_ in revision+=1}
    }
}
@MainActor
struct MobileLyrics:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    var body:some View{
        VStack(alignment:.leading){
            if let doc=model.lyrics{
                HStack{Text("Letras").font(.headline);Spacer();Button{model.saveLyrics()}label:{Image(systemName:model.lyricsSaved ? "checkmark.circle.fill":"arrow.down.circle")}}
                if doc.instrumental{ContentUnavailableView("Instrumental",systemImage:"music.note")}
                else if doc.lines.isEmpty{ScrollView{Text(doc.plain).font(.title2.bold()).frame(maxWidth:.infinity,alignment:.leading)}}
                else{
                    let lines=model.lyricsDisplay
                    let index=LyricPresentation.active(lines,position:player.position)
                    let primary=index.flatMap{lines.indices.contains($0) ? lines[$0]:nil}
                    let active=primary?.id
                    let voices=model.voiceTimeline.active(at:player.position,excluding:primary)
                    ScrollViewReader{proxy in
                        ScrollView{LazyVStack(alignment:.leading,spacing:20){
                            ForEach(lines){line in
                                VStack(alignment:.leading,spacing:8){
                                    Button{player.seek(line.time)}label:{
                                        lyricText(line,active:line.id==active,size:26)
                                    }.buttonStyle(.plain)
                                    if line.id==active{
                                        ForEach(voices){voice in lyricText(voice,active:true,size:voice.role == .background ? 16:20)}
                                    }
                                }.id(line.id)
                            }
                        }.padding(.vertical,28)}
                        .onChange(of:active){_,value in if let value{withAnimation(.easeInOut(duration:0.3)){proxy.scrollTo(value,anchor:.center)}}}
                        .onAppear{if let active{proxy.scrollTo(active,anchor:.center)}}
                    }
                }
            }else if model.lyricsLoading{ProgressView("Buscando letra…").frame(maxWidth:.infinity,maxHeight:.infinity)}
            else{ContentUnavailableView("Sin letra disponible",systemImage:"quote.bubble")}
        }
    }
    private func lyricText(_ line:LyricLine,active:Bool,size:CGFloat)->some View{
        Group{
            if model.lyricPrefs.wordSync,active,let words=line.words,!words.isEmpty{
                words.reduce(Text("")){text,word in text+Text(word.text).foregroundColor(.primary.opacity(0.35+0.65*word.progress(at:player.position)))}
            }else{Text(line.words?.map(\.text).joined() ?? (line.text.isEmpty ? "♪":line.text)).foregroundStyle(active ? .primary:.secondary)}
        }.font(.system(size:size,weight:.bold)).frame(maxWidth:.infinity,alignment:line.vocalRight==true ? .trailing:.leading).multilineTextAlignment(line.vocalRight==true ? .trailing:.leading)
    }

}
@MainActor
struct MobileSettings:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("ios.theme") private var theme="Monocromático"
    @State private var supabase=""
    @State private var key=""
    @State private var worker=""
    @State private var owner=""
    @State private var email=""
    @State private var password=""
    @State private var signing=false
    @State private var importConfig=false
    @State private var validating=false
    @State private var didPopulate=false
    @State private var accountError:String?
    private enum AccountField:Hashable{case email,password}
    @FocusState private var accountFocus:AccountField?
    private var draft:Deployment{Deployment(supabaseUrl:supabase,supabaseKey:key,workerUrl:worker,ownerId:owner)}
    private var accountBusy:Bool{signing || validating || model.restoringAccount}
    private var hasDeployment:Bool{!supabase.isEmpty && !key.isEmpty && !worker.isEmpty && !owner.isEmpty}
    private var savedDeployment:Bool{model.config.map{$0==draft} ?? false}
    var body:some View{
        NavigationStack{
            Form{
                Section("Cuenta"){
                    if let user=model.member{
                        Text(user.email ?? "Cuenta Nøise");Text(model.syncStatus).foregroundStyle(.secondary)
                        Button("Sincronizar"){model.refresh()}
                        Button("Cerrar sesión",role:.destructive){Task{await model.signOut()}}
                    }else{
                        accountFields
                    }
                }
                Section("Apariencia"){Picker("Tema",selection:$theme){ForEach(["Monocromático","Claro","Oscuro","OLED","Sistema"],id:\.self){Text($0).tag($0)}}}
                Section("Audio y descargas"){
                    Toggle("Modo sin conexión",isOn:$model.offline)
                    Toggle("Reproducción automática",isOn:$model.autoplayEnabled)
                    HStack{Text("Crossfade");Slider(value:$model.crossfade,in:0...12,step:1);Text("\(Int(model.crossfade)) s").monospacedDigit()}
                    Toggle("Portadas animadas",isOn:$model.motionEnabled)
                    Toggle("Ondas de audio",isOn:$model.wavesEnabled)
                    Toggle("Normalización",isOn:$model.audioPrefs.normalization)
                    Toggle("Sin pausas (archivos locales)",isOn:$model.audioPrefs.gapless)
                    NavigationLink("Nøise EQ"){MobileEQSettings(model:model)}
                    Button("Reanudar descargas"){model.pump()}
                }
                if model.member != nil{Section("Administración"){NavigationLink("Solicitudes y usuarios"){MobileAdminPage(model:model)}}}
                Section("Servicios"){NavigationLink("Nøise Share y dispositivos"){MobileSharePage(model:model)};NavigationLink("Inteligencia artificial"){MobileAISettings(model:model)};NavigationLink("Spotify"){MobileSpotifySettings(model:model)}}
                Section("Letras"){
                    Toggle("Lyrics Sync",isOn:Binding(get:{model.lyricPrefs.wordSync},set:{var prefs=model.lyricPrefs;prefs.wordSync=$0;model.lyricPrefs=prefs}))
                    Toggle("Lyrics Kanji",isOn:Binding(get:{model.lyricPrefs.preferKanji},set:{var prefs=model.lyricPrefs;prefs.preferKanji=$0;model.lyricPrefs=prefs}))
                    Picker("Proveedor",selection:Binding(get:{model.lyricPrefs.provider},set:{var prefs=model.lyricPrefs;prefs.provider=$0;model.lyricPrefs=prefs})){ForEach(LyricProvider.allCases){Text($0.label).tag($0)}}
                }
                if model.annualPreviewOwner && AnnualWindow.previewAllowed(){Section("Pruebas"){Toggle("Mostrar Wrapped anual",isOn:$model.annualPreview)}}
                Section{Text("NøiseCore iOS · 0.4.2").foregroundStyle(.secondary)}
            }.navigationTitle("Ajustes").toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
            .onAppear{
                if !didPopulate{didPopulate=true;if let c=model.config{populate(c)}}
            }
            .onChange(of:model.config){previous,current in
                if let current,previous.map({$0==draft}) ?? !hasDeployment{populate(current)}
            }
            .fileImporter(isPresented:$importConfig,allowedContentTypes:[.json]){result in
                do{
                    let url=try result.get();let accessed=url.startAccessingSecurityScopedResource()
                    defer{if accessed{url.stopAccessingSecurityScopedResource()}}
                    populate(try Deployment.importJSON(Data(contentsOf:url)));accountError=nil
                }catch{accountError=error.localizedDescription}
            }
            .alert("Nøise",isPresented:Binding(get:{model.notice != nil},set:{if !$0{model.notice=nil}})){Button("Aceptar"){model.notice=nil}}message:{Text(model.notice ?? "")}
        }
        .preferredColorScheme(theme=="Claro" ? .light:theme=="Sistema" ? nil:.dark)
    }
    @ViewBuilder private var accountFields:some View{
        Group{
            TextField("URL Supabase",text:$supabase).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Clave publishable o anon",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("URL Worker R2",text:$worker).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("UUID propietario",text:$owner).textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack(spacing:12){
                Button("Importar JSON"){accountFocus=nil;accountError=nil;importConfig=true}.buttonStyle(.borderless)
                Spacer()
                Button(action:validateConfiguration){
                    if validating{ProgressView().tint(.white)}else{Text("Validar")}
                }.buttonStyle(.borderedProminent).tint(.green)
                    .disabled(!hasDeployment || validating)
                    .accessibilityLabel(validating ? "Validando configuración":"Validar configuración")
            }
            if savedDeployment{Label("Configuración guardada",systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.footnote)}
            else if hasDeployment{Text("Valida para guardar la configuración.").font(.footnote).foregroundStyle(.secondary)}
            TextField("Correo",text:$email)
                .keyboardType(.emailAddress).textContentType(.username)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($accountFocus,equals:.email).submitLabel(.next)
                .onSubmit{accountFocus = .password}.submitScope()
            SecureField("Contraseña",text:$password)
                .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($accountFocus,equals:.password).submitLabel(.go)
                .onSubmit(signIn).submitScope()
            Button(signing ? "Iniciando…":"Iniciar sesión",action:signIn)
                .disabled(!hasDeployment || email.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || password.isEmpty)
        }.disabled(accountBusy)
        if model.restoringAccount{ProgressView("Restaurando configuración…")}
        if let accountError{Text(accountError).foregroundStyle(.red).font(.footnote)}
    }
    private func validateConfiguration(){
        guard !accountBusy,hasDeployment else{return}
        let candidate=draft;accountFocus=nil;accountError=nil;validating=true
        Task{
            defer{validating=false}
            do{populate(try await model.validateDeployment(candidate))}
            catch{accountError=error.localizedDescription}
        }
    }
    private func signIn(){
        let address=email.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !accountBusy,hasDeployment,!address.isEmpty,!password.isEmpty else{return}
        let candidate=draft,secret=password
        accountFocus=nil;accountError=nil;signing=true
        Task{
            defer{signing=false}
            do{try await model.signIn(candidate,email:address,password:secret);password="";dismiss()}
            catch{accountError=error.localizedDescription}
        }
    }
    private func populate(_ c:Deployment){supabase=c.supabaseUrl;key=c.supabaseKey;worker=c.workerUrl;owner=c.ownerId}
}
