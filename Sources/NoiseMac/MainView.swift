import SwiftUI
import Combine
import NoiseCore

@MainActor
struct MainView: View,Equatable {
    let model:AppModel
    nonisolated let identity:ObjectIdentifier
    @State private var layoutRevision=0
    @State private var showingExpanded:Bool
    @State private var showingLyrics:Bool
    init(model:AppModel){
        self.model=model;identity=ObjectIdentifier(model)
        _showingExpanded=State(initialValue:model.expandedPlayer)
        _showingLyrics=State(initialValue:model.lyricsSidebar)
    }
    nonisolated static func ==(lhs:Self,rhs:Self)->Bool{lhs.identity==rhs.identity}
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    @State private var paletteTrack:String?
    @State private var playlistName = ""
    @State private var editingPlaylist: String?
    @State private var playlistEditor = false
    @State private var reorderPlaylist:Playlist?
    @State private var addToPlaylist:Playlist?
    @State private var albumMaintenance:AlbumMaintenanceTarget?
    @State private var artistMaintenance:ArtistMaintenanceTarget?
    // @AppStorage("noiseLegacyPlaylistDesign") private var legacyPlaylist=false // appearance unified
    @State private var deleteID: String?
    @State private var showDelete = false
    @State private var searchFilter = "Todo"
    @State private var searchLimit=SearchWindow.initial
    @StateObject private var globalSearch=GlobalCatalogController()
    @State private var directScope:String?
    @State private var requestedGlobal:GlobalQuery?
    private var globalDirect:Bool{model.globalCatalogScope != nil && model.globalCatalogScope==directScope}
    private var globalQuery:GlobalQuery?{
        let term=model.search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let scope=model.globalCatalogScope,!term.isEmpty else{return nil}
        let key=GlobalQuery(scope:scope,term:term)
        return globalDirect || requestedGlobal==key ? key:nil
    }
    @FocusState private var searchFocused: Bool
    private var colors: NoiseColors { NoiseColors(model: model, scheme: scheme) }

    var body: some View {
        let _=layoutRevision
        presentedContent
        .confirmationDialog("¿Eliminar esta playlist?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Eliminar", role: .destructive) {
                if let id = deleteID { model.edit(LibraryOperation(.deletePlaylist, target: id)); model.navigate(.library, topLevel: true) }
            }
        } message: { Text("Se eliminará de tu biblioteca y, si iniciaste sesión, de los demás dispositivos sincronizados.") }
        .onReceive(model.layoutChanges){_ in if !showingExpanded{layoutRevision+=1}}
        .onReceive(model.navigationChanges){_ in if !showingExpanded{layoutRevision+=1}}
        .onChange(of: model.route) { _, value in if value == .search { searchFocused = true } }
        .onChange(of:model.globalCatalogIdentity){_,value in if directScope != value{directScope=nil};requestedGlobal=nil;globalSearch.clear()}
        .onChange(of:model.globalCatalogScope){_,value in if value==nil{globalSearch.clear()}}
    }

    private var presentedContent:some View{
        lifecycleContent
        .sheet(item:Binding(get:{model.shareTarget},set:{model.shareTarget=$0})){target in MusicSharePanel(model:model,target:target)}
        .sheet(item:Binding(get:{model.bookmarkTrack},set:{model.bookmarkTrack=$0})){song in BookmarkEditor(model:model,song:song).id(song.id)}
        .sheet(item:$reorderPlaylist){playlist in PlaylistOrderEditor(model:model,playlist:playlist)}
        .sheet(item:$addToPlaylist){playlist in PlaylistTrackPicker(model:model,playlist:playlist)}
        .sheet(item:$albumMaintenance){target in AlbumMaintenancePanel(model:model,target:target)}
        .sheet(item:$artistMaintenance){target in ArtistMaintenancePanel(model:model,target:target)}
        .sheet(isPresented:$playlistEditor){playlistEditorContent}
    }

    private var lifecycleContent:some View{
        mountedContent
        .onReceive(model.$expandedPlayer.removeDuplicates().receive(on:RunLoop.main)){expanded in
            guard showingExpanded != expanded else{return}
            // No animated transition across two full-window layout trees.
            var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
            withTransaction(transaction){showingExpanded=expanded}
        }
        .onReceive(model.$lyricsSidebar.removeDuplicates().receive(on:RunLoop.main)){open in
            guard showingLyrics != open else{return}
            var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
            withTransaction(transaction){showingLyrics=open}
        }
        .onReceive(model.player.$track.map{$0?.id}.removeDuplicates()){id in
            paletteTrack=id
        }
        .task(id:[paletteTrack ?? "",model.paletteID,model.account?.id ?? "",String(model.isOffline),String(visualsActive),String(showingExpanded)].joined(separator:"|")){
            guard visualsActive,!showingExpanded else{return}
            await model.updateCoverColors(model.player.track)
        }
        .foregroundStyle(colors.text)
    }

    @ViewBuilder private var mountedContent:some View{
        // Mutually exclusive trees. The native expanded view never mounts
        // concurrently with the browsing hierarchy.
        if showingExpanded {
            FullPlayer(model:model,player:model.player).padding(.top,28).background(colors.background)
        }else{
            desktopContent
        }
    }

    private var desktopContent:some View{
        HStack(spacing:0){
            sidebar
            Rectangle().fill(colors.line).frame(width:1)
            VStack(spacing:10){
                DesktopPlayerBar(model:model,player:model.player,colors:colors)
                if model.share.party != nil{PartyRibbon(model:model,share:model.share)}
                HStack(spacing:10){
                    desktopPage.frame(maxWidth:.infinity,maxHeight:.infinity)
                    if showingLyrics{
                        DesktopLyricsSidebar(model:model,player:model.player,colors:colors)
                            .frame(width:268)
                            .clipShape(RoundedRectangle(cornerRadius:14,style:.continuous))
                            .desktopGlassCard(radius:14,strength:0.055)
                            .transition(.identity)
                    }
                }.animation(nil,value:showingLyrics)
            }.padding(.horizontal,10).padding(.vertical,10)
        }
        .background{DesktopGlassBackdrop()}
        .overlay(alignment:.topTrailing){PreviewToast(preview:model.preview).padding(.top,90).padding(.trailing,18)}
        .overlayPreferenceValue(ActivityCloudAnchor.self){anchor in
            if !model.settings{ActivityAttentionOverlay(model:model,telegram:model.telegram,anchor:anchor)}
        }
        .overlay(alignment:.bottom){StatusBanner(model:model)}
    }

    @ViewBuilder private var desktopPage:some View{
        if model.route == .queue{
            QueueView(model:model,player:model.player)
        }else if case .chat(let peer,let name)=model.route{
            ChatPageView(model:model,peer:peer,name:name).id(peer)
                .padding(.horizontal,30).padding(.bottom,14)
        }else{
            ScrollView{
                VStack(alignment:.leading,spacing:14){page}
                    .frame(maxWidth:1160,alignment:.leading)
                    .padding(.horizontal,12).padding(.top,4).padding(.bottom,20)
                    .frame(maxWidth:.infinity,alignment:.center)
            }.defaultScrollAnchor(.top)
             .id(model.route)
             .overlay(alignment:.trailing){
                 if model.route == .home,model.account != nil,!model.isOffline,visualsActive,!model.expandedPlayer{
                     FriendEdgeRail(model:model,activity:model.friendActivity)
                 }
             }
             // Never animate destruction of entire scroll/layout trees.
             .transition(.identity)
        }
    }

    private var playlistEditorContent:some View{
            VStack(alignment: .leading, spacing: 17) {
                Text(editingPlaylist == nil ? "Nueva playlist" : "Editar playlist").font(.title2.bold())
                TextField("Nombre", text: $playlistName).textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancelar") { playlistEditor = false }.keyboardShortcut(.cancelAction)
                    Button("Guardar") {
                        if let id = editingPlaylist { model.edit(LibraryOperation(.renamePlaylist, target: id, text: String(playlistName.prefix(120)))) }
                        else { model.createPlaylist(playlistName) }
                        playlistEditor = false
                    }.buttonStyle(.borderedProminent).disabled(playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 390)
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                NoiseMark().frame(width: 22, height: 22).foregroundStyle(colors.accent)
                Text("Nøise").font(.system(size: 22, weight: .heavy)).tracking(-0.8)
                Spacer(minLength:0)
                IconButton(symbol:"chevron.left",label:"Atrás"){model.back()}.disabled(!model.canBack)
            }.padding(.horizontal, 6).padding(.top, 34).padding(.bottom, 8)
            HStack(spacing:7){
                Image(systemName:"magnifyingglass").foregroundStyle(colors.muted)
                TextField(globalDirect ? "Buscar en "+model.providerName:"Buscar música",text:Binding(get:{model.search},set:{model.search=$0})).textFieldStyle(.plain).focused($searchFocused)
                    .onChange(of:model.search){_,value in if value.count>150{model.search=String(value.prefix(150));return};searchLimit=SearchWindow.initial;requestedGlobal=nil;if model.route != .search,!value.isEmpty{model.navigate(.search,topLevel:true)};if !value.isEmpty{model.rememberSearch(value,debounced:true)}}
                    .onSubmit{model.rememberSearch(model.search);model.navigate(.search,topLevel:true)}
                if !model.search.isEmpty{Button{model.rememberSearch(model.search);model.search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).foregroundStyle(colors.muted)}
                if model.globalCatalogScope != nil{
                    Button{
                        directScope=globalDirect ? nil:model.globalCatalogScope
                        requestedGlobal=nil;searchFilter="Todo";globalSearch.clear()
                        model.navigate(.search,topLevel:true)
                    }label:{Image(systemName:"globe").foregroundStyle(globalDirect ? colors.accent:colors.muted)}
                        .buttonStyle(.plain).help(globalDirect ? "Volver a buscar en biblioteca":"Búsqueda global directa en "+model.providerName)
                }
            }.font(.system(size:12)).padding(8).desktopGlassCard(radius:7,strength:0.07)
            .onTapGesture{searchFocused=true;model.navigate(.search,topLevel:true)}
            Spacer().frame(height:6)
            nav(.home, icon: "house", title: "Inicio")
            nav(.library, icon: "square.stack", title: "Biblioteca")
            nav(.friends, icon: "person.2", title: "Amigos")
            nav(.wrapped,icon:"chart.bar.xaxis",title:"Estadísticas")
            Divider().padding(.vertical,5)
            HStack {
                smallLabel("TU COLECCIÓN")
                Spacer()
                IconButton(symbol: "plus", label: "Nueva playlist") { openPlaylistEditor(nil) }
            }.padding(.top, 2)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(model.playlists) { p in
                        playlistNav(p)
                    }
                    if !model.isOffline{ForEach(model.linked){p in nav(.personPlaylist(p.ownerID,p.playlistID),icon:"link",title:p.name)}}
                }
            }
            Divider()
            HStack(spacing: 7) {
                Circle().fill(model.online ? Color.green : colors.muted).frame(width: 7, height: 7)
                Text(model.syncStatus).font(.system(size: 11)).lineLimit(1).foregroundStyle(colors.muted)
                Spacer(minLength: 0)
                IconButton(symbol: "arrow.clockwise", label: "Sincronizar") { model.refresh() }.disabled(model.account == nil || model.busy || model.isOffline)
            }.padding(.horizontal, 9)
        }.padding(.horizontal, 10).padding(.bottom, 8).frame(width: 188).background(reduceTransparency ? Color(hex:0x24262b):Color.black.opacity(0.20))
    }
    private func playlistNav(_ playlist:Playlist)->some View{
        let route=Route.playlist(playlist.id)
        return Button{model.navigate(route,topLevel:true)}label:{
            HStack(spacing:9){
                CollectionCover(model:model,tracks:model.playlistTiles(playlist),cover:playlist.cover,radius:5)
                    .frame(width:27,height:27)
                Text(playlist.name).font(.system(size:12,weight:.medium)).lineLimit(1)
                Spacer(minLength:0)
                if playlist.pinned{Image(systemName:"pin.fill").font(.caption2)}
            }.padding(.horizontal,8).frame(height:34).contentShape(Rectangle())
                .foregroundStyle(model.route==route ? colors.text:colors.muted)
                .modifier(FocusedNavSurface(selected:model.route==route,tint:colors.accent,selection:colors.selected))
        }.buttonStyle(.plain)
    }
    private func smallLabel(_ label: String) -> some View {
        Text(label).font(.system(size: 10, weight: .bold)).tracking(1.05).foregroundStyle(colors.muted).padding(.horizontal, 10)
    }
    private func nav(_ route: Route, icon: String, title: String) -> some View {
        Button { model.navigate(route, topLevel: true) } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 21)
                Text(LocalizedStringKey(title)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 8).frame(height: 33).contentShape(Rectangle())
                .foregroundStyle(model.route == route ? colors.accent : colors.muted)
                .modifier(FocusedNavSurface(selected:model.route==route,tint:colors.accent,selection:colors.selected))
        }.buttonStyle(.plain)
            .animation(reduceMotion ? nil:.easeOut(duration:0.16),value:model.route == route)
    }
    @ViewBuilder private var page: some View {
        switch model.route {
        case .telegram: TelegramStoreView(model:model,service:model.telegram)
        case .catalogManagement: CatalogManagementView(model:model)
        case .imports: NativeImportView(model:model,service:model.importer)
        case .home: home
        case .albums:
            heading("Álbumes","\(model.searchCollections(.album).count) álbumes")
            SearchCollectionGrid(model:model,rows:model.searchCollections(.album),libraryStyle:true)
        case .artists:
            heading("Artistas","\(model.searchCollections(.artist).count) artistas")
            SearchCollectionGrid(model:model,rows:model.searchCollections(.artist),libraryStyle:true)
        case .recent:
            heading("Recientes")
            TrackList(model:model,tracks:model.recents.filter { !model.isOffline || $0.isLocal || model.availableLocally($0.id) })
        case .songs:
            MusicLibraryPage(model:model,revision:layoutRevision)
        case .search: searchPage
        case .library: libraryPage
        case .bookmarks: BookmarkPage(model:model)
        case .favorites: heading("Favoritas", "\(model.favorites.count) canciones"); collectionActions(model.favorites); TrackList(model: model, tracks: model.favorites)
        case .downloads: DownloadsCenterView(model:model,rows:model.downloaded)
        case .storage: storagePage
        case .album(let key):
            let rows = model.album(key)
            compactCollectionHeader(rows.first?.albumLabel ?? "Álbum",subtitle:rows.first?.albumArtist ?? rows.first?.artistLabel ?? "",rows:rows,artistName:nil){
                if model.account?.id.lowercased()==model.config?.ownerId,model.account != nil,!model.isOffline,!rows.isEmpty,rows.allSatisfy({!$0.isLocal}){
                    HStack(spacing:10){
                        Button{albumMaintenance=AlbumMaintenanceTarget(id:key,rows:rows)}label:{Label("Editar álbum",systemImage:"photo")}
                        Button{albumMaintenance=AlbumMaintenanceTarget(id:key,rows:rows,order:true)}label:{Label("Orden",systemImage:"arrow.clockwise")}
                    }.buttonStyle(DesktopPillButtonStyle()).disabled(model.catalogMutation)
                }
            }
            if !rows.isEmpty{NoiseDataPanel(model:model,subject:.init(kind:.album,id:key,tracks:rows))}
            TrackList(model: model, tracks: rows, numbered: true)
            if let first=rows.first{
                let owner=first.albumArtist ?? first.artist
                let related=ArtistLibrary.groups(model.tracks.filter{($0.albumArtist ?? $0.artist).folded==owner.folded && $0.albumKey != key})
                if !related.isEmpty{SectionTitle(title:"Otros álbumes de "+owner);artistAlbumCards(related)}
            }
        case .artist(let key):
            let rows = model.artist(key)
            let artistName=model.artistName(key,rows:rows)
            compactCollectionHeader(artistName,subtitle:"",rows:rows,artistName:artistName){
                if model.account?.id.lowercased()==model.config?.ownerId,model.account != nil,!model.isOffline{
                    Button{artistMaintenance=ArtistMaintenanceTarget(name:artistName)}label:{Label("Cambiar foto",systemImage:"photo")}
                        .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(colors.muted)
                }
            }
            if !rows.isEmpty{NoiseDataPanel(model:model,subject:.init(kind:.artist,id:key,tracks:rows))}
            let highlights=model.artistHighlights(rows)
            if !highlights.shown.isEmpty{SectionTitle(title:highlights.title);TrackList(model:model,tracks:highlights.shown,playbackContext:rows)}
            if rows.count>5{Button("Mostrar más"){model.navigate(.artistTracks(key))}.buttonStyle(.bordered)}
            let albums=ArtistLibrary.split(rows,artist:key)
            ArtistDiscographyView(model:model,artist:artistName,local:albums.own,scope:model.globalCatalogScope)
            if !albums.appears.isEmpty{SectionTitle(title:"También aparece en");artistAlbumCards(albums.appears)}
        case .artistTracks(let key):
            let rows=model.artist(key)
            heading("Todas las canciones",model.artistName(key,rows:rows)+" · \(rows.count) canciones")
            ForEach(ArtistLibrary.groups(rows)){group in
                Button{model.navigate(.album(group.id))}label:{
                    HStack{SongArt(model:model,track:group.tracks.first).frame(width:48);Text(group.title).font(.headline);Spacer();if group.year>0{Text(String(group.year)).foregroundStyle(.secondary)};Image(systemName:"chevron.right")}
                }.buttonStyle(.plain)
                TrackList(model:model,tracks:group.tracks,numbered:true,playbackContext:rows)
            }
        case .playlist(let id):
            if let playlist = model.playlist(id) {
                let rows = model.items(playlist)
                detailHeader(playlist.name, subtitle: (playlist.isPublic ? "Pública" : "Privada"), rows: rows,personalCover:playlist.cover,playlist:true)
                    .overlay(alignment:.topTrailing){ Menu {
                        Button("Editar nombre") { openPlaylistEditor(playlist) }
                        Button("Reordenar canciones"){reorderPlaylist=playlist}.disabled(playlist.trackIDs.count<2)
                        Menu("Subir portada"){
                            Button("Seleccionar archivo"){model.choosePlaylistCover(playlist)}
                            Button("Eliminar portada",role:.destructive){model.edit(LibraryOperation(.playlistCover,target:playlist.id))}.disabled(playlist.cover == nil)
                        }.disabled(model.playlistCoverBusy.contains(playlist.id))
                        if model.account != nil{Button("Compartir playlist"){model.sharePlaylist(playlist)}}
                        Button(playlist.pinned ? "Desfijar playlist" : "Fijar playlist") { model.edit(LibraryOperation(.pin, target: playlist.id, flag: !playlist.pinned)) }
                        Button(playlist.isPublic ? "Hacer privada" : "Hacer pública") { model.edit(LibraryOperation(.visibility, target: id, flag: !playlist.isPublic)) }
                        Button("Eliminar", role: .destructive) { deleteID = id; showDelete = true }
                    } label: { Image(systemName: "ellipsis.circle").font(.title2) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(12)
                }
                HStack {
                    Button {
                        model.edit(LibraryOperation(.mixEnabled,target:id,flag:!playlist.mixEnabled))
                    } label: { Label(playlist.mixEnabled ? "Mezclas activadas":"Mezclas",systemImage: "record.circle").foregroundStyle(playlist.mixEnabled ? model.color : .secondary) }
                        .buttonStyle(.bordered)
                    Button{addToPlaylist=playlist}label:{Label("Agregar canciones",systemImage:"plus")}.buttonStyle(.bordered).disabled(playlist.trackIDs.count>=999)
                    Button{reorderPlaylist=playlist}label:{Label("Reordenar",systemImage:"line.3.horizontal")}.buttonStyle(.bordered).disabled(playlist.trackIDs.count<2)
                    Spacer()
                }
                if model.account != nil{
                    Toggle(isOn:Binding(get:{model.automaticDownloads.rules.contains("playlist:"+id)},set:{model.setPlaylistAutomatic(id,enabled:$0)})){
                        VStack(alignment:.leading,spacing:4){
                            Text("Descarga automática").font(.headline)
                            Text("Guarda nuevas canciones al agregarlas.").font(.caption).foregroundStyle(colors.muted)
                        }
                    }.toggleStyle(.switch).padding(.vertical,6)
                }
                if playlist.trackIDs.count>rows.count{Text("\(playlist.trackIDs.count-rows.count) canciones no disponibles").font(.caption).foregroundStyle(colors.muted)}
                if playlist.mixEnabled {MixTrackList(model:model,playlist:playlist,rows:rows)}
                else{TrackList(model: model, tracks: rows, playlistID: id)}
            } else { EmptyMessage(icon: "music.note.list", title: "Playlist no disponible", detail: "Es posible que haya sido eliminada en otro dispositivo.") }
        case .queue: EmptyView() // Queue owns its native scroll view above.
        case .friends: FriendsPage(model: model)
        case .messages: MessagesPage(model:model)
        case .notifications: SocialNotificationPage(model:model,activity:model.friendActivity,share:model.share)
        case .dj: DJView(model:model,player:model.player)
        case .store: StoreView(model:model,preview:model.preview)
        case .storeCollection(let item):StoreView(model:model,preview:model.preview,initialSelection:item).id(item.kind.rawValue+item.id)
        case .approvals: ApprovalView(model:model)
        case .users: ManagedUsersView(model:model)
        case .person(let uid): PublicProfileView(model:model,owner:uid).id(uid)
        case .personPlaylist(let uid,let id): PublicProfileView(model:model,owner:uid,playlistID:id).id(uid+"|"+id)
        case .capsule(let month): CapsuleView(model:model,month:month)
        case .selection(let name): SearchSelectionPage(model:model,name:name).id(name)
        case .genres:
            heading("Géneros");GenreCardsView(model:model,genres:model.searchCollections(.genre),limit:nil)
        case .genre(let key):
            if let group=model.searchCollections(.genre).first(where:{$0.key==key}){
                heading(group.label,"\(group.tracks.count) canciones")
                collectionActions(group.tracks);TrackList(model:model,tracks:group.tracks)
            }else{EmptyMessage(icon:"music.note",title:"Género no disponible",detail:"No hay canciones disponibles.")}
        case .wrapped: ListeningStatsView(model:model)
        case .session(let id): ListeningSessionView(model:model,id:id)
        case .chat(let peer, let name): ChatPageView(model: model, peer: peer, name: name).id(peer)
        }
    }
    private func heading(_ title: String, _ subtitle: String = "") -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 31, weight: .bold)).tracking(-0.8)
            if !subtitle.isEmpty { Text(subtitle).font(.system(size: 13)).foregroundStyle(colors.muted) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var home: some View {
        heading("Inicio")
        ReleaseStrip()
        AnnualHighlight(model:model)
        MonthlyHighlight(model:model)
        if model.tracks.isEmpty {
            VStack(spacing: 11) {
                NoiseMark().frame(width: 76, height: 67).foregroundStyle(colors.accent)
                Text("Tu música, tu mundo.").font(.title.bold())
                Text(model.account != nil ? "Actualiza el catálogo o abre tu biblioteca." : "Inicia sesión o elige tu música local.").foregroundStyle(colors.muted)
                HStack {
                    if model.account == nil {
                        Button("Iniciar sesión") { model.settings = true }.buttonStyle(.borderedProminent)
                        Button("Almacenamiento") { model.navigate(.storage) }.buttonStyle(.bordered)
                    } else { Button("Actualizar catálogo") { model.refresh() }.buttonStyle(.borderedProminent) }
                }.controlSize(.large)
            }.frame(maxWidth: .infinity).padding(45).background(colors.panel, in: RoundedRectangle(cornerRadius: 20))
        } else {
            if model.isOffline {
                Label("Sin conexión · Tu música local está disponible",systemImage:"wifi.slash").foregroundStyle(colors.muted)
            }
            if model.homeLayout.visible.isEmpty {
                Button("Restablecer Inicio") { model.homeLayout = HomeLayout() }
            }
            ForEach(model.homeLayout.visible,id: \.self) { module in
                homeModule(module)
            }
        }
    }
    @ViewBuilder private func homeModule(_ module:String) -> some View {
        switch module {
        case "recommendations":
            HomeHero(model:model,player:model.player,colors:colors,activity:model.friendActivity)
        case "moments":
            MomentsLaunchCard(model:model,player:model.player)
        case "discovery":
            HStack(spacing:14) {
                FlowLaunchCard(model:model,player:model.player)
                Button { model.navigate(.dj) } label: {
                    VStack(spacing:6) {
                        Label("Nøise DJ",systemImage:"waveform").font(.title3.bold())
                        Text(model.isOffline ? "Sesión local" : "Elige con IA").font(.callout)
                    }.frame(minWidth:144,minHeight:92).background(colors.accent.opacity(0.14),in:RoundedRectangle(cornerRadius:15))
                }.buttonStyle(.plain)
            }
        case "recent":
            let cards = model.recentCards
            if !cards.isEmpty {
                Button { model.navigate(.recent) } label: { SectionTitle(title:"Recientes  ›") }.buttonStyle(.plain)
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(alignment:.top,spacing:13){
                        ForEach(cards){card in
                            CoverCard(model:model,song:card.track,title:card.title,subtitle:card.subtitle,personalCover:card.kind == .playlist ? model.playlist(String(card.id.dropFirst(9)))?.cover:nil,collection:card.kind == .playlist ? model.playlist(String(card.id.dropFirst(9))).map{model.items($0)}:nil){
                                switch card.kind{
                                case .song:model.play(card.track,in:[card.track])
                                case .album:model.navigate(.album(String(card.id.dropFirst(6))))
                                case .playlist:model.navigate(.playlist(String(card.id.dropFirst(9))))
                                }
                            }
                        }
                    }
                }
            }
        case "added":
            Button { model.navigate(.songs) } label: { SectionTitle(title:"Añadido recientemente  ›") }.buttonStyle(.plain)
            songCards(Array(model.searchableTracks.prefix(10)))
        case "playlists":
            if !model.playlists.isEmpty {
                SectionTitle(title:"Tus playlists")
                playlistCards(Array(model.playlists.prefix(4)))
            }
        case "library":
            SectionTitle(title:"Tu biblioteca")
            HStack {
                Button("Favoritas"){model.navigate(.favorites)}
                Button("Descargas"){model.navigate(.downloads)}
                Button("Álbumes"){model.navigate(.albums)}
                Button("Artistas"){model.navigate(.artists)}
            }.buttonStyle(.bordered).controlSize(.large)
        default: EmptyView()
        }
    }
    private func songCards(_ rows: [Track]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 13) {
                ForEach(rows) { song in CoverCard(model: model, song: song, title: song.title, subtitle: song.artistLabel) { model.play(song, in: [song]) } }
            }
        }
    }
    private func playlistCards(_ rows: [Playlist]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 13) {
                ForEach(rows) { p in CoverCard(model: model, song: model.items(p).first, title: p.name, subtitle: "\(p.trackIDs.count) canciones",personalCover:p.cover,collection:model.items(p)) { model.navigate(.playlist(p.id)) } }
            }
        }
    }
    private func albumGroups(_ rows: [Track]) -> [Track] {
        var seen = Set<String>()
        return rows.filter { seen.insert($0.albumKey).inserted }
    }
    private func albumCards(_ albums: [Track]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], alignment: .leading, spacing: 18) {
            ForEach(albums) { t in CoverCard(model: model, song: t, title: t.albumLabel, subtitle: t.albumArtist ?? t.artistLabel) { model.navigate(.album(t.albumKey)) } }
        }
    }
    private func artistAlbumCards(_ groups:[ArtistAlbumGroup])->some View{
        LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:14)],alignment:.leading,spacing:18){
            ForEach(groups){g in
                CoverCard(model:model,song:g.tracks.first,title:g.title,subtitle:(g.year>0 ? String(g.year)+" · ":"")+String(g.tracks.count)+" canciones"){model.navigate(.album(g.id))}
            }
        }
    }
    @ViewBuilder private var searchPage: some View {
        heading("Buscar")
        if MusicSearchQuery.normalize(model.search).isEmpty{
            HStack{
                SectionTitle(title:"Búsquedas recientes")
                if !model.searchHistory.terms.isEmpty{Button("Limpiar"){model.removeSearch()}.buttonStyle(.plain).foregroundStyle(colors.accent)}
            }
            if model.searchHistory.terms.isEmpty{Text("Tus búsquedas aparecerán aquí.").foregroundStyle(colors.muted)}
            ForEach(Array(model.searchHistory.terms.prefix(5)),id:\.self){term in
                HStack{
                    Button{searchFilter="Todo";model.search=term;model.rememberSearch(term)}label:{Label(term,systemImage:"clock").frame(maxWidth:.infinity,alignment:.leading)}.buttonStyle(.plain)
                    IconButton(symbol:"xmark",label:"Quitar búsqueda"){model.removeSearch(term)}
                }.padding(7)
            }
            SearchOverviewCollections(model:model)
        }else{
        HStack(spacing: 7) {
            ForEach(["Todo","Canciones","Artistas","Álbumes","Géneros","Playlists"], id: \.self) { filter in
                Button { searchFilter = filter;searchLimit=SearchWindow.initial } label: { Text(filter).font(.system(size: 13, weight: .medium)).padding(.horizontal, 13).padding(.vertical, 8).background(searchFilter == filter ? colors.selected : colors.soft, in: Capsule()) }
                    .buttonStyle(.plain).foregroundStyle(searchFilter == filter ? colors.accent : colors.muted)
            }
        }
        if let key=globalQuery{
            GlobalSearchResults(model:model,state:globalSearch,preview:model.preview,query:key,filter:searchFilter,direct:globalDirect,close:{requestedGlobal=nil})
        }else{
            SearchResultsPage(model:model,filter:searchFilter,limit:$searchLimit,onGlobal:{
                guard let scope=model.globalCatalogScope else{return}
                searchFilter="Todo";searchLimit=SearchWindow.initial;requestedGlobal=GlobalQuery(scope:scope,term:model.search.trimmingCharacters(in:.whitespacesAndNewlines));model.rememberSearch(model.search);searchFocused=false
            })
        }
        }
    }
    private var libraryPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            heading("Biblioteca", "Tu espacio musical")
            if model.account != nil{SessionStrip(model:model)}
            Button { model.navigate(.favorites) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Image(systemName: "heart.fill").font(.title2)
                        Text("Favoritas").font(.title2.bold())
                        Text("\(model.favorites.count) canciones · Tu selección personal").font(.subheadline).lineLimit(1)
                    }
                    Spacer()
                    HStack(spacing: 4) { ForEach(Array(model.favorites.prefix(3))) { song in SongArt(model: model, track: song).frame(width: 61) } }
                    Image(systemName: "chevron.right")
                }.padding(21).frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [colors.selected, colors.soft], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
            }.buttonStyle(.plain)
            HStack {
                shortcut("Descargadas", "\(model.downloaded.count) canciones", "arrow.down.circle", .downloads)
                shortcut("Marcadores", "\(model.bookmarks.count) momentos", "bookmark", .bookmarks)
                if model.account == nil { shortcut("Almacenamiento", model.folderName.isEmpty ? "Elegir carpeta" : model.folderName, "externaldrive", .storage) }
            }
            HStack {
                SectionTitle(title: "Tus playlists")
                Text("\(model.playlists.filter { $0.pinned }.count)/4 fijadas").font(.caption).foregroundStyle(colors.muted)
                IconButton(symbol: "plus.circle.fill", label: "Nueva playlist", color: colors.accent, size: 23) { openPlaylistEditor(nil) }
                if model.account != nil{IconButton(symbol:"link",label:"Abrir código de playlist",color:colors.accent){model.shareTarget = .resolve}}
            }
            if model.playlists.isEmpty {
                EmptyMessage(icon: "music.note.list", title: "Tu primera playlist", detail: "Organiza tu música favorita.")
            } else {
                LibraryPinTip()
                ForEach(model.playlists) { playlist in
                    HStack {
                        Button { model.navigate(.playlist(playlist.id)) } label: {
                            HStack(spacing: 12) {
                                CollectionCover(model:model,tracks:model.items(playlist),cover:playlist.cover).frame(width: 52)
                                VStack(alignment: .leading, spacing: 4) { Text(playlist.name).font(.headline); Text("\(playlist.trackIDs.count) canciones").font(.caption).foregroundStyle(colors.muted) }
                                Spacer()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Menu {
                            Button("Editar nombre") { openPlaylistEditor(playlist) }
                        Button("Reordenar canciones"){reorderPlaylist=playlist}.disabled(playlist.trackIDs.count<2)
                            if model.account != nil{
                                Menu("Portada"){
                                    Button("Seleccionar archivo"){model.choosePlaylistCover(playlist)}
                                    Button("Eliminar portada",role:.destructive){model.edit(LibraryOperation(.playlistCover,target:playlist.id))}.disabled(playlist.cover==nil)
                                }.disabled(model.playlistCoverBusy.contains(playlist.id))
                            }
                        if model.account != nil{Button("Compartir playlist"){model.sharePlaylist(playlist)}}
                            Button(playlist.pinned ? "Desfijar playlist" : "Fijar playlist") { model.edit(LibraryOperation(.pin, target: playlist.id, flag: !playlist.pinned)) }
                            Button(playlist.isPublic ? "Hacer privada" : "Hacer pública") { model.edit(LibraryOperation(.visibility, target: playlist.id, flag: !playlist.isPublic)) }
                            Button("Eliminar", role: .destructive) { deleteID = playlist.id; showDelete = true }
                        } label: { Image(systemName: "ellipsis").frame(width: 26) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }.padding(8).background(colors.panel, in: RoundedRectangle(cornerRadius: 11))
                }
            }
            if !model.isOffline,!model.linked.isEmpty{
                SectionTitle(title:"Playlists guardadas")
                ForEach(model.linked){p in PublicPlaylistRow(model:model,summary:p)}
            }
        }.task(id:model.account?.id){await model.refreshLinked()}
    }
    private func shortcut(_ title: String, _ subtitle: String, _ icon: String, _ route: Route) -> some View {
        Button { model.navigate(route) } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.title3).foregroundStyle(colors.accent)
                VStack(alignment: .leading, spacing: 4) { Text(title).font(.headline); if !subtitle.isEmpty{Text(subtitle).font(.caption).foregroundStyle(colors.muted)} }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(colors.muted)
            }.padding(16).background(colors.panel, in: RoundedRectangle(cornerRadius: 13))
        }.buttonStyle(.plain)
    }
    private var storagePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("Almacenamiento", "Música de este dispositivo")
            VStack(alignment: .leading, spacing: 10) {
                Text(model.folderName.isEmpty ? "Tu música local" : model.folderName).font(.title2.bold())
                Text("Los audios se leen directamente desde tu carpeta. No se suben ni se copian.").foregroundStyle(colors.muted)
                HStack {
                    Button(model.folderName.isEmpty ? "Elegir carpeta" : "Cambiar carpeta") { model.chooseFolder() }.buttonStyle(.borderedProminent)
                    if !model.folderName.isEmpty { Button("Actualizar"){model.rescanFolder()}.disabled(model.scanningFolder); Button("Desvincular") { model.clearFolder() }.buttonStyle(.bordered) }
                    if model.scanningFolder { ProgressView().controlSize(.small) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(22).background(colors.panel, in: RoundedRectangle(cornerRadius: 16))
            collectionActions(model.local); TrackList(model: model, tracks: model.local)
        }
    }
    private func backPill()->some View{
        Button{model.back()}label:{Label("Volver",systemImage:"chevron.left")}
            .buttonStyle(DesktopPillButtonStyle()).disabled(!model.canBack)
    }
    private func compactCollectionHeader<Maintenance:View>(_ title:String,subtitle:String,rows:[Track],artistName:String?,@ViewBuilder maintenance:()->Maintenance)->some View{
        let size:CGFloat=artistName == nil ? 128:164
        return VStack(alignment:.leading,spacing:11){
            if model.canBack{backPill()}
            HStack(alignment:.center,spacing:17){
                Group{
                    if let artistName{ArtistPortrait(model:model,name:artistName,fallback:rows.first,radius:11,profile:true)}
                    else{MotionCover(model:model,track:rows.first,radius:10,visible:!model.expandedPlayer)}
                }.frame(width:size,height:size)
                VStack(alignment:.leading,spacing:6){
                    Text(LocalizedStringKey(artistName == nil ? "ÁLBUM":"ARTISTA")).font(.system(size:10,weight:.semibold)).tracking(1.1).foregroundStyle(colors.muted)
                    Text(title).font(.system(size:artistName == nil ? 28:32,weight:.bold)).tracking(-0.7).lineLimit(2).minimumScaleFactor(0.75)
                    if artistName == nil,!subtitle.isEmpty,let first=rows.first{
                        Button{model.navigate(.artist((first.albumArtist ?? first.artist).folded))}label:{Label(subtitle,systemImage:"chevron.right")}
                            .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(colors.muted).lineLimit(1)
                    }
                    Text(collectionMetadata(rows,album:artistName == nil)).font(.caption).foregroundStyle(colors.muted).lineLimit(2)
                    ViewThatFits(in:.horizontal){
                        HStack(spacing:5){collectionActions(rows,compact:false);maintenance()}.fixedSize(horizontal:true,vertical:false)
                        VStack(alignment:.leading,spacing:5){collectionActions(rows,compact:true);maintenance()}
                    }.padding(.top,3)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(15)
                .desktopGlassCard(radius:13,strength:0.075)
        }
    }
    private func detailHeader(_ title:String,subtitle:String,rows:[Track],personalCover:String?=nil,playlist:Bool=false)->some View{
        let metadata=collectionMetadata(rows,album:false)
        let ownerAction:(()->Void)?=model.account.map{user in {model.navigate(.person(user.id))}}
        let ownerName=model.socialDirectory?.profile.name ?? subtitle
        return VStack(alignment:.leading,spacing:11){
            if model.canBack{backPill()}
            HStack(alignment:.center,spacing:17){
                CollectionCover(model:model,tracks:rows,cover:personalCover,radius:11).frame(width:144,height:144)
                VStack(alignment:.leading,spacing:6){
                    Text("PLAYLIST").font(.system(size:10,weight:.semibold)).tracking(1.1).foregroundStyle(colors.muted)
                    Text(title).font(.system(size:29,weight:.bold)).lineLimit(2)
                    if let ownerAction{Button(ownerName,action:ownerAction).buttonStyle(.plain).font(.caption).foregroundStyle(colors.muted)}
                    else if !subtitle.isEmpty{Text(subtitle).font(.caption).foregroundStyle(colors.muted)}
                    Text(metadata).font(.caption).foregroundStyle(colors.muted)
                    collectionActions(rows,compact:showingLyrics).padding(.top,3)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
                .desktopGlassCard(radius:13,strength:0.075)
        }
    }
    private func collectionMetadata(_ rows:[Track],album:Bool)->String{
        var fields=["\(rows.count) canciones",durationLabel(rows.reduce(0){$0+$1.duration})]
        if album,let first=rows.first{
            if let year=first.year,year>0{fields.append(String(year))}
            if let genre=first.genres?.first,!genre.isEmpty{fields.append(genre)}
        }
        return fields.joined(separator:" · ")
    }
    private var automaticCollectionRule:String?{
        switch model.route{
        case .favorites:return "favorites"
        case .album(let key):return "album:"+key
        case .artist(let key):return "artist:"+key
        default:return nil
        }
    }
    private var mixCollectionEnabled:Bool{
        if case .playlist(let id)=model.route{return model.playlist(id)?.mixEnabled==true}
        return false
    }
    private func collectionActions(_ rows: [Track],showDownload:Bool=true,compact:Bool=false) -> some View {
        let playable = model.isOffline ? rows.filter { $0.isLocal || model.availableLocally($0.id) } : rows
        return HStack(spacing: compact ? 4:6) {
            Button { if let first = playable.first { model.player.shuffle = false; model.play(first, in: rows,wholeCollection:true) } } label: { if compact{Image(systemName:"play.fill")}else{Label("Reproducir", systemImage: "play.fill")} }.buttonStyle(DesktopPillButtonStyle(prominent:true)).help("Reproducir").disabled(playable.isEmpty)
            if !mixCollectionEnabled {Button { if let first = playable.randomElement() { model.player.shuffle = true; model.play(first, in: rows,wholeCollection:true) } } label: { if compact{Image(systemName:"shuffle")}else{Label("Aleatorio", systemImage: "shuffle")} }.buttonStyle(DesktopPillButtonStyle()).help("Aleatorio").disabled(playable.isEmpty)}
            if model.account != nil,showDownload,rows.contains(where:{!$0.isLocal}){
                let complete=rows.allSatisfy{$0.isLocal || model.downloadIDs.contains($0.id)}
                Button{if case .playlist(let id)=model.route,let playlist=model.playlist(id){model.cachePlaylistArtwork(playlist)};if complete{model.navigate(.downloads)}else{model.enqueueDownloads(rows)}}label:{
                    if compact{Image(systemName:complete ? "checkmark.circle.fill":"arrow.down.circle")}
                    else{Label(complete ? "Descargado":"Descargar",systemImage:complete ? "checkmark.circle.fill":"arrow.down.circle")}
                }.buttonStyle(DesktopPillButtonStyle()).help(complete ? "Colección descargada":"Descargar colección")
            }
            if model.account != nil,showDownload,let rule=automaticCollectionRule{
                    let enabled=model.automaticDownloads.rules.contains(rule)
                    Button{model.toggleAutomaticRule(rule)}label:{
                        Image(systemName:enabled ? "checkmark.circle.fill":"arrow.down.to.line")
                            .foregroundStyle(enabled ? model.color:.secondary)
                    }.buttonStyle(DesktopPillButtonStyle()).help(enabled ? "Descarga automática activada":"Activar descarga automática")
                    .accessibilityLabel(enabled ? "Desactivar descarga automática":"Activar descarga automática")
            }
        }
    }
    private func openPlaylistEditor(_ p: Playlist?) {
        editingPlaylist = p?.id; playlistName = p?.name ?? ""; playlistEditor = true
    }
}

@MainActor
struct HomeHero: View {
    let model: AppModel
    let player: NativePlayer
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var homeRevision=0
    @State private var currentTrack:Track?
    @State private var isPlaying=false
    var colors: NoiseColors
    @ObservedObject var activity: FriendActivityCoordinator
    @State private var picks: HomePicks?
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    private var refreshKey:String {
        model.graphVersion.uuidString + ListeningDay.key(Date()) + String(model.isOffline) + String(model.downloadIDs.count) + String(model.listening.rows.count)+String(visualsActive)
    }
    private var slides: [(String,Track)] {
        var list: [(String,Track)] = []
        func add(_ caption:String,_ song:Track?) {
            guard let song, !model.isOffline || song.isLocal || model.availableLocally(song.id),
                  !list.contains(where:{$0.1.id == song.id}) else { return }
            list.append((caption,song))
        }
        add("Escuchando ahora",currentTrack)
        add("Destacada",picks?.feature.flatMap { model.track($0) })
        add("Recomendación",picks?.recommend.flatMap { model.track($0) })
        add("Canciones olvidadas",picks?.forgotten.flatMap { model.track($0) })
        if !model.isOffline, let entry = activity.activities.first(where:{$0.active() && $0.status == .playing}),
           let friend = model.socialDirectory?.friends.first(where:{$0.id == entry.id}) {
            add("También la escucha " + friend.name,model.track(entry.trackID))
        }
        return list
    }
    private func select(_ index:Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.32)) { page = index }
    }
    var body: some View {
        let _=homeRevision
        let cards = slides
        let current = min(page,max(0,cards.count-1))
        VStack(spacing:10) {
            if cards.indices.contains(current) {
                card(cards[current].0,cards[current].1)
                    .id(cards[current].1.id).transition(.opacity)
                    .simultaneousGesture(DragGesture(minimumDistance:36).onEnded { gesture in
                        let dx = gesture.translation.width
                        if abs(dx) > abs(gesture.translation.height) { select((current + (dx < 0 ? 1 : cards.count-1)) % cards.count) }
                    })
                if cards.count > 1 {
                    HStack(spacing:6) {
                        ForEach(cards.indices,id:\.self) { index in
                            Button { select(index) } label: {
                                Capsule().fill(colors.accent.opacity(current == index ? 1 : 0.28))
                                    .frame(width:current == index ? 25 : 8,height:7).padding(.vertical,5).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(cards[index].0)
                        }
                    }
                }
            } else if model.isOffline {
                Button("Ver descargas") { model.navigate(.downloads) }
            }
        }.onReceive(player.$track.removeDuplicates()){currentTrack=$0}
        .onReceive(player.$playing.removeDuplicates()){isPlaying=$0}
        .onReceive(model.layoutChanges){_ in homeRevision+=1}
        .task(id:refreshKey) {
            guard visualsActive else{return}
            let tracks = model.searchableTracks, rows = model.listening.rows, scope = model.store.root.lastPathComponent
            let job = Task.detached(priority:.utility) { HomePicks(ids:tracks.map(\.id),rows:rows,scope:scope) }
            let next=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
            if !Task.isCancelled { picks = next }
        }
    }
    private func card(_ label:String,_ song:Track) -> some View {
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                    Text(song.title).font(.system(size: 31, weight: .bold)).lineLimit(2)
                    Text(song.artistLabel).font(.subheadline).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                    Button { if player.track?.id == song.id { player.toggle() } else { model.play(song, in: [song]) } } label: {
                        Label(currentTrack?.id == song.id && isPlaying ? "Pausar" : "Reproducir", systemImage: currentTrack?.id == song.id && isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 18).padding(.vertical, 10)
                            .foregroundStyle(.black).background(.white, in: Capsule())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 12)
                SongArt(model: model, track: song, radius: 17).frame(width: 160, height: 160)
                    .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(.white.opacity(0.17),lineWidth:1))
                    .shadow(color:.black.opacity(0.36),radius:19,y:10)
            }.padding(25).foregroundStyle(.white)
            .background {
                ZStack(alignment:.bottomTrailing) {
                    HeroAtmosphere(model:model,track:song)
                    HeroWave(color:.white).frame(width:220,height:58).rotationEffect(.degrees(-8)).padding(12).opacity(0.42)
                }
            }.clipShape(RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(.white.opacity(0.11),lineWidth:1))
    }
}
