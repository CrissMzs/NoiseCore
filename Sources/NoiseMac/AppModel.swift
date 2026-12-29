import SwiftUI
import Combine
import Network
import AppKit
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
import NoiseCore

enum Route: Hashable {
    case storeCollection(StoreItem), notifications, messages
    case bookmarks, telegram, catalogManagement, imports, home, search, albums, artists, recent, songs, library, favorites, downloads, storage, album(String), artist(String), playlist(String), friends, chat(String, String), wrapped, session(String), capsule(String), store, approvals, person(String), personPlaylist(String,String), users, artistTracks(String), selection(String), genres, genre(String)
    var title: String {
        switch self {
        case .bookmarks:return "Marcadores musicales"
        case .telegram:return "Telegram"
        case .catalogManagement:return "Administrar catálogo"
        case .imports:return "Añadir música"
        case .home: return "Inicio"
        case .albums:return "Álbumes"
        case .artists:return "Artistas"
        case .recent:return "Recientes"
        case .songs:return "Música"
        case .search: return "Buscar"
        case .library: return "Biblioteca"
        case .favorites: return "Favoritas"
        case .downloads: return "Descargadas"
        case .storage: return "Almacenamiento"
        case .album: return "Álbum"
        case .artist: return "Artista"
        case .playlist: return "Playlist"
        case .friends: return "Amigos"
        case .wrapped:return "Estadísticas"
        case .session:return "Nøise Session"
        case .capsule:return "Nøise Capsule"
        case .selection:return "Nøise Selection"
        case .genres:return "Géneros"
        case .genre:return "Género"
        case .store:return "Tienda"
        case .storeCollection(let item):return item.title
        case .notifications:return "Notificaciones"
        case .messages:return "Mensajes"
        case .approvals:return "Solicitudes"
        case .person:return "Perfil"
        case .personPlaylist:return "Playlist compartida"
        case .users:return "Usuarios"
        case .artistTracks:return "Todas las canciones"
        case .chat: return "Chat"
        }
    }
}
enum ThemeMode: String, CaseIterable, Identifiable {
    case monochrome, light, dark, oled, system
    var id: String { rawValue }
    var label: String { switch self { case .monochrome: return "Monocromático"; case .light: return "Claro"; case .dark: return "Oscuro"; case .oled: return "OLED"; case .system: return "Sistema" } }
}
struct Palette: Identifiable, Hashable {
    var id: String; var label: String; var rgb: UInt32
    var color: Color { Color(hex: rgb) }
    static let all = [
        Palette(id: "lavender", label: "Lavanda", rgb: 0x7761cc),
        Palette(id: "rose", label: "Rosa", rgb: 0xbe6491),
        Palette(id: "peach", label: "Durazno", rgb: 0xbc7758),
        Palette(id: "sage", label: "Salvia", rgb: 0x638e70),
        Palette(id: "sky", label: "Azul cielo", rgb: 0x5b8ec0),
        Palette(id: "mint", label: "Menta", rgb: 0x43978f),
        Palette(id: "butter", label: "Vainilla", rgb: 0xa48946),
        Palette(id: "mauve", label: "Malva", rgb: 0x9969af),
        Palette(id:"dynamic",label:"Dinámico",rgb:0x7761cc)
    ]
}
extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255) }
}
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var linked:[PublicPlaylistSummary]=[]
    @Published private(set) var linkedBusy=false
    private var linkedAt=Date.distantPast
    func refreshLinked(force:Bool=false)async{
        guard account != nil,!isOffline,!linkedBusy,let client,force || Date().timeIntervalSince(linkedAt)>=60 else{return}
        let epoch=generation;linkedBusy=true
        defer{if generation==epoch{linkedBusy=false}}
        do{
            let rows=try await client.linkedPlaylists()
            guard generation==epoch,!Task.isCancelled else{return}
            linked=rows;linkedAt=Date()
        }catch{}
    }
    func followPlaylist(_ list:SharedPlaylist)async throws{
        guard account != nil,!isOffline,!linkedBusy,let client,let owner=list.ownerID,let id=list.playlistID,owner != account?.id else{throw NoiseError.unauthorized}
        let epoch=generation;linkedBusy=true
        defer{if generation==epoch{linkedBusy=false}}
        let saved=linked.contains{$0.ownerID==owner && $0.playlistID==id}
        let rows=try await client.linkedPlaylists(action:saved ? "remove":"add",owner:owner,playlist:id)
        guard generation==epoch else{throw NoiseError.changedAccount}
        linked=rows;linkedAt=Date()
    }
    func isLinked(_ list:SharedPlaylist)->Bool{
        linked.contains{$0.ownerID==list.ownerID && $0.playlistID==list.playlistID}
    }
    func fetchPublicProfile(owner:String,playlist:String?=nil,offset:Int=0)async throws->PublicProfile{
        guard account != nil,!isOffline,let client else{throw NoiseError.noSession}
        let epoch=generation,result=try await client.publicProfile(owner:owner,playlist:playlist,offset:offset)
        guard generation==epoch else{throw NoiseError.changedAccount}
        return result
    }
    @Published var shareTarget:MusicShareTarget?
    @Published var bookmarkTrack:Track?
    func playShared(_ list:SharedPlaylist,at selected:String?=nil){
        let rows=list.trackIDs.compactMap{track($0)}.filter{!$0.isLocal && $0.visible != false && (!isOffline || availableLocally($0.id))}
        guard let first=selected.flatMap({id in rows.first{$0.id==id}}) ?? rows.first else{return}
        cancelRecommendations()
        player.start(rows,at:first.id)
    }
    func shareSong(_ track:Track){
        guard account != nil,!track.isLocal,track.visible != false,UUID(uuidString:track.id) != nil else{return}
        shareTarget = .song(track)
    }
    func sharePlaylist(_ playlist:Playlist){
        guard account != nil else{return}
        guard playlist.isPublic else{notification="Haz pública la playlist desde sus opciones para compartirla.";return}
        shareTarget = .playlist(playlist)
    }
    func guestLink(_ track:Track)async throws->GuestSongLink{
        guard account != nil,!isOffline,!track.isLocal,track.visible != false,let client else{throw NoiseError.noSession}
        let epoch=generation,result=try await client.createGuestSongLink(track.id)
        guard generation==epoch else{throw NoiseError.changedAccount}
        return result
    }
    func playlistCode(_ playlist:Playlist)async throws->String{
        guard account != nil,!isOffline,let client, self.playlist(playlist.id)?.isPublic==true else{throw NoiseError.unauthorized}
        let epoch=generation
        sync();if let existing=syncTask{await existing.value}
        guard generation==epoch,journal.pending.isEmpty,self.playlist(playlist.id)?.isPublic==true else{throw NoiseError.conflict}
        let code=try await client.publishPlaylist(playlist.id)
        guard generation==epoch else{throw NoiseError.changedAccount}
        return code
    }
    func sharedPlaylist(_ code:String)async throws->SharedPlaylist{
        guard account != nil,!isOffline,let client else{throw NoiseError.noSession}
        let epoch=generation,result=try await client.resolvePlaylist(code)
        guard generation==epoch else{throw NoiseError.changedAccount}
        return result
    }
    func adminDNA(_ user:String) async throws -> DNAReport {
        guard let uid=account?.id, uid.lowercased()==config?.ownerId, approvals?.admin==true, !isOffline, let client else { throw NoiseError.unauthorized }
        let epoch=generation
        let report=try await client.readDNA(user:user,catalog:catalog)
        guard generation==epoch, approvals?.admin==true, !isOffline else { throw NoiseError.changedAccount }
        return report
    }
    func loadManagedUsers(page:Int=1)async throws->ManagedUsersPage{
        guard account != nil,!isOffline,let client else{throw NoiseError.noSession}
        let epoch=generation
        let permission=try await client.approvalDirectory()
        guard generation==epoch,permission.allows(.addUsers) || permission.allows(.deleteUsers) else{throw NoiseError.unauthorized}
        approvals=permission
        let result=try await client.managedUsers(page:page)
        guard generation==epoch else{throw NoiseError.changedAccount}
        return result
    }
    func changeUser(_ action:ManagedUserAction)async throws{
        guard let uid=account?.id,!isOffline,let client else{throw NoiseError.noSession}
        let epoch=generation
        let permission=try await client.approvalDirectory()
        guard generation==epoch,action.permitted(by:permission,me:uid)else{throw NoiseError.unauthorized}
        approvals=permission
        try await client.changeManagedUser(action)
        guard generation==epoch else{throw NoiseError.changedAccount}
    }
    @Published private(set) var approvals:ApprovalDirectory?
    @Published private(set) var approvalBusy=false
    @Published private(set) var approvalStatus=""
    private var approvalTask:Task<Void,Never>?
    func refreshApprovals(){
        guard account != nil,!isOffline,approvalTask==nil,let client else{return}
        let epoch=generation
        approvalBusy=true;approvalStatus="Consultando solicitudes…"
        approvalTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch{approvalTask=nil;approvalBusy=false}}
            do{
                let result=try await client.approvalDirectory()
                guard generation==epoch else{return}
                if result.admin, let prior=approvals, result.items.count > prior.items.count {
                    inbox.notify(.approvals,"Hay nuevas canciones pendientes de revisión.")
                }
                approvals=result;approvalStatus=result.items.isEmpty ? "No hay canciones pendientes.":""
            }catch{if generation==epoch{approvals=nil;approvalStatus=error.localizedDescription}}
        }
    }
    func review(_ rows:[ApprovalItem],decision:ReviewDecision){
        guard account != nil,!isOffline,approvalTask==nil,let client,let approvals,approvals.permits(decision)else{return}
        let allowed=Set(approvals.items.map(\.id))
        var seen=Set<String>()
        let selected=rows.filter{allowed.contains($0.id) && $0.allows(decision) && seen.insert($0.id).inserted}
        guard !selected.isEmpty else{return}
        let epoch=generation
        approvalBusy=true
        approvalTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch{approvalTask=nil;approvalBusy=false}}
            var done=0,errors:[String]=[]
            for (index,item) in selected.enumerated(){
                guard generation==epoch,!Task.isCancelled,!isOffline else{break}
                approvalStatus="Procesando \(index+1)/\(selected.count)…"
                do{
                    try await client.reviewSubmission(item,decision:decision)
                    guard generation==epoch else{return}
                    self.approvals?.items.removeAll{$0.id==item.id};done+=1
                }catch{errors.append(item.title+": "+error.localizedDescription)}
            }
            guard generation==epoch,!Task.isCancelled else{return}
            if decision == .approve,done>0{
                if let existing=loadTask{await existing.value}
                guard generation==epoch,!Task.isCancelled else{return};refresh()
            }
            if !isOffline,let result=try? await client.approvalDirectory(),generation==epoch{self.approvals=result}
            guard generation==epoch else{return}
            approvalStatus="\(done) "+(decision == .approve ? "publicadas":"rechazadas")+(errors.isEmpty ? "":" · "+errors.joined(separator:" · "))
        }
    }
    let player = NativePlayer()
    let importer = NativeImporter()
    let importGenres=ImportGenreIndexer()
    let telegram = TelegramStoreCoordinator()
    let inbox = MacInbox()
    @Published var unreadChats:[String:String]=[:]
    let karaoke = KaraokeCoordinator()
    let karaokeRelay = KaraokeRelayCoordinator()
    let share=ShareCoordinator()
    let friendActivity=FriendActivityCoordinator()
    private var activityChanges:AnyCancellable?
    private var shareChanges:AnyCancellable?
    var shareAvailable:Bool{account != nil && !isOffline && deviceSnapshot != nil && remoteDeviceLabel==nil}
    func wakeDeviceSnapshot(){deviceLastRead = .distantPast}
    func enterSharedPlayback(){
        preview.stop(resume:false);cancelStage();cancelRecommendations()
        player.leaveSpecialModesForShare()
    }
    @Published private(set) var catalog: [Track] = [] {didSet{automaticWantedCache=nil}}
    @Published private(set) var local: [Track] = []
    @Published private(set) var journal=LibraryJournal()
    @Published private(set) var libraryRevision=0
    private var journalSerial=0
    private var playlistByID:[String:Playlist]=[:]
    private var playlistMixIndexes:[String:PlaylistMixPairIndex]=[:]
    private func installJournal(_ updated:LibraryJournal,view:LibrarySnapshot?=nil){
            let snapshot=view ?? updated.view
            journal=updated;journalSerial+=1
            guard snapshot != libraryView else{return}
            let origin=player.originPlaylist
            let previous=libraryView
            let prior=origin.flatMap{playlistByID[$0]}
            libraryView=snapshot
            favoriteIDs=Set(snapshot.favorites)
            let lists=snapshot.playlists,oldLists=previous.playlists
            let nextByID=Dictionary(lists.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
            for id in Array(playlistMixIndexes.keys) where playlistByID[id]?.raw["mix"] != nextByID[id]?.raw["mix"]{playlistMixIndexes[id]=nil}
            playlistByID=nextByID
            orderedPlaylists=lists.enumerated().sorted { a,b in
                if a.element.pinned != b.element.pinned { return a.element.pinned }
                let x=a.element.pinned ? (a.element.raw["libraryOrder"]["pinAt"].number ?? 0):a.element.lastPlayed
                let y=b.element.pinned ? (b.element.raw["libraryOrder"]["pinAt"].number ?? 0):b.element.lastPlayed
                return x != y ? x>y:a.offset<b.offset
            }.map(\.element)
            if previous.favorites != snapshot.favorites || oldLists.map({$0.id}) != lists.map({$0.id}) || oldLists.map({$0.trackIDs}) != lists.map({$0.trackIDs}) {automaticWantedCache=nil}
            if let origin {
                let current=playlistByID[origin]
                if prior?.raw["mix"] != current?.raw["mix"] || prior?.trackIDs != current?.trackIDs {player.refreshMix()}
            }
            libraryRevision+=1
    }
    private var libraryView=LibrarySnapshot()
    private var favoriteIDs=Set<String>()
    private var orderedPlaylists:[Playlist]=[]
    private var automaticWantedCache:[Track]?
    @Published private(set) var listening=ListeningJournal()
    private var listeningRevision:UInt=0
    private var listeningWritePending=false
    private var lastListeningWrite=Date.distantPast
    private var listeningCutoff:String?
    @Published private(set) var capsule:WrappedSummary?
    @Published var annualPreview=false
    var annualPreviewOwner:Bool{account?.id.lowercased()==config?.ownerId && account != nil && approvals?.admin==true}
    @Published private(set) var selections:[String:SearchSelection]=[:]
    @Published private(set) var selectionBusy=Set<String>()
    @Published private(set) var selectionSaving=Set<String>()
    private var selectionOrder:[String]=[]
    @Published private(set) var sessions=ListeningSessions()
    @Published private(set) var statsStatus="Local"
    private var listenTracker=ListeningTracker()
    private var statsTask:Task<Void,Never>?
    let preview=NativePreview()
    @Published var homeLayout = HomeLayout() {
        didSet { if homeLayout != oldValue { enqueueState(homeLayout,name:"home-layout") } }
    }
    @Published var spotify: SpotifyCatalog? { didSet { retrySpotifyAfter = .distantPast } }
    @Published var spotifyID = ""
    @Published var provider: CatalogProvider = .automatic
    var providerName: String { provider == .automatic ? (spotify == nil ? "Deezer" : "Spotify") : provider.rawValue }
    @Published private(set) var storeEnabled=false
    @Published private(set) var remoteDeviceLabel:String?
    @Published private(set) var deviceStatus=""
    @Published private(set) var connectedDevices:[ConnectedDevice]=[]
    @Published private(set) var activePlaybackDevice:String?
    private var outgoingHandoff:(String,DeviceTransport)?
    var currentDeviceID:String{deviceID}
    var canTransferDevices:Bool{account != nil && !isOffline && !share.active && deviceSnapshot?.active()==true && deviceSnapshot?.session?.transport.track != nil}
    private var deviceLabel:String{(Host.current().localizedName ?? "Mac")+" · macOS"}
    private var receivingHandoff:Bool{deviceSnapshot?.session?.device==deviceID && deviceSnapshot?.session?.commands.contains(where:{$0.type=="handoff"})==true}
    func transferDevice(to target:String){
        guard canTransferDevices,let snapshot=deviceSnapshot,let owner=snapshot.session?.device,owner != target,
              !deviceCommands.contains(where:{$0.0=="transfer" || $0.0=="takeover"})else{return}
        if target==deviceID && (!snapshot.supportsTransfer || !snapshot.connected().contains(where:{$0.id==owner})){transferDeviceHere();return}
        guard connectedDevices.contains(where:{$0.id==target}) || target==deviceID else{return}
        deviceCommands.append(("transfer",["p_command":.object(["device":.string(owner),"target":.string(target)])]))
        deviceStatus="Transfiriendo…"
    }
    private var deviceSnapshot:DeviceSnapshot?
    private var deviceLoop:Task<Void,Never>?
    private var playbackQueueLoop:Task<Void,Never>?
    private let accountQueueReplica=QueueReplica(),roomQueueReplica=QueueReplica()
    @Published private(set) var displayedRemoteQueue:QueueState?
    private var queueRoomID:String?
    private var queueAccountID:String?
    var queueReadOnly:Bool{remoteDeviceLabel != nil || share.guest || receivingHandoff}
    func visibleQueue()->[VisibleQueueRow]{
        if queueReadOnly{
            guard let state=displayedRemoteQueue else{return []}
            return state.ids.enumerated().compactMap{offset,id in track(id).map{VisibleQueueRow(id:offset,track:$0)}}
        }
        return Array(player.queue.enumerated().map{VisibleQueueRow(id:$0.offset,track:$0.element)})
    }
    var visibleQueueIndex:Int{queueReadOnly ? displayedRemoteQueue?.index ?? player.index:player.index}
    private func syncPlaybackQueue(epoch:UUID)async{
        guard let client,let uid=account?.id,!isOffline else{return}
        if queueAccountID != uid{accountQueueReplica.reset();roomQueueReplica.reset();displayedRemoteQueue=nil;queueAccountID=uid;queueRoomID=nil}
        let room=share.room?.id,guest=share.guest
        if queueRoomID != room{roomQueueReplica.reset();displayedRemoteQueue=nil;if queueRoomID != nil{accountQueueReplica.reset(preferRemote:true)};queueRoomID=room}
        let roomDue=room != nil && roomQueueReplica.isPollDue(room:room)
        let accountDue = !guest && accountQueueReplica.isPollDue(room:nil)
        guard roomDue || accountDue else{return}
        let orderKey=player.queueOrderKey
        let snapshot = !queueReadOnly ? player.playbackSnapshot:nil
        let local=await Task.detached(priority:.utility){snapshot.flatMap(QueueState.init)}.value
        guard generation==epoch,share.room?.id==room,!Task.isCancelled else{return}
        if snapshot != nil,player.queueOrderKey != orderKey{return}
        let validate:@MainActor ()->Bool = {[weak self] in
            guard let self,self.generation==epoch,self.share.room?.id==room,!self.isOffline else{return false}
            return snapshot==nil || (!self.queueReadOnly && self.player.queueOrderKey==orderKey)
        }
        if let room{
            if roomDue{_ = await roomQueueReplica.poll(client:client,uid:uid,device:deviceID,room:room,local:guest ? nil:local,writable:share.host,playing:player.wantsLocalPlayback,validateLocal:validate)}
            guard generation==epoch,share.room?.id==room,!Task.isCancelled else{return}
            if guest{
                let shown=roomQueueReplica.remote.map{q in
                    let song=share.room?.trackID
                    if q.current==song{return q}
                    return song.flatMap{q.aligned(to:$0,position:q.position)} ?? q
                }
                if (displayedRemoteQueue != nil || shown != nil),shown?.sameOrder(displayedRemoteQueue) != true{displayedRemoteQueue=shown}
            }
            // Hosts also preserve their independent account queue.
            if guest{return}
        }
        guard validate() else{return}
        let recovered=accountDue ? await accountQueueReplica.poll(client:client,uid:uid,device:deviceID,room:nil,local:local,writable:!queueReadOnly,playing:player.wantsLocalPlayback,localUpdatedMS:snapshot?.queueUpdatedMS,validateLocal:validate):nil
        guard generation==epoch,share.room?.id==room,!Task.isCancelled else{return}
        if remoteDeviceLabel != nil{
            let shown=accountQueueReplica.remote.map{state in
                let song=deviceSnapshot?.session?.transport.track
                if state.current==song{return state}
                return song.flatMap{state.aligned(to:$0,position:deviceSnapshot?.position() ?? 0)} ?? state
            }
            if (displayedRemoteQueue != nil || shown != nil),shown?.sameOrder(displayedRemoteQueue) != true{displayedRemoteQueue=shown}
        }else if room==nil,let recovered,!player.wantsLocalPlayback,!player.loading,
                 (player.queueOrderKey==orderKey || player.track==nil){
            guard recovered.ids.allSatisfy({track($0) != nil}) else{return}
            if recovered.current==player.track?.id,local?.sameOrder(recovered)==true,abs(player.position-recovered.position)<2{accountQueueReplica.didRestore(recovered);return}
            restorePlayback(recovered.snapshot(volume:player.volume,updatedMS:accountQueueReplica.remoteUpdatedMS,preserving:snapshot));accountQueueReplica.didRestore(recovered);player.saveSnapshot(force:true)
        }
    }
    private var deviceCommands:[(String,[String:JSONValue])]=[]
    private var deviceSeen:Set<String>=[]
    private var deviceLastTransport:DeviceTransport?
    private var deviceLastPublish=Date.distantPast,deviceRetry=Date.distantPast,deviceLastRead=Date.distantPast
    private let deviceID:String={
        let key="noise.native.device.id"
        if let old=UserDefaults.standard.string(forKey:key),UUID(uuidString:old) != nil{return old.lowercased()}
        let id=UUID().uuidString.lowercased();UserDefaults.standard.set(id,forKey:key);return id
    }()
    @Published private(set) var account: Member?
    @Published private(set) var config: Deployment?
    @Published private(set) var downloadIDs = Set<String>()
    @Published private(set) var downloadQueue=DownloadQueue(){
        didSet{downloadJobsByID=Dictionary(downloadQueue.jobs.map{($0.id,$0)},uniquingKeysWith:{_,new in new})}
    }
    private var downloadJobsByID:[String:DownloadJob]=[:]
    @Published private(set) var automaticDownloads=AutomaticDownloads(){didSet{automaticWantedCache=nil}}
    @Published private(set) var downloadProgress:[String:Double]=[:]
    private var downloadProgressUpdate:[String:TimeInterval]=[:]
    @Published private(set) var offlinePrefs=OfflinePreferences()
    private let networkMonitor=NWPathMonitor()
    private let pressure=DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.main)
    private var resourceChanges:AnyCancellable?
    @Published private var constrainedMemory=false
    var downloadLimit:Int {
        let process=ProcessInfo.processInfo
        if !windowVisible{return 1}
        return offlinePrefs.capacity(memoryPressure:constrainedMemory,
            thermalPressure:process.thermalState == .serious || process.thermalState == .critical,
            lowPower:process.isLowPowerModeEnabled || !windowVisible)
    }
    @Published private var missingNetwork=false
    var isOffline:Bool{offlinePrefs.offlineOnly || missingNetwork}
    private func updateNetwork(_ missing:Bool){
        guard missing != missingNetwork else{return}
        let previous=isOffline
        missingNetwork=missing
        if previous != isOffline { applyConnectivity(changedOffline:true) }
    }
    @Published private(set) var djPreferences=DJPreferences()
    @Published private(set) var djCredentialReady=false
    @Published private(set) var autoplayTuning=AutoplayTuning()
    @Published private(set) var recommendationWorking=false
    @Published private(set) var recommendationStatus=""
    private var recommendationTask:Task<Void,Never>?
    private var recommendationEpoch=UUID()
    private var recommendationAnchor:String?
    private struct RecommendationAttempt:Equatable{
        let session:UUID,anchor:String?,revision:UUID,order:NativePlayer.QueueOrderKey,tuning:AutoplayTuning
    }
    private var recommendationLastAttempt:RecommendationAttempt?
    private var recommendationRetryAfter=Date.distantPast
    @Published private var discoveryRevision=UUID()
    private var graphCache:DiscoveryGraph?
    private var graphCacheOffline:Bool?
    var downloading:Set<String>{Set(downloadQueue.jobs.filter{$0.phase != .failed}.map(\.id))}
    private var downloadWakeTask:Task<Void,Never>?
    @Published private(set) var searchHistory=SearchHistory()
    private var searchHistoryTask:Task<Void,Never>?
    private var searchIndex=MusicSearchIndex([])
    private var rankedSearchCache:[String:[Track]]=[:]
    private var groupedSearchCache:[String:[SearchCollection]]=[:]
    private var featuredSearchCache:[String:SearchCollection?]=[:]
    var searchableTracks:[Track]{tracks.filter{$0.visible != false && (!isOffline || $0.isLocal || availableLocally($0.id))}}
    func rankedSearch(_ query:String)->[Track]{
        let key=String(isOffline)+"|"+MusicSearchQuery.normalize(String(query.prefix(150)))
        if let hit=rankedSearchCache[key]{return hit}
        let allowed=isOffline ? Set(searchableTracks.map(\.id)):nil
        let rows=searchIndex.search(query,allowed:allowed)
        if rankedSearchCache.count>=8{rankedSearchCache=[:]}
        rankedSearchCache[key]=rows;return rows
    }
    func searchCollections(_ kind:SearchCollection.Kind)->[SearchCollection]{
        let key=String(isOffline)+"|"+kind.rawValue
        if let cached=groupedSearchCache[key]{return cached}
        let rows=SearchCollection.groups(searchableTracks,kind:kind)
        groupedSearchCache[key]=rows;return rows
    }
    func featuredSearch(_ query:String,filter:String)->SearchCollection?{
        let kinds:[SearchCollection.Kind]
        switch filter{case "Todo":kinds=[.artist,.genre,.album];case "Artistas":kinds=[.artist];case "Álbumes":kinds=[.album];case "Géneros":kinds=[.genre];default:return nil}
        let key=String(isOffline)+"|"+filter+"|"+MusicSearchQuery.normalize(String(query.prefix(150)))
        if let cached=featuredSearchCache[key]{return cached}
        let featured=SearchCollection.featured(query,groups:kinds.flatMap{searchCollections($0)})
        if featuredSearchCache.count>=8{featuredSearchCache=[:]}
        featuredSearchCache[key] = .some(featured)
        return featured
    }
    func rememberSearch(_ value:String,debounced:Bool=false){
        searchHistoryTask?.cancel();searchHistoryTask=nil
        if debounced{
            let epoch=generation
            searchHistoryTask=Task{[weak self] in
                do{try await Task.sleep(for:.milliseconds(800))}catch{return}
                guard let self,self.generation==epoch,self.search==value else{return}
                self.rememberSearch(value)
            }
            return
        }
        searchHistory.remember(value);try? store.write(searchHistory,name:"search-history")
    }
    func removeSearch(_ value:String?=nil){
        searchHistoryTask?.cancel();searchHistoryTask=nil
        searchHistory.remove(value);try? store.write(searchHistory,name:"search-history")
    }
    func artistHighlights(_ rows:[Track])->(title:String,shown:[Track]){ArtistLibrary.highlights(rows,stats:listening.rows,recent:recentIDs)}
    @Published private(set) var recentIDs: [String] = []
    @Published private(set) var homeRecents=HomeRecents()
    @Published private(set) var online = false
    @Published private(set) var artworkRecoveryRevision:UInt=0
    @Published private(set) var busy = false
    @Published private(set) var syncStatus = "Modo local"
    @Published private(set) var playlistCoverBusy=Set<String>()
    @Published var notification: String?
    @Published var route: Route = .home
    @Published var search = ""
    let presentation=MacPresentationState()
    var settings:Bool {
        get{presentation.settings}
        set{presentation.settings=newValue}
    }
    @Published private(set) var lyricsSidebar = false
    @Published private(set) var queueSidebar = false
    var lyricsPanelVisible:Bool{lyricsSidebar && !queueSidebar}
    @Published private(set) var sidebarLyricsLoading=false
    private var sidebarLyricToken:UUID?
    private var sidebarLyricPreview:(trackID:String,rows:[LyricLine])?
    @Published private(set) var expandedPlayer = false
    @Published var theme: ThemeMode {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    @Published var paletteID: String {
        didSet { UserDefaults.standard.set(paletteID, forKey: "palette") }
    }
    @Published var animatedArtworkEnabled=UserDefaults.standard.object(forKey:"animatedArtwork") as? Bool ?? true {
        didSet{UserDefaults.standard.set(animatedArtworkEnabled,forKey:"animatedArtwork")}
    }
    @Published private(set) var artistPhotoRevision=UUID()
    private lazy var artistPhotos=ArtistPhotoService(store:store)
    private lazy var motionCache=MotionArtworkCache(root:store.root)
    @Published private(set) var lyrics:LyricsDocument?
    private(set) var lyricsVoices=LyricVoiceTimeline([])
    @Published private(set) var lyricsDisplay:[LyricLine]=[]
    @Published private(set) var lyricsDownloaded=false
    @Published private(set) var lyricPrefs=LyricPreferences()
    @Published var lyricsLoading = false
    private var lyricsSession:[String:LyricsDocument]=[:]
    private var lyricEpoch=UUID()
    private(set) var lyricsTrackID:String?
    @Published var folderName = ""
    @Published var scanningFolder = false
    private let root: URL
    private var client: CloudClient?
    private(set) var store: OfflineStore
    private var byID: [String: Track] = [:]
    private var albumCache:[String:[Track]]=[:]
    private var artistCache:[String:[Track]]=[:]
    // Only immutable snapshots cross to this queue. One writer preserves
    // order between listening ticks, sync acknowledgements and playback saves.
    private let stateWriteQueue=LatestStateWriter()
    private func enqueueState<T:Encodable & Sendable>(_ value:T,name:String,store:OfflineStore?=nil){
        let destination=store ?? self.store,epoch=generation
        stateWriteQueue.enqueue(key:destination.root.path+"|"+name){[weak self] in
            do{try destination.write(value,name:name)}
            catch{Task{@MainActor in
                guard let self,self.generation==epoch else{return}
                self.notification="No se pudieron guardar los datos locales."
            }}
        }
    }
    private let libraryWriteQueue=DispatchQueue(label:"noise.library-writer",qos:.utility)
    private func persistLibrary(_ value:LibraryJournal,completion:((Bool)->Void)?=nil){
        let destination=store,epoch=generation
        libraryWriteQueue.async{[weak self] in
            let success:Bool
            do{try destination.write(value,name:"library");success=true}catch{success=false}
            Task{@MainActor in
                guard let self,self.generation==epoch else{completion?(false);return}
                if !success{self.notification="No se pudo guardar el cambio localmente. Intenta de nuevo."}
                completion?(success)
            }
        }
    }
    func finishPendingStateWrites(){stateWriteQueue.finish();libraryWriteQueue.sync{}}
    private var downloadManifest: [Track] = []
    private var manifestByID:[String:Track]=[:]
    private let imageMemory = NSCache<NSString, NSImage>()
    private let imageWork=ArtworkWorkPool()
    private(set) var windowVisible=true
    private var resumeConnectivityTask:Task<Void,Never>?
    private var lastResumeCheck=Date.distantPast
    private var idleTrimTask:Task<Void,Never>?
    private var generation = UUID()
    @Published private(set) var librarySyncWorking=false
    @Published var spotifyImportActivity: (id:UUID,detail:String)?
    private var syncTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var folderTask: Task<Void, Never>?
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var stageTask:Task<Void,Never>?
    private var stageKey:String?
    private var stageEpoch=UUID()
    private var stageRetry:[String:Date]=[:]
    private var stageWindowKey:[String]?
    private var stagePruneKey:[String]?
    private var stagePruneRetry=Date.distantPast
    private var stageStore:OfflineStore{OfflineStore(root:store.root.appendingPathComponent("playback-cache"))}
    private var karaokeSourceStore:OfflineStore{OfflineStore(root:store.root.appendingPathComponent("karaoke-source"))}
    @Published private(set) var karaokeSourceRevision=UUID()
    private var karaokeSourceIDs=Set<String>()
    private var karaokeSourceTask:Task<Void,Never>?
    @Published private(set) var karaokeSourceID:String?
    private var karaokeSourceEpoch=UUID()
    private var autoSync: Task<Void, Never>?
    private var libraryPoll:Task<Void,Never>?
    private var history: [Route] = []

    init(rootOverride:URL?=nil) {
        root = rootOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NøiseCore", isDirectory: true)
        store = OfflineStore(root: root.appendingPathComponent("guest"))
        // Previous theme and accent selections remain persisted for a future
        // release; the current desktop uses one neutral glass appearance.
        // theme = ThemeMode(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "monochrome") ?? .monochrome
        // paletteID = UserDefaults.standard.string(forKey: "palette") ?? "lavender"
        theme = .monochrome
        paletteID = "lavender"
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.constrainedMemory = !self.pressure.data.contains(.normal)
            if self.constrainedMemory {
                self.trimTransientMemory()
                self.cancelStage()
            }
            self.adjustArtworkBudget()
            self.pumpDownloads()
        }
        pressure.resume()
        resourceChanges=NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification)
            .merge(with:NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange))
            .receive(on:DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                self?.applyPowerPolicy()
                self?.adjustArtworkBudget()
                self?.pumpDownloads()
            }
        networkMonitor.pathUpdateHandler={ [weak self] path in
            let missing=path.status == .unsatisfied
            Task { @MainActor in self?.updateNetwork(missing) }
        }
        networkMonitor.start(queue:DispatchQueue(label:"noise.connectivity",qos:.utility))
        applyPowerPolicy()
        adjustArtworkBudget()
        karaoke.resolve = { [weak self] id in
            guard let self, let song=self.track(id) else { return nil }
            return self.karaokeSource(song)
        }
        karaoke.requestSource = { [weak self] id in self?.requestKaraokeSource(id) ?? false }
        karaoke.retrySource = { [weak self] id in if let self,self.downloadJob(id)?.phase == .failed{self.retryDownload(id)} }
        karaoke.cancelSource = { [weak self] id in if self?.karaokeSourceID==id{self?.cancelKaraokeSource()} }
        karaoke.discardSource = { [weak self] url in self?.discardKaraokeSource(url) }
        player.vocals = { [weak self] url in self?.karaoke.mix(for:url) }
        player.resolve = { [weak self] song in
            guard let self else { throw NoiseError.changedAccount }
            return try await self.resolveAudio(song)
        }
        player.canPlayInQueue = { [weak self] song in
            guard let self else { return false }
            return !self.isOffline || song.isLocal || self.availableLocally(song.id)
        }
        player.systemNowPlaying.loadArtwork={[weak self] song in
            guard let image=await self?.artwork(song,maxPixel:512),!Task.isCancelled else{return nil}
            return image.cgImage(forProposedRect:nil,context:nil,hints:nil)
        }
        player.localURL={[weak self] track in self?.localAudio(track)}
        player.mixPlanProvider={[weak self] id,rows,index,next in self?.mixPlan(id:id,rows:rows,index:index,next:next)}
        player.onAudioPreferencesChanged={[weak self] prefs in
            self?.enqueueState(prefs,name:"audio-preferences")
        }
        player.onListenSample={[weak self] track,entry,position,duration,rate,local in
            guard let self else{return}
            guard (self.account == nil)==track.isLocal else{return}
            let deltas=self.listenTracker.sample(track:track,entry:entry,position:position,duration:duration,rate:rate,local:local,clock:ProcessInfo.processInfo.systemUptime)
            self.recordListening(deltas)
        }
        player.onListenBoundary={[weak self] reason in
            guard let self else{return}
            let deltas=self.listenTracker.boundary(reason);self.recordListening(deltas);self.persistListeningState(force:true)
        }
        player.onMixPreparationRequested={[weak self] in self?.prepareNextAudio()}
        player.onPlaybackCacheCheck={[weak self] in self?.prepareNextAudio()}
        player.onStarted = { [weak self] song in self?.recordRecent(song);self?.refillRecommendations();self?.prepareNextAudio() }
        player.onNeedRecommendations={[weak self] in self?.refillRecommendations()}
        player.onPlaybackIntent={[weak self] in self?.preview.stop(resume:false)}
        share.bind(self);friendActivity.bind(self)
        activityChanges=friendActivity.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        shareChanges=share.objectWillChange.sink{[weak self] _ in self?.objectWillChange.send()}
        player.onShareStart={[weak self] song,position in self?.share.playerAskedToStart(song,position:position)}
        player.remoteGate={[weak self] type,track,position in
            guard let self,!self.share.applyingLocalTransport else{return false}
            return self.gateDevice(type,track:track,position:position) || self.share.gate(type,track:track,position:position)
        }
        player.onSnapshot = { [weak self] snapshot in
            guard let self else { return }
            self.enqueueState(snapshot,name:"playback")
            if !self.player.wantsLocalPlayback{self.scheduleIdleTrim()}
        }
    }
    func prepareWindowPresentation(rebuild:Bool){
        let wasParked=presentation.windowParked,wasSuspended=presentation.contentSuspended
        // Explicit Show is authoritative even if SwiftUI attaches later.
        if rebuild && expandedPlayer{closeExpandedPlayer()}
        setWindowVisibility(true,parked:false)
        if (wasParked || rebuild) && !wasSuspended{presentation.windowContentRevision &+= 1}
    }
    private func applyPowerPolicy(){
        let active=ProcessInfo.processInfo.isLowPowerModeEnabled
        if presentation.lowPower != active{presentation.lowPower=active}
        player.setVisualsActive(windowVisible && !active)
    }
    private func suspendContent(closed:Bool){
        guard !windowVisible,!presentation.contentSuspended else{return}
        // Keep active edit sheets when the user simply hides/minimizes.
        // Closing the window explicitly discards its transient presentations.
        if !closed && (presentation.settings || presentation.mix != nil){return}
        if closed{presentation.settings=false;presentation.mix=nil}
        presentation.contentSuspended=true
    }
    func setWindowVisibility(_ visible:Bool,parked:Bool,closed:Bool=false){
        let wasParked=presentation.windowParked,wasVisible=windowVisible
        if wasParked != parked{presentation.windowParked=parked}
        // A window that was already occluded may subsequently close. Parking
        // must still retire its entire SwiftUI tree, even if visibility is unchanged.
        windowVisible=visible
        if presentation.visualsActive != visible{presentation.visualsActive=visible}
        if visible{
            if presentation.contentSuspended{
                // Retire canceled artwork jobs/slots from the old window before
                // a new view can ask for its local and remote covers.
                imageWork.cancelAll()
                presentation.contentSuspended=false
                presentation.windowContentRevision &+= 1
            }
            if !wasVisible || wasParked{persistListeningState(force:true);sync();recoverForegroundConnectivity(reopened:wasParked)}
        }else if parked{
            suspendContent(closed:closed)
        }
        guard wasVisible != visible || wasParked != parked else{return}
        player.setVisualsActive(visible && !presentation.lowPower)
        idleTrimTask?.cancel();idleTrimTask=nil
        adjustArtworkBudget()
        if !visible{
            if lyricsLoading || lyricsTask != nil{lyricsTask?.cancel();lyricsTask=nil;lyricEpoch=UUID();lyricsLoading=false;lyricsTrackID=nil}
            scheduleIdleTrim()
        }
        pumpDownloads()
    }
    /// A network path event is not guaranteed when returning from a long
    /// tray session or sleep. Read the monitor again and validate the existing
    /// authenticated session without resetting the player or signing out.
    private func recoverForegroundConnectivity(reopened:Bool){
        if missingNetwork && networkMonitor.currentPath.status == .satisfied{updateNetwork(false)}
        guard !offlinePrefs.offlineOnly,let client,let uid=account?.id else{return}
        if !isOffline{
            wakeDeviceSnapshot();accountQueueReplica.wake();roomQueueReplica.wake()
            startDeviceLoop();share.start();share.signal();inbox.start();friendActivity.start();friendActivity.refresh()
        }
        guard resumeConnectivityTask==nil,Date().timeIntervalSince(lastResumeCheck)>=10 else{return}
        lastResumeCheck=Date()
        let epoch=generation
        resumeConnectivityTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.generation==epoch{self.resumeConnectivityTask=nil}}
            for attempt in 0..<2{
                guard self.generation==epoch,self.account?.id==uid,!Task.isCancelled,!self.offlinePrefs.offlineOnly else{return}
                do{
                    _=try await client.verifyMembership()
                    guard self.generation==epoch,self.account?.id==uid,!Task.isCancelled,!self.offlinePrefs.offlineOnly else{return}
                    let hadConnection=self.online && !self.missingNetwork
                    // A successful authenticated request is stronger evidence
                    // than a stale path notification received during sleep.
                    if self.missingNetwork{self.updateNetwork(false)}
                    self.online=true
                    self.wakeDeviceSnapshot();self.accountQueueReplica.wake();self.roomQueueReplica.wake()
                    self.share.signal();self.friendActivity.refresh()
                    if reopened || !hadConnection{self.artworkRecoveryRevision &+= 1}
                    self.sync();self.syncStats();self.scheduleSocialRefresh()
                    if self.catalog.isEmpty || self.catalogNeedsFullRefresh{self.refresh()}
                    else{self.applyCatalogApprovals()}
                    return
                }catch{
                    guard self.generation==epoch,!Task.isCancelled,!self.offlinePrefs.offlineOnly else{return}
                    self.online=false
                    if attempt==0,self.windowVisible{
                        do{try await Task.sleep(for:.seconds(2))}catch{return}
                    }else{return}
                }
            }
        }
    }
    private func scheduleIdleTrim(){
        guard !windowVisible,idleTrimTask==nil else{return}
        idleTrimTask=Task{[weak self] in
            do{try await Task.sleep(for:.seconds(5))}catch{return}
            guard let self,!self.windowVisible else{return}
            self.trimTransientMemory();self.player.releaseIdleResources();self.idleTrimTask=nil
        }
    }
    private func adjustArtworkBudget(){
        let process=ProcessInfo.processInfo
        let reduced=constrainedMemory || !windowVisible || process.isLowPowerModeEnabled
        let smallMemory=process.physicalMemory<=8*1024*1024*1024
        imageMemory.countLimit=reduced ? 24:(smallMemory ? 80:120)
        imageMemory.totalCostLimit=(reduced ? 12:(smallMemory ? 32:48))*1024*1024
        imageWork.setLimit(reduced ? 1:(smallMemory ? 2:3))
    }
    private func trimTransientMemory(){
        imageMemory.removeAllObjects()
        paletteCache.removeAll();albumCache.removeAll();artistCache.removeAll()
        rankedSearchCache.removeAll();groupedSearchCache.removeAll();featuredSearchCache.removeAll()
        automaticWantedCache=nil;playlistMixIndexes.removeAll();lyricsSession.removeAll()
        if !recommendationWorking && (constrainedMemory || !player.wantsLocalPlayback){graphCache=nil;graphCacheOffline=nil}
    }
    @Published private(set) var socialDirectory:SocialDirectory?
    @Published private(set) var socialBusy=false
    @Published private(set) var socialError:String?
    private var socialFetched=Date.distantPast,socialPending=false
    private var socialRefreshTask:Task<Void,Never>?
    private func acceptSocial(_ directory:SocialDirectory){
        guard directory.profile.id==account?.id else{return}
        socialDirectory=directory;socialFetched=Date();socialError=nil
        try? store.write(directory,name:"friends")
    }
    private func socialFinished(_ epoch:UUID){
        guard generation==epoch else{return}
        socialBusy=false
        if socialPending{socialPending=false;scheduleSocialRefresh()}
    }
    func scheduleSocialRefresh(_ id:String?=nil){
        guard let uid=account?.id,!isOffline else{return}
        if let id,socialDirectory != nil,id != uid,socialDirectory?.people.contains(where:{$0.id==id}) != true{return}
        if socialBusy{socialPending=true;return}
        socialRefreshTask?.cancel();let epoch=generation
        socialRefreshTask=Task{[weak self] in
            do{try await Task.sleep(for:.milliseconds(250))}catch{return}
            guard let self,self.generation==epoch else{return}
            self.socialRefreshTask=nil;await self.refreshSocialDirectory(force:true)
        }
    }
    func refreshSocialDirectory(force:Bool=false)async{
        guard account != nil,!isOffline,let client=socialClient else{return}
        if socialBusy{if force{socialPending=true};return}
        guard force || Date().timeIntervalSince(socialFetched)>=5 else{return}
        let epoch=generation;socialBusy=true
        defer{socialFinished(epoch)}
        do{
            let directory=try await client.socialDirectory()
            guard generation==epoch,!Task.isCancelled else{return}
            acceptSocial(directory)
        }catch{if generation==epoch,!Task.isCancelled{socialError=error.localizedDescription}}
    }
    private func mutateSocial(_ work:(CloudClient,String)async throws->SocialDirectory)async throws{
        guard let uid=account?.id,let client=socialClient,!isOffline,!socialBusy else{throw NoiseError.unauthorized}
        let epoch=generation;socialBusy=true
        defer{socialFinished(epoch)}
        do{
            let directory=try await work(client,uid)
            guard generation==epoch,account?.id==uid else{throw NoiseError.changedAccount}
            acceptSocial(directory)
        }catch{
            if generation==epoch{socialError=error.localizedDescription}
            throw error
        }
    }
    func addSocialFriend(_ code:String)async throws{
        guard let code=FriendCode.normalize(code)else{throw NoiseError.invalidFile}
        try await mutateSocial{client,_ in try await client.addFriend(code:code)}
    }
    func removeSocialFriend(_ id:String)async throws{
        try await mutateSocial{client,_ in try await client.removeFriend(peer:id)}
    }
    func rotateSocialCode()async throws{
        guard var directory=socialDirectory, directory.profile.id==account?.id else{throw NoiseError.noSession}
        try await mutateSocial{client,uid in
            directory.code=try await client.rotateFriendCode(expectedUID:uid);return directory
        }
    }
    func saveSocialProfile(name:String,avatar:String?,expectedUID:String)async throws{
        guard account?.id==expectedUID else{throw NoiseError.changedAccount}
        let edit=try FriendProfileEdit(name:name,avatar:avatar)
        let epoch=generation
        try await mutateSocial{client,uid in try await client.editSocialProfile(edit,expectedUID:uid)}
        guard generation==epoch,account?.id==expectedUID else{throw NoiseError.changedAccount}
        if let avatar,let data=PersonalCover.bytes(avatar),socialDirectory?.profile.avatar==PersonalCover.reference(data){
            _=try? store.cacheArtwork(data,key:"personal:"+PersonalCover.reference(data))
        }
    }
    var socialClient: CloudClient? { account == nil ? nil : client }
    @Published private(set) var coverColors:[UInt32]=[]
    func updateCoverColors(_ track:Track?)async{
        guard paletteID=="dynamic",let track else{if !coverColors.isEmpty{coverColors=[]};return}
        let epoch=generation
        let image=await artwork(track)
        guard !Task.isCancelled,generation==epoch else{return}
        var result:[UInt32]=[]
        if let cg=image?.cgImage(forProposedRect:nil,context:nil,hints:nil){result=await CoverColors.dominant(cg)}
        guard generation==epoch,!Task.isCancelled,player.track?.id==track.id,paletteID=="dynamic" else{return}
        if result != coverColors{coverColors=result}
    }
    private var paletteCache=[String:AppearancePalette]()
    func appearance(dark:Bool)->AppearancePalette?{
        guard theme != .monochrome,paletteID != "lavender" else{return nil}
        let dynamic=paletteID=="dynamic"
        guard let rgb=dynamic ? coverColors.first:Palette.all.first(where:{$0.id==paletteID})?.rgb else{return nil}
        let second=coverColors.dropFirst().first
        let key=[paletteID,String(rgb),String(second ?? 0),String(dark),theme.rawValue,String(coverColors.count)].joined(separator:"|")
        if let cached=paletteCache[key]{return cached}
        let value=AppearancePalette(main:rgb,secondary:second,dark:dark,oled:theme == .oled,dynamic:dynamic)
        if paletteCache.count>=32{paletteCache.removeAll()}
        paletteCache[key]=value
        return value
    }
    var color:Color{
        if theme == .monochrome{return .white}
        let dark=theme == .dark || theme == .oled || (theme == .system && NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua)
        return Color(hex:appearance(dark:dark)?.accent ?? (dark ? 0xb5a3ff:0x7761cc))
    }
    var library: LibrarySnapshot { libraryView }
    private(set) var tracks: [Track] = []
    private(set) var stagedIDs = Set<String>()
    func availableLocally(_ id:String) -> Bool { downloadIDs.contains(id) || stagedIDs.contains(id) || karaokeSourceIDs.contains(id) }
    private func updateStagedIDs(_ ids:Set<String>) {
        guard ids != stagedIDs else { return }
        stagedIDs = ids
        // Online search/discovery is independent of which tracks have been
        // speculatively cached. Do not rebuild its indexes on each preload.
        if isOffline{
            rankedSearchCache=[:];groupedSearchCache=[:];featuredSearchCache=[:]
            graphCacheOffline=nil;discoveryRevision=UUID()
        }
    }
    var favorites: [Track] { library.favorites.compactMap { byID[$0] } }
    var playlists: [Playlist] { orderedPlaylists }
    var downloaded: [Track] { tracks.filter { downloadIDs.contains($0.id) } }
    var recents: [Track] { recentIDs.compactMap { byID[$0] } }
    var canBack: Bool { !history.isEmpty }
    func track(_ id: String) -> Track? { byID[id] }
    func playlist(_ id: String) -> Playlist? { playlistByID[id] }
    func mixIndex(_ playlist:Playlist)->PlaylistMixPairIndex{
        if let cached=playlistMixIndexes[playlist.id]{return cached}
        let value=playlist.mixIndex;if playlistMixIndexes.count>=32{playlistMixIndexes.removeAll(keepingCapacity:true)};playlistMixIndexes[playlist.id]=value;return value
    }
    func items(_ playlist: Playlist) -> [Track] { playlist.trackIDs.compactMap { byID[$0] } }
    func playlistTiles(_ playlist:Playlist)->[Track]{
        var seen=Set<String>(),tiles:[Track]=[]
        for id in playlist.trackIDs{
            guard let row=byID[id],row.coverKey != nil || row.cover != nil,seen.insert(row.coverKey ?? row.albumKey).inserted else{continue}
            tiles.append(row);if tiles.count==4{break}
        }
        return tiles
    }
    // Separate routing/layout events from progress, timers and statistics.
    private func signal<P:Publisher>(_ publisher:P)->AnyPublisher<Void,Never> where P.Failure==Never{
        publisher.dropFirst().map{_ in ()}.eraseToAnyPublisher()
    }
    lazy var artworkChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($account.map{$0?.id}.removeDuplicates()),signal($theme.removeDuplicates()),
        signal($paletteID.removeDuplicates()),signal($coverColors.removeDuplicates()),
        signal($offlinePrefs.map{$0.offlineOnly}.removeDuplicates()),signal($missingNetwork.removeDuplicates()),
        signal($artworkRecoveryRevision.removeDuplicates())
    ]).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var settingsChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($account.removeDuplicates()),signal($config.removeDuplicates()),signal($approvals),
        signal($socialDirectory.removeDuplicates()),signal($socialBusy.removeDuplicates()),signal($busy.removeDuplicates()),
        signal($syncStatus.removeDuplicates()),signal($storeEnabled.removeDuplicates()),
        signal($offlinePrefs.map{$0.offlineOnly}.removeDuplicates()),signal($missingNetwork.removeDuplicates()),
        signal($annualPreview.removeDuplicates()),signal($animatedArtworkEnabled.removeDuplicates())
    ]).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var offlineSettingsChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($downloadIDs),signal($downloadQueue),signal($catalog),signal($libraryRevision),
        signal($missingNetwork.removeDuplicates()),signal($account.map{$0?.id}.removeDuplicates()),
        signal($constrainedMemory.removeDuplicates()),
        NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification).map{_ in ()}.eraseToAnyPublisher(),
        NotificationCenter.default.publisher(for:Notification.Name.NSProcessInfoPowerStateDidChange).map{_ in ()}.eraseToAnyPublisher()
    ]).throttle(for:.milliseconds(350),scheduler:RunLoop.main,latest:true).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var cloudChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($downloadQueue),signal($downloadProgress),signal($karaokeSourceID.removeDuplicates()),
        signal($busy.removeDuplicates()),signal($scanningFolder.removeDuplicates()),signal($catalogMutation.removeDuplicates()),
        signal($approvalBusy.removeDuplicates()),signal($playlistCoverBusy.removeDuplicates()),
        signal($recommendationWorking.removeDuplicates()),signal($lyricsLoading.removeDuplicates()),signal($sidebarLyricsLoading.removeDuplicates()),signal($selectionBusy.removeDuplicates()),
        signal($selectionSaving.removeDuplicates()),signal($statsStatus.removeDuplicates()),signal($socialBusy.removeDuplicates()),
        signal($librarySyncWorking.removeDuplicates()),signal($journal.map{$0.pending.count}.removeDuplicates()),
        signal($spotifyImportActivity),signal($missingNetwork.removeDuplicates()),signal($offlinePrefs.map{$0.offlineOnly}.removeDuplicates()),
        signal($account.map{$0?.id}.removeDuplicates())
    ]).throttle(for:.milliseconds(250),scheduler:RunLoop.main,latest:true).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var transportChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($remoteDeviceLabel.removeDuplicates()),signal($expandedPlayer.removeDuplicates()),
        signal($lyricsSidebar.removeDuplicates()),signal($queueSidebar.removeDuplicates()),signal($account.map{$0?.id}.removeDuplicates()),
        signal($socialDirectory.removeDuplicates()),signal(share.$snapshot.map{($0?.room?.host ?? "")+"|"+($0?.room?.mode.rawValue ?? "")}.removeDuplicates())
    ]).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var layoutChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($catalog),signal($local),signal($libraryRevision),signal($downloadIDs),
        signal($automaticDownloads.removeDuplicates()),signal($recentIDs),signal($homeRecents),
        signal($account.removeDuplicates()),signal($config.removeDuplicates()),signal($online.removeDuplicates()),
        signal($busy.removeDuplicates()),signal($catalogMutation.removeDuplicates()),signal($playlistCoverBusy),
        signal($homeLayout),signal($linked),signal($linkedBusy),signal($searchHistory),
        signal($folderName),signal($scanningFolder),signal($provider),signal($spotify),signal($spotifyID),
        signal($storeEnabled),signal($theme),signal($paletteID),signal($coverColors),
        signal($offlinePrefs.map{$0.offlineOnly}.removeDuplicates()),signal($missingNetwork.removeDuplicates()),
        signal($shareTarget),signal($bookmarkTrack),signal($socialDirectory.removeDuplicates()),signal($selections),
        signal(share.$snapshot.map{$0?.room?.party != nil}.removeDuplicates()),signal($unreadChats),signal($approvals),
        signal($discoveryRevision),signal($listening.map{$0.rows.count}.removeDuplicates())
    ]).throttle(for:.milliseconds(180),scheduler:RunLoop.main,latest:true).receive(on:RunLoop.main).eraseToAnyPublisher()
    lazy var navigationChanges:AnyPublisher<Void,Never> = Publishers.MergeMany([
        signal($route.removeDuplicates()),signal($search.removeDuplicates())
    ]).receive(on:RunLoop.main).eraseToAnyPublisher()
    func album(_ key: String) -> [Track] {
        if let cached=albumCache[key]{return cached}
        let result=tracks.filter { $0.albumKey == key }.sorted {
            if ($0.discNumber ?? 1) != ($1.discNumber ?? 1) { return ($0.discNumber ?? 1) < ($1.discNumber ?? 1) }
            if ($0.trackNumber ?? 0) != ($1.trackNumber ?? 0) { return ($0.trackNumber ?? 0) < ($1.trackNumber ?? 0) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        if albumCache.count>=128{albumCache.removeAll(keepingCapacity:true)}
        albumCache[key]=result
        return result
    }
    func artist(_ key: String) -> [Track] {
        if let cached=artistCache[key]{return cached}
        let result=tracks.filter{([$0.artist]+($0.artists ?? [])).contains{$0.folded==key}}
        if artistCache.count>=64{artistCache.removeAll(keepingCapacity:true)}
        artistCache[key]=result
        return result
    }
    // Explicit desktop transport action only. Never invoke from play/restore,
    // navigation, artwork, track changes, or lyrics.
    func openExpandedPlayer() {
        guard player.track != nil else{return}
        // The native expanded player owns its own cancellable lyric request.
        lyricsTask?.cancel();lyricsTask=nil;lyricEpoch=UUID();lyricsLoading=false
        sidebarLyricToken=nil;sidebarLyricPreview=nil;sidebarLyricsLoading=false
        expandedPlayer=true
    }
    func closeExpandedPlayer(){expandedPlayer=false}
    func setLyricsSidebar(_ open:Bool){
        if open && queueSidebar{closeQueue()}
        guard lyricsSidebar != open else{return}
        if open{lyricsTask?.cancel();lyricsTask=nil;lyricEpoch=UUID();lyricsLoading=false}
        else{sidebarLyricToken=nil;sidebarLyricPreview=nil;sidebarLyricsLoading=false}
        var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
        withTransaction(transaction){lyricsSidebar=open}
    }
    func beginSidebarLyrics(_ token:UUID){
        guard lyricsPanelVisible else{return}
        sidebarLyricToken=token;sidebarLyricPreview=nil
        if !sidebarLyricsLoading{sidebarLyricsLoading=true}
    }
    func presentSidebarLyrics(_ token:UUID,trackID:String,rows:[LyricLine]){
        guard sidebarLyricToken==token,lyricsPanelVisible else{return}
        sidebarLyricPreview=(trackID,rows)
        if sidebarLyricsLoading{sidebarLyricsLoading=false}
    }
    func endSidebarLyrics(_ token:UUID,clear:Bool){
        guard sidebarLyricToken==token else{return}
        if clear{sidebarLyricToken=nil;sidebarLyricPreview=nil}
        if sidebarLyricsLoading{sidebarLyricsLoading=false}
    }
    func scrubLyricRows(trackID:String?)->[LyricLine]{
        if lyricsPanelVisible,let preview=sidebarLyricPreview,preview.trackID==trackID{return preview.rows}
        return lyricsTrackID==trackID ? lyricsDisplay:[]
    }
    func navigate(_ next: Route, topLevel: Bool = false) {
        if route == next { return }
        if topLevel { history = [] } else { history.append(route);if history.count>64{history.removeFirst(history.count-64)} }
        route = next
    }
    func back() { if let previous = history.popLast() { route = previous } }
    func toggleQueue(){if queueSidebar{closeQueue()}else{openQueue()}}
    func openQueue(){
        guard !queueSidebar else{return}
        sidebarLyricToken=nil;sidebarLyricPreview=nil;sidebarLyricsLoading=false
        queueSidebar=true
        refillRecommendations(allowPaused:true)
    }
    func closeQueue(){queueSidebar=false}
    func startup() async {
        if client != nil || account != nil { return }
        do {
            let deploymentStore = OfflineStore(root: root)
            if let c = try deploymentStore.read(Deployment.self, name: "deployment") {
                let validated = try c.validated()
                config = validated
                let cloud = try CloudClient(config: validated, vault: KeychainVault(config: validated))
                client = cloud
                if let member = try await cloud.restore() {
                    activate(member, config: validated)
                    refresh()
                } else { loadDisk() }
            } else { loadDisk() }
        } catch { notification = error.localizedDescription; loadDisk() }
        scheduleAutoSync()
    }
    private func scheduleAutoSync() {
        autoSync?.cancel();libraryPoll?.cancel()
        libraryPoll=Task{[weak self] in
            while !Task.isCancelled{
                guard let self else{return}
                if self.account != nil,!self.isOffline,self.syncTask==nil,let client=self.client,
                   self.windowVisible || self.player.wantsLocalPlayback{
                    let epoch=self.generation
                    if !self.journal.pending.isEmpty{self.sync()}
                    else if (try? await client.libraryHasChanges())==true,self.generation==epoch,!self.isOffline{self.sync()}
                }
                do{try await Task.sleep(for:.seconds(8),tolerance:.seconds(1))}catch{return}
            }
        }
        autoSync = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { break }
                if let self, self.account != nil { self.sync();self.syncStats();self.applyCatalogApprovals() }
            }
        }
    }
    func configure(_ proposed: Deployment) throws {
        let validated = try proposed.validated()
        if account != nil, let config,
           config.supabaseUrl != validated.supabaseUrl || config.workerUrl != validated.workerUrl || config.ownerId != validated.ownerId {
            throw NoiseError.invalidConfiguration("Cierra sesión antes de cambiar de despliegue.")
        }
        if account != nil, validated == config { return }
        guard account == nil else { throw NoiseError.invalidConfiguration("Cierra sesión antes de cambiar la configuración.") }
        let cloud = try CloudClient(config: validated, vault: KeychainVault(config: validated))
        try OfflineStore(root: root).write(validated, name: "deployment")
        config = validated; client = cloud
    }
    func importConfiguration(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let config = try Deployment.importJSON(Data(contentsOf: url))
        try configure(config)
    }
    func signIn(email: String, password: String) async throws {
        guard account == nil, let client, let config else { throw NoiseError.noSession }
        let epoch = generation
        let member = try await client.signIn(email: email, password: password)
        guard generation == epoch, self.config == config else { throw NoiseError.changedAccount }
        resetWork()
        activate(member, config: config)
        refresh()
    }
    func signOut() async {
        guard let client else { return }
        do {
            share.rememberAbandon();try await client.signOut()
            resetWork()
            account = nil; catalog = []; recentIDs = []; installJournal(LibraryJournal()); downloadIDs = []
            store = OfflineStore(root: root.appendingPathComponent("guest"))
            loadDisk(); syncStatus = "Modo local"; online = false
            route = .home; history = []
        } catch { notification = error.localizedDescription }
    }
    private func resetWork() {
        flushListening();finishPendingStateWrites();listenTracker=ListeningTracker()
        share.stop(markHost:true);friendActivity.stop();inbox.stop();importer.stop();importGenres.stop();telegram.suspend();karaokeRelay.stop()
        socialRefreshTask?.cancel();socialRefreshTask=nil;socialDirectory=nil;socialBusy=false;socialError=nil;socialFetched = .distantPast;socialPending=false
        generation = UUID()
        listeningWritePending=false;lastListeningWrite = .distantPast
        resumeConnectivityTask?.cancel();resumeConnectivityTask=nil;lastResumeCheck = .distantPast
        deltaTask?.cancel();deltaTask=nil;approvedIDs=[];catalogNeedsFullRefresh=false;catalogMutation=false
        selections=[:];selectionBusy=[];selectionSaving=[];selectionOrder=[];searchIndex=MusicSearchIndex([]);rankedSearchCache=[:];groupedSearchCache=[:];featuredSearchCache=[:]
        homeRecents=HomeRecents();searchHistoryTask?.cancel();searchHistoryTask=nil;searchHistory=SearchHistory();search=""
        cancelStage();cancelKaraokeSource();karaokeSourceIDs=[];stageTask=nil;stageKey=nil;stageEpoch=UUID();stageRetry=[:];stageWindowKey=nil;stagePruneKey=nil;stagePruneRetry = .distantPast
        approvalTask?.cancel();approvalTask=nil;approvalBusy=false;approvalStatus="";approvals=nil;shareTarget=nil;bookmarkTrack=nil;linked=[];linkedBusy=false;linkedAt = .distantPast
        stopDeviceLoop();preview.stop(resume:false);storeEnabled=false;spotify=nil;spotifyID="";provider = .automatic
        cancelRecommendations();djPreferences=DJPreferences();djCredentialReady=false;graphCache=nil;graphCacheOffline=nil;discoveryRevision=UUID();autoplayTuning=AutoplayTuning();capsule=nil
        loadTask?.cancel(); loadTask = nil; syncTask?.cancel(); syncTask = nil;librarySyncWorking=false;spotifyImportActivity=nil;statsTask?.cancel();statsTask=nil; lyricsTask?.cancel(); folderTask?.cancel()
        downloadWakeTask?.cancel();downloadWakeTask=nil;downloadTasks.values.forEach { $0.cancel() }; downloadTasks = [:]; downloadQueue=DownloadQueue();automaticDownloads=AutomaticDownloads();downloadProgress=[:];downloadProgressUpdate=[:];offlinePrefs=OfflinePreferences();installLyrics(nil);lyricsDownloaded=false;lyricPrefs=LyricPreferences();lyricsSession=[:];lyricEpoch=UUID();lyricsTrackID=nil;sidebarLyricToken=nil;sidebarLyricPreview=nil;sidebarLyricsLoading=false
        coverColors=[];playlistCoverBusy=[];imageWork.cancelAll(); imageMemory.removeAllObjects()
        tracks=[];stagedIDs=[];byID=[:];albumCache=[:];artistCache=[:];downloadManifest = [];manifestByID=[:]
        player.stop();closeExpandedPlayer();listening=ListeningJournal();listeningRevision &+= 1;listeningCutoff=nil;sessions=ListeningSessions();statsStatus="Local";busy = false; scanningFolder = false
    }
    private func activate(_ member: Member, config: Deployment) {
        account = member
        local = []; folderName = ""
        catalog = []; installJournal(LibraryJournal()); recentIDs = []; downloadIDs = []
        store = OfflineStore.scoped(root: root, deployment: config, userID: member.id)
        loadDisk(); syncStatus = isOffline ? "Modo sin conexión":"Biblioteca local";pumpDownloads();if !isOffline{startDeviceLoop();friendActivity.start();share.start();inbox.start();importer.check();importGenres.pump();telegram.reconnectIfNeeded();karaokeRelay.start();scheduleSocialRefresh()}
    }
    private func loadDisk() {
        importer.configure(self)
        importGenres.configure(disk:store,context:{[weak self] in
            guard let self,!self.isOffline,!self.catalogMutation,let client=self.socialClient,let uid=self.account?.id else{return nil}
            return (client,uid)
        },onIndexed:{[weak self] id in
            guard let self,self.catalog.contains(where:{$0.id==id}) else{return}
            self.receiveCatalogApproval([id])
        })
        telegram.configure(self)
        inbox.configure(self)
        karaoke.configure(root:root,store:store)
        karaokeRelay.configure(self)
        karaoke.onPreparedChange = { [weak self] in self?.karaokeRelay.changed() }
        let layout = (try? store.read(HomeLayout.self,name:"home-layout")) ?? HomeLayout()
        homeLayout = HomeLayout(order:layout.order,hidden:layout.hidden)
        artistPhotos=ArtistPhotoService(store:store)
        motionCache=MotionArtworkCache(root:store.root)
        do {
            if account != nil {
                socialDirectory=(try? store.read(SocialDirectory.self,name:"friends")).flatMap{$0.profile.id==account?.id ? $0:nil}
                catalog = try store.read([Track].self, name: "catalog") ?? []
                downloadManifest = try store.read([Track].self, name: "download-manifest") ?? []
                downloadQueue=try store.read(DownloadQueue.self,name:"download-queue") ?? DownloadQueue()
                automaticDownloads=(try? store.read(AutomaticDownloads.self,name:"automatic-downloads")) ?? AutomaticDownloads()
                offlinePrefs=try store.read(OfflinePreferences.self,name:"offline-preferences") ?? OfflinePreferences()
                downloadQueue.restored()
                for job in downloadQueue.jobs where store.audio(job.track,source:job.source) != nil{
                    downloadManifest.removeAll{$0.id==job.id};downloadManifest.append(job.track)
                }
                try store.write(downloadManifest,name:"download-manifest")
                downloadQueue.removeCompleted(store.downloadedIDs(downloadManifest))
                try store.write(downloadQueue,name:"download-queue")
            }
            if account == nil {offlinePrefs=(try? store.read(OfflinePreferences.self,name:"offline-preferences")) ?? OfflinePreferences()}
            if account == nil,let saved=try? store.read(LocalFolderSnapshot.self,name:"local-folder") {
                folderName=URL(fileURLWithPath:saved.path).lastPathComponent
                let epoch=generation
                folderTask?.cancel()
                scanningFolder=true
                folderTask=Task { [weak self] in
                    let job=Task.detached(priority:.userInitiated){saved.availableTracks()}
                    let tracks=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
                    guard let self,!Task.isCancelled,self.generation==epoch,self.account==nil else{return}
                    self.local=tracks;self.rebuildIndex();self.scanningFolder=false
                    if self.player.track==nil,let snapshot=try? self.store.read(PlaybackSnapshot.self,name:"playback"){
                        self.restorePlayback(snapshot)
                    }
                }
            }
            lyricPrefs=try store.read(LyricPreferences.self,name:"lyric-preferences") ?? LyricPreferences()
            djPreferences=try store.read(DJPreferences.self,name:"dj-preferences") ?? DJPreferences()
            provider = (try? store.read(CatalogProvider.self,name:"catalog-provider")) ?? .automatic
            spotifyID = (try? store.read(String.self,name:"spotify-id")) ?? ""
            if account != nil, !spotifyID.isEmpty, (try? store.read(Bool.self,name:"spotify-linked")) == true {
                spotify = SpotifyCatalog(scope:store.root.lastPathComponent,client:spotifyID)
            }
            storeEnabled=try store.read(Bool.self,name:"store-enabled") ?? false
            refreshDJCredential()

            autoplayTuning=(try store.read(AutoplayTuning.self,name:"autoplay-tuning") ?? AutoplayTuning()).normalized
            installJournal(try store.read(LibraryJournal.self, name:"library") ?? LibraryJournal())
            listening=try store.read(ListeningJournal.self,name:"listening") ?? ListeningJournal()
            listening.retainCurrentCycles();listeningCutoff=AnnualWindow.cutoff();listeningRevision &+= 1
            sessions=try store.read(ListeningSessions.self,name:"sessions") ?? ListeningSessions()
            try store.write(listening,name:"listening")
            recentIDs = try store.read([String].self, name: "recents") ?? []
            homeRecents=(try? store.read(HomeRecents.self,name:"home-recents")) ?? HomeRecents()
            searchHistory=(try? store.read(SearchHistory.self,name:"search-history")) ?? SearchHistory()
            player.audioPreferences=(try store.read(NativeAudioPreferences.self,name:"audio-preferences") ?? NativeAudioPreferences()).normalized
            rebuildIndex()
            if let saved = try store.read(PlaybackSnapshot.self, name: "playback") {
                restorePlayback(saved)
            }
        } catch { notification = "No se pudo leer la copia local: " + error.localizedDescription }
    }
    private func restorePlayback(_ saved:PlaybackSnapshot) {
        if isOffline || account == nil {
            let ids = Set(byID.values.lazy.filter { $0.isLocal || self.availableLocally($0.id) }.map(\.id))
            if let filtered=saved.resuming(in:ids) { player.restore(filtered,tracks:byID) }
        } else { player.restore(saved,tracks:byID) }
    }
    private func rebuildIndex() {
        albumCache=[:];artistCache=[:]
        graphCache=nil;graphCacheOffline=nil;discoveryRevision=UUID()
        if account == nil {
            tracks = local
        } else {
            let known = Set(catalog.map(\.id))
            tracks = catalog + downloadManifest.filter { !known.contains($0.id) && store.audio($0) != nil }
        }
        searchIndex=MusicSearchIndex(tracks,previous:searchIndex);rankedSearchCache=[:];groupedSearchCache=[:];featuredSearchCache=[:]
        manifestByID=Dictionary(downloadManifest.map{($0.id,$0)},uniquingKeysWith:{_,new in new})
        byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        downloadIDs=store.downloadedIDs(tracks+downloadManifest)
        karaokeSourceIDs=karaokeSourceStore.downloadedIDs(tracks)
        if account != nil, isOffline { updateStagedIDs(stageStore.downloadedIDs(tracks)) }
        if !tracks.isEmpty { karaoke.pump();refillRecommendations() }
    }
    func catalogPrivileges() async throws -> CatalogPrivileges {
        guard let client,account != nil,!isOffline else { throw NoiseError.noSession }
        let epoch=generation
        let result=try await client.catalogPrivileges()
        guard generation==epoch,!isOffline else { throw NoiseError.changedAccount }
        return result
    }
    func bucketUsage()async throws->BucketUsage{
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        let epoch=generation
        let result=try await client.bucketUsage(expectedUID:uid)
        guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
        return result
    }
    func databaseUsage()async throws->DatabaseUsage{
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        let epoch=generation
        let result=try await client.databaseUsage(expectedUID:uid)
        guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
        return result
    }
    private func startCatalogMaintenance()throws->(CloudClient,String,UUID){
        guard let client,let uid=account?.id,!isOffline,!catalogMutation,loadTask==nil,deltaTask==nil,
              downloadTasks.isEmpty,importer.progress==nil,!importer.adding,!importGenres.active else{throw NoiseError.conflict}
        catalogMutation=true;cancelStage();cancelKaraokeSource()
        return (client,uid,generation)
    }
    private func endCatalogMaintenance(_ epoch:UUID){
        guard generation==epoch else{return}
        catalogMutation=false;applyCatalogApprovals();pumpDownloads();importer.pump();importGenres.pump();karaoke.pump()
    }
    private func commitCatalogChanges(_ rows:[Track]) throws{
        guard !rows.isEmpty else{return}
        let updates=Dictionary(rows.map{($0.id,$0)},uniquingKeysWith:{_,new in new})
        let next=catalog.map{updates[$0.id] ?? $0}
        var manifest=downloadManifest
        for i in manifest.indices{
            guard let updated=updates[manifest[i].id] else{continue}
            let previous=manifest[i]
            var retained=updated.withoutEphemeralCover()
            // Existing original/96 kbps downloads must remain playable even
            // after the cloud has replaced or renamed its source.
            for (quality,source) in previous.sources where store.audio(previous,source:source) != nil{
                if !retained.sources.values.contains(source){retained.sources[retained.sources[quality]==nil ? quality:"local-"+quality]=source}
            }
            manifest[i]=retained
        }
        try store.write(next.map{$0.withoutEphemeralCover()},name:"catalog")
        try store.write(manifest,name:"download-manifest")
        catalog=next;downloadManifest=manifest;rebuildIndex()
        player.updateCatalogMetadata(updates)
    }
    func savedGenreSync()->GenreSyncJob?{try? store.read(GenreSyncJob.self,name:"genre-sync")}
    func discardGenreSync(){try? store.removeState(name:"genre-sync")}
    func continueGenreSync(_ saved:GenreSyncJob?,update:(GenreSyncJob,String)->Void)async throws->GenreSyncJob{
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        var job:GenreSyncJob
        if let saved{job=saved}
        else{
            let fresh=try await client.ownerCatalog(expectedUID:uid)
            guard generation==epoch else{throw NoiseError.changedAccount}
            job=GenreSyncJob(groups:GenreGroup.groups(fresh.filter{$0.genreIndexed != true && ($0.genres ?? []).isEmpty}))
            try store.write(job,name:"genre-sync")
        }
        let currentStore=store
        defer{if generation==epoch{try? currentStore.write(job,name:"genre-sync")}}
        let spotifyService=spotify
        var trySpotify=spotifyService != nil
        while job.cursor<job.groups.count{
            try Task.checkCancellation()
            guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
            let group=job.groups[job.cursor]
            update(job,group.album)
            var found:[String:JSONValue]=[:]
            if trySpotify,let spotifyService{
                do{found=try await spotifyService.verifiedGenreRows(group)}
                catch{trySpotify=false}
            }
            let missing=group.tracks.filter{found[$0.id]==nil}
            if !missing.isEmpty{
                do{
                    let rest=GenreGroup(id:group.id,album:group.album,artist:group.artist,single:group.single,tracks:missing)
                    found.merge(try await client.deezerGenre(rest,expectedUID:uid)){first,_ in first}
                }catch{
                    try Task.checkCancellation()
                    guard generation==epoch else{throw NoiseError.changedAccount}
                    job.failures.append(group.album+": "+error.localizedDescription)
                    if job.failures.count>30{job.failures.removeFirst()}
                    try store.write(job,name:"genre-sync");update(job,"Consulta pausada; reanuda cuando el proveedor esté disponible.")
                    return job
                }
            }
            guard generation==epoch,!Task.isCancelled else{throw NoiseError.changedAccount}
            job.rows.merge(found){_,new in new}
            job.missing+=max(0,group.tracks.count-found.count);job.cursor+=1
            if job.cursor%8==0 || job.finished{try store.write(job,name:"genre-sync")};update(job,group.album)
            if !job.finished{try await Task.sleep(for:.milliseconds(1250))}
        }
        return job
    }
    func publishGenreSync(_ job:GenreSyncJob)async throws->Int{
        guard job.finished else{throw NoiseError.conflict}
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        let fresh=try await client.ownerCatalog(expectedUID:uid)
        let previous=Dictionary(job.groups.flatMap(\.tracks).map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        let available=Set(fresh.filter{t in
            guard t.genreIndexed != true,(t.genres ?? []).isEmpty,let old=previous[t.id] else{return false}
            return CatalogMaintenancePlan.matchesOriginal(old,t)
        }.map(\.id))
        let rows=job.rows.filter{available.contains($0.key)}
        guard generation==epoch else{throw NoiseError.changedAccount}
        let count:Int
        if rows.isEmpty{count=0}
        else{count=try await client.publishGenreRows(rows,upload:false,expectedUID:uid)}
        guard generation==epoch else{throw NoiseError.changedAccount}
        discardGenreSync();catalogNeedsFullRefresh=true
        return count
    }
    func prepareLegacyMetadata(progress:(Int,Int)->Void)async throws->[MetadataChange]{
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        let rows=try await client.ownerCatalog(expectedUID:uid)
        var changes=CatalogMaintenancePlan.legacy(rows)
        let temp=store.root.appendingPathComponent("maintenance").appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:temp)}
        for i in changes.indices{
            try Task.checkCancellation()
            guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
            let t=changes[i].track
            if t.quality != "128",let source=t.sources["original"],(t.trackNumber ?? 0)==0 || t.albumArtist==nil || t.discNumber==nil{
                let scratch=OfflineStore(root:temp.appendingPathComponent(t.id))
                if let local=store.audio(t,source:source){
                    changes[i].edit=await LegacyCatalogTags.recover(local,edit:changes[i].edit)
                }else{
                    do{
                        let url=try await client.sign(source)
                        let file=try await scratch.download(t,url:url,source:source,maxBytes:256*1024*1024)
                        changes[i].edit=await LegacyCatalogTags.recover(file,edit:changes[i].edit)
                    }catch{ /* retain unknown tag values instead of fabricating them */ }
                }
                try? FileManager.default.removeItem(at:scratch.root)
            }
            progress(i+1,changes.count)
        }
        return changes
    }
    func bulkCatalog(_ planned:[MetadataChange],progress:(Int,Int)->Void)async throws->[String]{
        let (client,uid,epoch)=try startCatalogMaintenance()
        defer{endCatalogMaintenance(epoch)}
        let fresh=try await client.ownerCatalog(expectedUID:uid)
        guard generation==epoch else{throw NoiseError.changedAccount}
        let index=Dictionary(fresh.map{($0.id,$0)},uniquingKeysWith:{_,new in new})
        var updated:[Track]=[],errors:[String]=[]
        for (i,change) in planned.enumerated(){
            guard generation==epoch,!isOffline,!Task.isCancelled else{errors+=planned.dropFirst(i).map{$0.track.title+": sin conexión o cancelado."};break}
            defer{progress(i+1,planned.count)}
            guard let current=index[change.id],CatalogMaintenancePlan.matchesOriginal(change.track,current) else{errors.append(change.track.title+": cambió en el catálogo.");continue}
            do{updated.append(try await client.changeCatalogMetadata(current,edit:change.edit,expectedUID:uid))}
            catch{errors.append(change.track.title+": "+error.localizedDescription)}
            if updated.count>=20, generation==epoch{try commitCatalogChanges(updated);updated=[]}
        }
        guard generation==epoch else{throw NoiseError.changedAccount}
        try commitCatalogChanges(updated)
        return errors
    }
    func editAlbum(_ original:[Track],name:String?,cover:Data?,progress:(Int,Int)->Void)async throws->[String]{
        guard let first=original.first,original.allSatisfy({!$0.isLocal && $0.albumKey==first.albumKey})else{throw NoiseError.invalidFile}
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        let fresh=try await client.ownerCatalog(expectedUID:uid)
        guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
        let current=fresh.filter{$0.albumKey==first.albumKey}
        guard Set(current.map(\.id))==Set(original.map(\.id)) else{throw NoiseError.conflict}
        if let name{
            let key=(first.albumArtist ?? first.artist).folded+"\u{001F}"+name.folded
            guard key==first.albumKey || !fresh.contains(where:{$0.albumKey==key}) else{throw NoiseError.conflict}
        }
        let coverKey:String?
        if let cover{coverKey=try await client.ensureAlbumCover(cover,expectedUID:uid)}else{coverKey=nil}
        var updated:[Track]=[],errors:[String]=[]
        for (i,track) in current.enumerated(){
            guard generation==epoch,!isOffline,!Task.isCancelled else{errors+=current.dropFirst(i).map{$0.title+": sin conexión o cancelado."};break}
            defer{progress(i+1,current.count)}
            do{updated.append(try await client.editAlbumTrack(track,name:name,coverKey:coverKey,expectedUID:uid))}
            catch{errors.append(track.title+": "+error.localizedDescription)}
            if updated.count>=20,generation==epoch{try commitCatalogChanges(updated);updated=[]}
        }
        guard generation==epoch else{throw NoiseError.changedAccount}
        try commitCatalogChanges(updated)
        return errors
    }
    func lookupAlbum(_ rows:[Track],order:Bool,coverQuery:String?=nil)async throws->[AlbumRelease]{
        guard let first=rows.first,let uid=account?.id,let client,!isOffline,try await catalogPrivileges().owner else{throw NoiseError.unauthorized}
        let epoch=generation,album=order ? first.albumLabel:(coverQuery ?? first.albumLabel),artist=first.albumArtist ?? first.artist
        var found:[AlbumRelease]=[],lastError:Error?,successful=false
        for provider in (order ? ["itunes","deezer","musicbrainz"]:["deezer","itunes"]){
            try Task.checkCancellation();guard generation==epoch,!isOffline else{throw NoiseError.changedAccount}
            do{
                let page=try await client.releaseSearch(album:album,artist:artist,provider:provider,expectedUID:uid)
                successful=true
                let candidates=(page["releases"].array ?? []).compactMap{AlbumRelease($0,source:provider)}
                    .filter{order ? $0.isAlbum(album,artist:artist):$0.artwork != nil}
                    .sorted{abs($0.count-rows.count)<abs($1.count-rows.count)}
                if order{
                    for candidate in candidates.prefix(3){
                        try Task.checkCancellation()
                        try await Task.sleep(for:.milliseconds(provider=="itunes" ? 3100:1250))
                        do{
                            let raw=try await client.releaseSearch(album:album,artist:artist,provider:provider,release:candidate.rawID,expectedUID:uid)
                            if let release=AlbumRelease(raw,source:provider),release.isAlbum(album,artist:artist),!release.match(rows).isEmpty{found.append(release)}
                        }catch{lastError=error;if let e=error as? NoiseError,case .remote(429)=e{break}}
                    }
                    if found.contains(where:{$0.match(rows).count==rows.count}){break}
                }else{found+=candidates.prefix(12)}
            }catch{lastError=error}
        }
        guard generation==epoch,!Task.isCancelled else{throw NoiseError.changedAccount}
        if found.isEmpty,!successful,let lastError{throw lastError}
        return order ? found.sorted{$0.match(rows).count>$1.match(rows).count}:found
    }
    func ownerAlbumArtwork(_ url:String)async throws->Data{
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        let raw=try await client.ownerAlbumArtwork(url,expectedUID:uid)
        return try await Self.prepareCatalogImage(raw)
    }
    nonisolated static func prepareCatalogImage(_ data:Data)async throws->Data{
        try await Task.detached(priority:.utility){
            let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer{try? FileManager.default.removeItem(at:file)}
            try data.write(to:file,options:.atomic)
            return try CatalogArtwork.prepare(file)
        }.value
    }
    func optimizeCatalog(_ prior:Track,progress:@escaping @Sendable(Double)->Void)async throws{
        guard prior.id != player.track?.id,let source=prior.sources["original"] else{throw NoiseError.conflict}
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        let fresh=try await client.ownerCatalog(expectedUID:uid)
        guard generation==epoch,let t=fresh.first(where:{$0.id==prior.id}),CatalogMaintenancePlan.matchesOriginal(prior,t),
              !isOffline,t.duration*16000<24*1024*1024 else{throw NoiseError.conflict}
        let root=store.root.appendingPathComponent("maintenance").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer{try? FileManager.default.removeItem(at:root)}
        let temp=OfflineStore(root:root)
        let file:URL
        if let cached=store.audio(t,source:source){file=cached}
        else{
            let signed=try await client.sign(source)
            file=try await temp.download(t,url:signed,source:source,progress:{n in if let n{progress(n*0.25)}},maxBytes:512*1024*1024)
        }
        guard generation==epoch,!isOffline,!Task.isCancelled else{throw NoiseError.changedAccount}
        let result=try await client.optimizeOriginal(t,originalFile:file,encoded:root.appendingPathComponent("encoded.mp3"),expectedUID:uid,progress:{progress(0.25+$0*0.75)})
        guard generation==epoch else{throw NoiseError.changedAccount}
        try commitCatalogChanges([result]);progress(1)
    }
    func artistChoices(_ name:String,page:Int)async throws->JSONValue{
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        return try await client.artistChoices(name:name,page:page,expectedUID:uid)
    }
    func artistChoiceImage(_ name:String,choice:JSONValue)async throws->(Data,String,String){
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        let result=try await client.ownerArtistImage(name:name,choice:choice,expectedUID:uid)
        return (try await Self.prepareCatalogImage(result.0),result.1,result.2)
    }
    func publishArtistPhoto(_ name:String,data:Data,source:String,credit:String)async throws{
        guard let client,let uid=account?.id,!isOffline else{throw NoiseError.noSession}
        let epoch=generation
        try await client.saveArtistPhoto(name:name,data:data,source:source,credit:credit,expectedUID:uid)
        guard generation==epoch else{throw NoiseError.changedAccount}
        await artistPhotos.replaceCached(name,data:data)
        artistPhotoRevision=UUID()
    }
    func clearRemoteCatalog(confirmation:String,progress:@Sendable(Int)async->Void)async throws{
        guard confirmation=="LIMPIAR R2" else{throw NoiseError.invalidFile}
        let (client,uid,epoch)=try startCatalogMaintenance();defer{endCatalogMaintenance(epoch)}
        do{try await client.clearBucket(confirmation:confirmation,expectedUID:uid,progress:progress)}
        catch{if generation==epoch{catalogNeedsFullRefresh=true};throw error}
        guard generation==epoch else{throw NoiseError.changedAccount}
        var queue=downloadQueue
        for job in queue.jobs{queue.cancel(job.id)}
        _=saveQueue(queue)
        try store.write([Track](),name:"catalog")
        catalog=[];approvedIDs=[];catalogNeedsFullRefresh=false;rebuildIndex()
        // Deliberately retain the user's finished local copies and library.
        // They are the only playable versions after clearing R2.
        notification="R2 vacío. Se conservan las copias locales."
    }
    func mutateCatalog(_ song:Track,edit:CatalogMetadataEdit?) async throws {
        guard let client,let uid=account?.id,!isOffline,!catalogMutation,
              loadTask==nil,deltaTask==nil,catalog.contains(where:{$0.id==song.id}) else { throw NoiseError.conflict }
        let epoch=generation
        catalogMutation=true
        defer {
            endCatalogMaintenance(epoch)
        }
        let result:Track?
        if var edit {
            let key=edit.albumArtist.folded+"\u{001F}"+edit.album.folded
            if key != song.albumKey{
                edit.albumSourceID=catalog.first(where:{$0.id != song.id && $0.albumKey==key})?.id
            }
            result=try await client.changeCatalogMetadata(song,edit:edit,expectedUID:uid)
        }
        else { try await client.deleteCatalogTrack(song,expectedUID:uid); result=nil }
        guard generation==epoch else { throw NoiseError.changedAccount }
        if let result{
            try commitCatalogChanges([result])
            notification="Metadatos actualizados."
            return
        }
        var next=catalog
        do {
            next.removeAll{$0.id==song.id}
            // Retain previously downloaded music; do not start new transfers for a deleted remote object.
            cancelDownload(song.id)
            approvedIDs.remove(song.id)
        }
        catalog=next
        rebuildIndex()
        try store.write(next.map{$0.withoutEphemeralCover()},name:"catalog")
        notification="Canción eliminada del catálogo compartido. Se conservan las descargas locales."
    }
    private var deltaTask:Task<Void,Never>?
    private var approvedIDs=Set<String>()
    private var catalogNeedsFullRefresh=false
    @Published private(set) var catalogMutation=false
    func receiveCatalogApproval(_ ids:[String]) {
        approvedIDs.formUnion(ids.filter { UUID(uuidString:$0) != nil })
        if approvedIDs.count>1000 { approvedIDs=[];catalogNeedsFullRefresh=true }
        applyCatalogApprovals()
    }
    private func applyCatalogApprovals() {
        guard account != nil,!isOffline,let client,loadTask==nil,deltaTask==nil,!catalogMutation else { return }
        if catalogNeedsFullRefresh { refresh();return }
        guard !approvedIDs.isEmpty else { return }
        let epoch=generation
        let requested=Array(approvedIDs.sorted().prefix(20))
        approvedIDs.subtract(requested)
        deltaTask=Task { [weak self] in
            guard let self else { return }
            var succeeded=false
            defer {
                if generation==epoch {
                    if !succeeded { approvedIDs.formUnion(requested) }
                    deltaTask=nil
                    if succeeded || (!isOffline && Task.isCancelled) { applyCatalogApprovals() }
                }
            }
            do {
                let incoming=try await client.catalog(ids:requested)
                guard generation==epoch,!Task.isCancelled,!isOffline else { return }
                let existing=catalog,destination=store
                let arranged=try await Task.detached(priority:.utility){()throws->[Track] in
                    var next=Dictionary(existing.map{($0.id,$0)},uniquingKeysWith:{_,b in b})
                    for row in incoming{next[row.id]=row}
                    let sorted=next.values.sorted{($0.createdAt ?? "",$0.id)>($1.createdAt ?? "",$1.id)}
                    try destination.write(sorted.map{$0.withoutEphemeralCover()},name:"catalog")
                    return sorted
                }.value
                guard generation==epoch,!Task.isCancelled,!isOffline else{return}
                catalog=arranged;rebuildIndex();importer.markPublished(incoming.map(\.id));pumpDownloads();succeeded=true
            } catch {}
        }
    }
    func refresh() {
        guard account != nil, !isOffline, let client, loadTask == nil,deltaTask==nil,!catalogMutation else { return }
        let epoch = generation, currentStore = store
        let wasFullRefresh=catalogNeedsFullRefresh
        catalogNeedsFullRefresh=false
        busy = true
        sync();syncStats()
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch { busy = false; loadTask = nil; pumpDownloads(); if Task.isCancelled && !isOffline { refresh() } else if !catalogNeedsFullRefresh { applyCatalogApprovals() } } }
            do {
                try Task.checkCancellation()
                _ = try await client.verifyMembership()
                let progressModel = self
                try Task.checkCancellation()
                let remote = try await client.catalog { count in
                    await progressModel.reportCatalogProgress(count, epoch: epoch)
                }
                guard generation == epoch, !Task.isCancelled, !isOffline else { return }
                try await Task.detached(priority:.utility){
                    try currentStore.write(remote.map{$0.withoutEphemeralCover()},name:"catalog")
                }.value
                guard generation==epoch,!Task.isCancelled,!isOffline else{return}
                catalog = remote; rebuildIndex(); importer.markPublished(remote.map(\.id));online = true;pumpDownloads()
                if player.track == nil, let saved = try? currentStore.read(PlaybackSnapshot.self, name: "playback") {
                    restorePlayback(saved)
                }
                syncStatus = journal.pending.isEmpty ? "En línea" : "Cambios pendientes"
            } catch {
                if generation==epoch && wasFullRefresh { catalogNeedsFullRefresh=true }
                guard generation == epoch, !Task.isCancelled else { return }
                online = false; syncStatus = "Modo local"
                notification = "No se pudo actualizar el catálogo. Se mantiene la copia local."
            }
        }
    }
    private func reportCatalogProgress(_ count: Int, epoch: UUID) {
        if generation == epoch, !isOffline { syncStatus = "Catálogo · \(count) canciones" }
    }
    func isLiked(_ song: Track) -> Bool { favoriteIDs.contains(song.id) }
    func toggleFavorite(_ song: Track) {
        let removed=isLiked(song)
        edit(LibraryOperation(.favorite,target:song.id,flag:!removed))
        if removed,!isLiked(song),(account == nil)==song.isLocal {
            let d=ListeningDelta(track:song,day:ListeningDay.key(Date()),seconds:0,local:false,plays:0,loopMax:0,decision:.removedLikes,entry:UUID(),at:Date())
            recordListening([d])
        }
    }
    func openCapsule(_ summary:WrappedSummary){
        guard !summary.capsule.isEmpty else{return}
        capsule=summary;navigate(.capsule(summary.monthKey))
    }
    func saveCapsule(_ summary:WrappedSummary){
        guard capsule?.monthKey==summary.monthKey else{return}
        let ids=summary.capsule.map(\.id)
        guard !ids.isEmpty else{return}
        if let existing=playlists.first(where:{$0.name==summary.capsuleName && $0.trackIDs==ids}){
            navigate(.playlist(existing.id));return
        }
        let id=UUID().uuidString.lowercased()
        edit(LibraryOperation(.createCapsule,target:id,text:summary.capsuleName,trackIDs:ids))
        if playlist(id) != nil{navigate(.playlist(id))}
    }
    var bookmarks:[MusicBookmark]{library.bookmarks}
    func openBookmarks(_ song:Track){bookmarkTrack=song}
    func addBookmark(_ song:Track,time:Double,label:String) {
        let duration=player.track?.id==song.id && player.duration>0 ? player.duration:song.duration
        guard (account==nil)==song.isLocal,time.isFinite,time>=0,duration<=0 || time<duration else{notification="Selecciona una posición válida.";return}
        guard !bookmarks.contains(where:{$0.track==song.id && abs($0.time-time)<0.5}) else{notification="Ya existe un marcador en esa posición.";return}
        guard bookmarks.count<500 else{notification="Límite de 500 marcadores.";return}
        let row=MusicBookmark(track:song.id,time:time,label:label)
        guard row.valid else{return}
        edit(LibraryOperation(.addBookmark,target:row.id,bookmark:row))
        if bookmarks.contains(where:{$0.id==row.id}) {notification="Marcador guardado"}
    }
    func playBookmark(_ bookmark:MusicBookmark) {
        guard let song=track(bookmark.track) else{notification="Canción no disponible.";return}
        guard !share.active else{notification="Finaliza Nøise Share para reproducir un marcador.";return}
        guard !isOffline || song.isLocal || availableLocally(song.id) else{notification="Esta canción no está descargada.";return}
        let duration=player.track?.id==song.id && player.duration>0 ? player.duration:song.duration
        let position=max(0,min(bookmark.time,duration>0 ? max(0,duration-0.05):bookmark.time))
        bookmarkTrack=nil
        if player.track?.id==song.id {
            player.seek(position)
            player.playCommand()
        }else{
            cancelRecommendations()
            player.start([song],at:song.id,offset:position)
        }
    }
    func createPlaylist(_ name: String) {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        edit(LibraryOperation(.createPlaylist, target: UUID().uuidString.lowercased(), text: String(text.prefix(120))))
    }
    func edit(_ proposed: LibraryOperation, completion:((Bool)->Void)?=nil) {
        var operation = proposed
        if let p = playlist(operation.target) {
            if operation.action == .visibility {
                operation.created = max(operation.created.rounded(.down), (p.raw["visibilityUpdatedAt"].number ?? 0)+1)
            } else if operation.action == .pin {
                if operation.flag == true && playlists.filter({ $0.pinned && $0.id != p.id }).count >= 4 {
                    notification = "Puedes fijar hasta cuatro playlists."; completion?(false);return
                }
                operation.created = max(operation.created.rounded(.down), (p.raw["libraryOrder"]["pinAt"].number ?? 0)+1)
            }
        }
        var updated=journal,visible=libraryView
        visible.apply(operation)
        if operation.action == .mixPair,let key=operation.text,let plan=operation.mixPlan,
           visible.playlists.first(where:{$0.id==operation.target})?.mixIndex.storedPlan(key:key) != MixPlan(plan.raw){
            completion?(false);return
        }
        if account == nil {updated.base=visible}else{updated.pending.append(operation)}
        // Apply only the new operation. Never replay all pending edits or
        // encode the entire library on the UI actor after clicking Save.
        installJournal(updated,view:visible)
        persistLibrary(updated,completion:completion)
        if account != nil{
            syncStatus=isOffline ? "Cambios pendientes · sin conexión":"Cambios pendientes"
            sync()
            if [.favorite,.playlistAutomatic,.addTrack,.addTracks,.removeTrack,.deletePlaylist].contains(operation.action){pumpDownloads()}
        }
    }
    func sync() {
        guard account != nil, !isOffline, let client, syncTask == nil else { return }
        let epoch = generation
        librarySyncWorking=true
        syncTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch { syncTask = nil; librarySyncWorking=false; if Task.isCancelled && !isOffline { sync() } } }
            do {
                repeat {
                    guard generation == epoch, !Task.isCancelled, !isOffline else { return }
                    let pending = journal.pending
                    let snapshot = try await client.flush(pending)
                    guard generation == epoch, !Task.isCancelled, !isOffline else { return }
                    let acknowledged=Set(pending.map(\.id))
                    // Rebase remote changes outside the UI actor; retry the
                    // projection if a new edit arrived during the computation.
                    while true{
                        let serial=journalSerial
                        var updated=journal
                        updated.acknowledge(acknowledged,remote:snapshot)
                        let immutable=updated
                        let visible=await Task.detached(priority:.utility){immutable.view}.value
                        guard generation==epoch,!Task.isCancelled,!isOffline else{return}
                        if serial != journalSerial{continue}
                        installJournal(updated,view:visible)
                        persistLibrary(updated)
                        break
                    }
                    pumpDownloads()
                    online = true
                } while !journal.pending.isEmpty
                syncStatus = "En línea"
            } catch {
                guard generation == epoch, !Task.isCancelled else { return }
                online = false
                syncStatus = journal.pending.isEmpty ? "Biblioteca local" : "Cambios pendientes · sin sincronizar"
            }
        }
    }
    private func recordListening(_ deltas:[ListeningDelta]){
        guard !deltas.isEmpty else{return}
        let localOnly=account==nil
        let eligible=deltas.filter{$0.track.isLocal==localOnly}
        guard !eligible.isEmpty else{return}
        var stats=listening,localSessions=sessions
        for delta in eligible{stats.record(delta,allowLocal:localOnly);localSessions.record(delta,allowLocal:localOnly)}
        let cutoff=AnnualWindow.cutoff()
        if listeningCutoff != cutoff{stats.retainCurrentCycles();listeningCutoff=cutoff}
        listening=stats;listeningRevision &+= 1;sessions=localSessions
        listeningWritePending=true;persistListeningState(force:false)
        let status=localOnly ? "Estadísticas locales":"Cambios pendientes"
        if statsStatus != status{statsStatus=status}
    }
    private func persistListeningState(force:Bool){
        guard listeningWritePending,force || windowVisible || Date().timeIntervalSince(lastListeningWrite)>=15 else{return}
        listeningWritePending=false;lastListeningWrite=Date()
        enqueueState(listening,name:"listening")
        enqueueState(sessions,name:"sessions")
    }
    func flushListening(){let deltas=listenTracker.flush();recordListening(deltas);persistListeningState(force:true)}
    func syncStats(){
        guard !isOffline,let client,let uid=account?.id,statsTask==nil else{return}
        let epoch=generation,currentStore=store
        statsTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch{statsTask=nil;if Task.isCancelled && !isOffline{syncStats()}}}
            do{
                guard !Task.isCancelled,!isOffline else{return}
                statsStatus="Sincronizando"
                for _ in 0..<20{
                    guard !Task.isCancelled,!isOffline else{return}
                    let sent=listening.patch,version=listening.version
                    let answer=try await client.syncListeningStats(version:version,rows:sent,expectedUID:uid)
                    guard generation==epoch,account?.id==uid,!Task.isCancelled,!isOffline else{return}
                    // Merge arbitrarily large histories off-main. Rebase if a
                    // listening tick arrived while the worker was integrating.
                    var integrated=false
                    for _ in 0..<3{
                        let base=listening,serial=listeningRevision
                        let job=Task.detached(priority:.utility){()->ListeningJournal in
                            var updated=base
                            if let snapshot=answer.snapshot{updated.integrate(snapshot:snapshot,version:answer.version)}
                            else{updated.acknowledge(sent:sent,version:answer.version)}
                            updated.retainCurrentCycles();return updated
                        }
                        let updated=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
                        guard generation==epoch,account?.id==uid,!Task.isCancelled,!isOffline else{return}
                        if serial != listeningRevision{continue}
                        listening=updated;listeningRevision &+= 1;listeningCutoff=AnnualWindow.cutoff()
                        enqueueState(updated,name:"listening",store:currentStore);integrated=true;break
                    }
                    // Keep cumulative local counters intact. The next regular
                    // sync can merge them; never spin a full-history rebase.
                    guard integrated else{statsStatus="Cambios pendientes";return}
                    if listening.dirty.isEmpty || (answer.snapshot==nil && sent.count<250){break}
                }
                statsStatus=listening.dirty.isEmpty ? "Sincronizado":"Cambios pendientes"
            }catch{
                guard generation==epoch,!Task.isCancelled else{return}
                statsStatus="Estadísticas locales · sin sincronizar"
            }
        }
    }
    func saveImport(_ title: String, ids: [String], download: Bool) throws {
        guard account != nil, !ids.isEmpty else { throw NoiseError.invalidFile }
        let groups = ImportBatch.split(ids)
        var updated = journal
        var first: String?
        for (index, group) in groups.enumerated() {
            let name = String(title.prefix(110)) + (groups.count > 1 ? " · " + String(index+1) : "")
            if let existing = playlists.first(where: { $0.name == name && $0.trackIDs == group }) {
                first = first ?? existing.id
                continue
            }
            let id = UUID().uuidString.lowercased()
            updated.pending.append(LibraryOperation(.createImport,target:id,text:name,trackIDs:group))
            first = first ?? id
        }
        installJournal(updated)
        persistLibrary(updated)
        sync()
        if download { enqueueDownloads(ids.compactMap { track($0) }) }
        if let first { navigate(.playlist(first)) }
    }
    func setStoreEnabled(_ value:Bool){
        do{try store.write(value,name:"store-enabled");storeEnabled=value;if !value{preview.stop(resume:false)}}
        catch{notification="No se pudo guardar el ajuste de tienda."}
    }
    var globalCatalogIdentity:String?{
        guard let account,let config,storeEnabled else{return nil}
        return config.supabaseUrl+"|"+config.workerUrl+"|"+account.id+"|"+providerName+"|"+spotifyID
    }
    private var retrySpotifyAfter = Date.distantPast
    var globalCatalogScope:String?{online && !isOffline ? globalCatalogIdentity:nil}
    func storeSearch(kind:StoreKind,query:String,index:Int=0,continuing:String?=nil)async throws->StorePageResult{
        guard let client,account != nil,storeEnabled,!isOffline else{throw NoiseError.noSession}
        let epoch=generation
        let useSpotify = continuing.map { $0.hasPrefix("s") } ?? (provider == .spotify || (provider == .automatic && spotify != nil && Date() >= retrySpotifyAfter))
        if useSpotify {
            guard let spotify else { throw SpotifyFailure.login }
            do {
                let page = try await spotify.page(kind:kind, query:query, index:index)
                guard generation == epoch, self.spotify === spotify, storeEnabled, !isOffline else { throw NoiseError.changedAccount }
                return page
            } catch {
                try Task.checkCancellation()
                guard provider == .automatic, generation == epoch, self.spotify === spotify,
                      index == 0, storeEnabled, !isOffline else { throw error }
                retrySpotifyAfter = Date().addingTimeInterval(60)
            }
        }
        let value=try await client.deezerCatalog(path:kind == .track ? "search":"search/"+kind.rawValue,query:query,index:index)
        guard generation==epoch,storeEnabled,!Task.isCancelled else{throw NoiseError.changedAccount}
        return try StorePageResult(raw:value,kind:kind)
    }
    func storeCollection(_ item:StoreItem,index:Int=0)async throws->StorePageResult{
        guard let client,account != nil,storeEnabled,!isOffline,item.kind != .track else{throw NoiseError.invalidResponse}
        let epoch=generation,kind:StoreKind=item.kind == .artist ? .album:.track
        if item.id.hasPrefix("s") {
            guard let spotify else { throw SpotifyFailure.login }
            let page = try await spotify.page(kind:kind,index:index,context:item)
            guard generation == epoch, self.spotify === spotify, storeEnabled, !isOffline else { throw NoiseError.changedAccount }
            return page
        }
        let path=item.kind.rawValue+"/"+item.remoteID+(item.kind == .artist ? "/albums":"/tracks")
        let value=try await client.deezerCatalog(path:path,index:index)
        guard generation==epoch,storeEnabled,!Task.isCancelled else{throw NoiseError.changedAccount}
        return try StorePageResult(raw:value,kind:kind,context:item)
    }
    func startPreview(_ item:StoreItem){
        guard storeEnabled,account != nil,!isOffline,remoteDeviceLabel==nil,!share.active,item.preview != nil else{notification="Preview no disponible.";return}
        preview.start(item,main:player,canResume:{[weak self] in self?.account != nil && self?.remoteDeviceLabel==nil && self?.isOffline==false && self?.share.active==false})
    }
    private func gateDevice(_ action:String,track:Track?,position:Double)->Bool{
        if outgoingHandoff != nil && deviceSnapshot?.session?.device==deviceID && action != "pause"{return true}
        guard !isOffline,let snap=deviceSnapshot,snap.active(),snap.session?.device != deviceID else{
            if remoteDeviceLabel != nil{remoteDeviceLabel=nil;player.leaveRemoteDisplay();deviceCommands=[]}
            return false
        }
        guard ["select","enqueue","toggle","play","pause","next","prev","seek","shuffle","repeat"].contains(action)else{return true}
        if let track,track.isLocal{notification="Esta canción local no se puede controlar desde otro dispositivo.";return true}
        let packet:JSONValue = .object(["type":.string(action),"track":track.map{.string($0.id)} ?? .null,"position":.number(MixPlan.clamp(position,0,86400))])
        if deviceCommands.count<20{deviceCommands.append(("command",["p_command":packet]))}
        return true
    }
    func transferDeviceHere(){
        if let snap=deviceSnapshot,snap.supportsTransfer,let owner=snap.session?.device,snap.connected().contains(where:{$0.id==owner}){transferDevice(to:deviceID);return}
        guard remoteDeviceLabel != nil,let owner=deviceSnapshot?.session?.device,!deviceCommands.contains(where:{$0.0=="takeover"})else{return}
        deviceCommands.append(("takeover",["p_label":.string(Host.current().localizedName ?? "Mac"),"p_command":.object(["device":.string(owner)])]))
        deviceStatus="Transfiriendo…"
    }
    private func stopDeviceLoop(){
        deviceLoop?.cancel();deviceLoop=nil;playbackQueueLoop?.cancel();playbackQueueLoop=nil;accountQueueReplica.reset();roomQueueReplica.reset();queueAccountID=nil;queueRoomID=nil;displayedRemoteQueue=nil;deviceSnapshot=nil;remoteDeviceLabel=nil;deviceCommands=[];deviceSeen=[];deviceLastTransport=nil
        deviceLastPublish = .distantPast;deviceLastRead = .distantPast;deviceRetry = .distantPast;deviceStatus="";connectedDevices=[];activePlaybackDevice=nil;outgoingHandoff=nil
        player.leaveRemoteDisplay()
    }
    private func startDeviceLoop(){
        guard account != nil,!isOffline,deviceLoop==nil else{return}
        let epoch=generation
        deviceLoop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,generation==epoch,account != nil,!isOffline else{return}
                await deviceStep(epoch:epoch)
                let idle = (!windowVisible || presentation.lowPower) && !player.wantsLocalPlayback && remoteDeviceLabel==nil && !share.active && deviceCommands.isEmpty
                do{try await Task.sleep(for:.seconds(idle ? 6:1),tolerance:.milliseconds(idle ? 600:100))}catch{return}
            }
        }
        playbackQueueLoop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,generation==epoch,account != nil,!isOffline else{return}
                await syncPlaybackQueue(epoch:epoch)
                let idle = (!windowVisible || presentation.lowPower) && !player.wantsLocalPlayback && remoteDeviceLabel==nil && !share.active
                do{try await Task.sleep(for:.seconds(idle ? 6:1),tolerance:.milliseconds(idle ? 600:100))}catch{return}
            }
        }
    }
    private func updateDeviceDisplay(now:Date=Date()){
        let available=deviceSnapshot?.connected(now:now) ?? []
        if connectedDevices != available{connectedDevices=available}
        let active=deviceSnapshot?.active(now:now)==true ? deviceSnapshot?.session?.device:nil
        if activePlaybackDevice != active{activePlaybackDevice=active}
        if let snapshot=deviceSnapshot,let state=snapshot.session,snapshot.active(now:now),state.device != deviceID{
            if remoteDeviceLabel==nil{
                share.deviceTakenOver();preview.stop(resume:false);cancelRecommendations()
            }
            if remoteDeviceLabel != state.label{remoteDeviceLabel=state.label}
            player.applyRemoteDisplay(song:state.transport.track.flatMap{track($0)},state:state.transport,position:snapshot.position(now:now))
        }else if remoteDeviceLabel != nil{
            remoteDeviceLabel=nil;player.leaveRemoteDisplay();deviceCommands=[]
            if !receivingHandoff,let state=accountQueueReplica.remote{restorePlayback(state.snapshot(volume:player.volume,updatedMS:accountQueueReplica.remoteUpdatedMS));player.saveSnapshot(force:true)}
        }
    }
    private func deviceStep(epoch:UUID)async{
        guard generation==epoch,let client,let uid=account?.id,!isOffline else{return}
        let now=Date(),snapshot=deviceSnapshot,owner=snapshot?.session?.device==deviceID && snapshot?.active(now:now)==true
        updateDeviceDisplay(now:now)
        guard now>=deviceRetry else{return}
        var action:String,args:[String:JSONValue]=[:]
        let local=player.deviceTransport,elapsed=now.timeIntervalSince(deviceLastPublish)
        if !deviceCommands.isEmpty{(action,args)=deviceCommands.removeFirst()}
        else if owner,let pending=snapshot?.session?.commands.first{
            if pending.type=="transfer_out",(snapshot?.serverMS ?? 0)-pending.at<=30000{
                if outgoingHandoff?.0 != pending.id{player.pauseCommand();outgoingHandoff=(pending.id,local)}
                action="complete_transfer";args=["p_ack":.string(pending.id),"p_state":(outgoingHandoff?.1 ?? local).raw]
            }else if pending.type=="handoff",(snapshot?.serverMS ?? 0)-pending.at<=30000{
                if !deviceSeen.contains(pending.id){
                    guard let song=pending.track.flatMap({track($0)})else{return}
                    let pos=pending.position,start=song.duration>0 && pos>=song.duration-0.25 ? 0:pos
                    let saved=(try? await client.queueSync(device:deviceID,room:nil,expectedUID:uid))?.state
                    guard generation==epoch,!Task.isCancelled,deviceSnapshot?.session?.device==deviceID else{return}
                    remoteDeviceLabel=nil;player.leaveRemoteDisplay()
                    if let queue=saved?.aligned(to:song.id,position:start){
                        restorePlayback(queue.snapshot(volume:player.volume,position:start,updatedMS:accountQueueReplica.remoteUpdatedMS))
                        if pending.playing{player.playCommand()}
                    }else{player.start([song],at:song.id,play:pending.playing,offset:start)}
                    deviceSeen.insert(pending.id)
                }
                action="ack";args=["p_ack":.string(pending.id)]
            }else{
            if deviceSeen.insert(pending.id).inserted{
                if deviceSeen.count>128{deviceSeen=[pending.id]}
                if (snapshot?.serverMS ?? 0)-pending.at<=30000{
                    switch pending.type{
                    case "select":if let song=pending.track.flatMap({track($0)}){player.start([song],at:song.id)}
                    case "enqueue":if let song=pending.track.flatMap({track($0)}){player.enqueue(song)}
                    case "toggle":player.toggle()
                    case "play":player.playCommand()
                    case "pause":player.pauseCommand()
                    case "next":player.next()
                    case "prev":player.previous()
                    case "seek":player.seek(pending.position)
                    case "shuffle":player.toggleShuffle()
                    case "repeat":player.cycleRepeat()
                    default:break
                    }
                }
            }
            action="ack";args=["p_ack":.string(pending.id)]
            }
        }else if owner && local.changed(from:deviceLastTransport,elapsed:elapsed) && !player.loading{
            action="publish";args=["p_state":local.raw]
        }else if owner && player.wantsLocalPlayback && elapsed>=30{
            action="heartbeat";args=["p_state":local.raw]
        }else if !owner && remoteDeviceLabel==nil && player.wantsLocalPlayback{
            action="claim";args=["p_label":.string(Host.current().localizedName ?? "Mac")]
        }else if now.timeIntervalSince(deviceLastRead)>=10{
            action="snapshot"
        }else{return}
        do{
            args["p_label"] = .string(deviceLabel)
            let next=try await client.deviceControl(action:action,device:deviceID,args:args,expectedUID:uid)
            guard generation==epoch,!Task.isCancelled,!isOffline else{return}
            deviceSnapshot=next;deviceLastRead=Date();deviceStatus="";updateDeviceDisplay()
            if action=="ack",let sent=outgoingHandoff, next.session?.commands.contains(where:{$0.id==sent.0}) != true{outgoingHandoff=nil}
            if action=="complete_transfer",let sent=outgoingHandoff{
                outgoingHandoff=nil
                if next.session?.device==deviceID{if sent.1.playing{player.playCommand()};notification="El otro dispositivo ya no está conectado."}
            }
            if action=="publish" || action=="heartbeat"{deviceLastTransport=local;deviceLastPublish=now}
            if action=="takeover",let state=next.session,state.device==deviceID,next.active(){
                remoteDeviceLabel=nil;player.leaveRemoteDisplay()
                if let song=state.transport.track.flatMap({track($0)}){
                    let pos=next.position(),start=song.duration>0 && pos>=song.duration-0.25 ? 0:pos
                    let saved=(try? await client.queueSync(device:deviceID,room:nil,expectedUID:uid))?.state
                    guard generation==epoch,!Task.isCancelled else{return}
                    if let queue=saved?.aligned(to:song.id,position:start){
                        restorePlayback(queue.snapshot(volume:player.volume,position:start,updatedMS:accountQueueReplica.remoteUpdatedMS));player.playCommand()
                    }else{player.start([song],at:song.id,offset:start)}
                }
            }
        }catch{
            guard generation==epoch,!Task.isCancelled else{return}
            deviceRetry=Date().addingTimeInterval(5);deviceStatus="Control remoto sin conexión"
            if action=="command" || action=="takeover" || action=="transfer" || action=="complete_transfer"{notification="No se pudo enviar el control al otro dispositivo."}
        }
    }
    func chooseFolder() {
        guard account == nil, let folder = LocalMusic.chooseFolder() else { return }
        scanFolder(folder)
    }
    func rescanFolder(){
        guard account==nil,let saved=try? store.read(LocalFolderSnapshot.self,name:"local-folder") else{return}
        let folder=URL(fileURLWithPath:saved.path)
        guard FileManager.default.isReadableFile(atPath:folder.path) else{notification="La carpeta no está disponible. Conecta el disco o vuelve a elegirla.";return}
        scanFolder(folder)
    }
    private func scanFolder(_ folder:URL){
        let epoch = generation, currentStore=store
        folderTask?.cancel(); scanningFolder = true
        folderTask = Task { [weak self] in
            let result = await LocalMusic.scan(folder,store:currentStore)
            guard let self, generation == epoch, !Task.isCancelled, account == nil else { return }
            guard FileManager.default.isReadableFile(atPath:folder.path) else{
                scanningFolder=false;notification="Se perdió el acceso a la carpeta. Se conserva la biblioteca anterior.";return
            }
            do{
                try currentStore.write(LocalFolderSnapshot(path:folder.path,tracks:result),name:"local-folder")
            }catch{
                scanningFolder=false;notification="No se pudo guardar la carpeta local: "+error.localizedDescription;return
            }
            folderName=folder.lastPathComponent
            local = result; rebuildIndex(); scanningFolder = false
            if player.track == nil, let saved = try? store.read(PlaybackSnapshot.self, name: "playback") {
                restorePlayback(saved)
            }
            if result.isEmpty { notification = "No se encontraron audios compatibles en esta carpeta." }
        }
    }
    func clearFolder() {
        do{try store.removeState(name:"local-folder")}catch{notification="No se pudo desvincular la carpeta.";return}
        folderTask?.cancel(); player.stop(); scanningFolder = false; local = []; folderName = ""; rebuildIndex()
    }
    func play(_ song: Track, in rows: [Track], playlistID:String?=nil, wholeCollection:Bool=false) {
        var origin:String?
        if let playlistID,playlist(playlistID)?.trackIDs.contains(song.id)==true{origin=playlistID}
        else if case .playlist(let id)=route,playlist(id)?.trackIDs.contains(song.id)==true{origin=id}
        let individual:Bool
        switch route{case .home,.search,.songs,.recent,.library:individual=true;default:individual=false}
        let single=AutoplayQueuePolicy.individualSelection(contextIsIndividual:individual,wholeCollection:wholeCollection,playlist:origin != nil)
        let selected=single ? [song]:rows
        let queueRows=isOffline ? selected.filter{$0.isLocal || availableLocally($0.id)}:selected
        guard queueRows.contains(where:{$0.id==song.id})else{notification="Esta canción no está descargada. Desactiva el modo sin conexión para reproducirla.";return}
        cancelRecommendations()
        if let origin,playlist(origin)?.mixEnabled==true{player.shuffle=false}
        let albumOrigin:String?
        if case .album(let key)=route,key==song.albumKey{albumOrigin=key}else{albumOrigin=nil}
        player.start(queueRows,at:song.id,originPlaylist:origin,originAlbum:albumOrigin)
    }
    private func cancelRecommendations(){
        recommendationEpoch=UUID();recommendationTask?.cancel();recommendationTask=nil
        recommendationAnchor=nil;recommendationLastAttempt=nil;recommendationRetryAfter = .distantPast
        recommendationWorking=false;recommendationStatus=""
    }
    func setAutoplayTuning(_ tuning:AutoplayTuning){
        let next=tuning.normalized
        guard next != autoplayTuning else{return}
        autoplayTuning=next;enqueueState(next,name:"autoplay-tuning")
        if !player.flowMode{cancelRecommendations();player.clearAutomaticUpcoming();refillRecommendations(allowPaused:true)}
    }
    private var discoveryPool:[Track]{
        tracks.filter{track in
            (track.isLocal || track.source != nil) && (!isOffline || track.isLocal || availableLocally(track.id))
        }
    }
    func selection(_ name:String)->SearchSelection?{selections[name.folded]}
    func selectionRows(_ name:String)->[Track]{
        (selection(name)?.ids ?? []).compactMap{track($0)}.filter{
            $0.visible != false && ($0.isLocal || $0.source != nil) && (!isOffline || $0.isLocal || availableLocally($0.id))
        }
    }
    func generateSelection(_ name:String,regenerate:Bool=false)async{
        let key=name.folded
        guard !key.isEmpty,name.count<=250,!selectionBusy.contains(key),regenerate || selections[key]==nil else{return}
        selectionBusy.insert(key)
        let epoch=generation,revision=discoveryRevision,offline=isOffline,pool=discoveryPool
        defer{if generation==epoch{selectionBusy.remove(key)}}
        let stats=listening.rows,favorites=library.favorites,cached=graphCacheOffline==offline ? graphCache:nil
        let work=Task.detached(priority:.utility){()->(DiscoveryGraph,[String]) in
            let graph=cached ?? DiscoveryGraph(catalog:pool)
            return (graph,graph.selection(artist:name,stats:stats,favorites:favorites).map(\.id))
        }
        let (graph,ids)=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
        guard generation==epoch,revision==discoveryRevision,!Task.isCancelled else{return}
        graphCache=graph;graphCacheOffline=offline
        selections[key]=SearchSelection(name:name,ids:ids,saved:nil)
        selectionOrder.removeAll{$0==key};selectionOrder.insert(key,at:0)
        while selectionOrder.count>12{if let removed=selectionOrder.popLast(){selections.removeValue(forKey:removed)}}
    }
    func saveSelection(_ name:String)async{
        let key=name.folded
        guard let entry=selections[key],!entry.ids.isEmpty,!selectionSaving.contains(key)else{return}
        if let id=entry.saved,playlist(id) != nil{navigate(.playlist(id));return}
        selectionSaving.insert(key);let epoch=generation
        defer{if generation==epoch{selectionSaving.remove(key)}}
        let photo=await cachedArtistPhoto(entry.name)
        guard generation==epoch,selections[key]==entry,!Task.isCancelled else{return}
        let cover=SearchSelectionArt.savedCover(name:entry.name,photo:photo)
        if let cover,let bytes=PersonalCover.bytes(cover){_ = try? store.cacheArtwork(bytes,key:"personal:"+PersonalCover.reference(bytes))}
        let id=UUID().uuidString.lowercased(),title=String((entry.name+" · Nøise Selection").prefix(70))
        edit(LibraryOperation(.createSelection,target:id,text:title,trackIDs:entry.ids,cover:cover,description:"Selección personalizada de "+entry.name))
        guard playlist(id) != nil else{return}
        selections[key]?.saved=id
        if route == .selection(name){navigate(.playlist(id))}
    }
    var graphVersion:UUID{discoveryRevision}
    func startFlow(){
        guard !share.active else{notification="Termina Nøise Share para iniciar Flow.";return}
        guard remoteDeviceLabel==nil else{notification="Transfiere la reproducción a este Mac para iniciar Flow.";return}
        cancelRecommendations();computeRecommendations(startFlow:true)
    }
    func refillRecommendations(allowPaused:Bool=false){
        guard remoteDeviceLabel==nil,!share.guest,player.track != nil,
              player.wantsLocalPlayback || player.waitingForRecommendations || allowPaused else{return}
        guard player.reconcileRadioAnchor() else{return}
        let anchor=player.autoplayAnchorID ?? player.track?.id
        if recommendationTask != nil{
            guard recommendationAnchor != anchor else{return}
            cancelRecommendations()
        }
        let upcoming=player.playableUpcomingCount()
        let needed=AutoplayQueuePolicy.needed(enabled:autoplayTuning.enabled,flow:player.flowMode,
                    repeatOff:player.repeatMode == .off,moments:false,
                    manualUpcoming:player.hasManualUpcoming,playableUpcoming:upcoming)
        guard needed>0 else{return}
        let stamp=RecommendationAttempt(session:player.playbackSessionID,anchor:anchor,revision:discoveryRevision,order:player.queueOrderKey,tuning:autoplayTuning)
        guard stamp != recommendationLastAttempt || Date()>=recommendationRetryAfter else{return}
        recommendationLastAttempt=stamp;recommendationRetryAfter=Date().addingTimeInterval(12)
        computeRecommendations(startFlow:false,limit:needed)
    }
    private func computeRecommendations(startFlow:Bool,limit:Int=20){
        guard recommendationTask==nil else{return}
        let request=UUID();recommendationEpoch=request
        let epoch=generation,revision=discoveryRevision,session=player.playbackSessionID,offline=isOffline
        let graph=graphCacheOffline==offline ? graphCache:nil
        let catalog=tracks,localIDs=offline ? downloadIDs.union(stagedIDs).union(karaokeSourceIDs):[]
        let stats=listening.rows,favorites=library.favorites,recent=recentIDs,lists=playlists,tuning=autoplayTuning
        let flow=startFlow || player.flowMode,queue=player.queue,current=player.track
        let automatic=player.automaticIDs,at=player.index
        let blockedIDs=player.blockedAutomaticIDs
        let anchor=player.autoplayAnchorID.flatMap{track($0)} ?? current
        recommendationAnchor=anchor?.id
        let canRecycle=player.playableUpcomingCount(upTo:1)==0
        recommendationWorking=true;recommendationStatus="Preparando canciones…"
        // A skip may invalidate a request while the catalog is large. The
        // detached worker is cancellation-aware; it never builds the graph,
        // filters the catalog, or ranks candidates in the transport callback.
        let work=Task.detached(priority:.utility){()->(DiscoveryGraph?,[Track],Bool) in
            guard !Task.isCancelled else{return (nil,[],false)}
            let pool=catalog.filter{track in
                track.visible != false && (track.isLocal || track.source != nil) && (!offline || track.isLocal || localIDs.contains(track.id))
            }
            guard !pool.isEmpty,!Task.isCancelled else{return (nil,[],false)}
            let graph=graph ?? DiscoveryGraph(catalog:pool)
            guard !Task.isCancelled else{return (nil,[],false)}
            let upcoming=Array(queue.dropFirst(at+1)).filter{automatic.contains($0.id) && (!offline || $0.isLocal || localIDs.contains($0.id))}
            let blocked=startFlow ? Set<String>():Set(queue.map(\.id)).union(blockedIDs)
            let seeds:[Track]=startFlow ? []:(flow ? Array(queue.prefix(at+1).suffix(5)):Array(queue.filter{!automatic.contains($0.id)}.suffix(12)))
            if flow{
                let rows=graph.flow(stats:stats,favorites:favorites,recent:recent,playlists:lists,seeds:seeds,blocked:blocked,queue:startFlow ? []:upcoming,limit:limit)
                if !rows.isEmpty || startFlow || !canRecycle || Task.isCancelled{return (graph,rows,false)}
                let retryBlocked=Set(queue.dropFirst(max(0,at-11)).map(\.id)).union(blockedIDs)
                let retry=graph.flow(stats:stats,favorites:favorites,recent:recent,playlists:lists,seeds:seeds,blocked:retryBlocked,queue:upcoming,limit:limit)
                return (graph,retry,true)
            }
            guard let anchor else{return (graph,[],false)}
            let rows=graph.autoplay(anchor:anchor,stats:stats,favorites:favorites,recent:recent,playlists:lists,seeds:seeds,blocked:blocked,queue:upcoming,tuning:tuning,limit:limit)
            if !rows.isEmpty || Task.isCancelled{return (graph,rows,false)}
            let fallback=graph.autoplayFallback(anchor:anchor,stats:stats,favorites:favorites,recent:recent,blocked:blocked,queue:upcoming,tuning:tuning,limit:limit)
            if !fallback.isEmpty || !canRecycle || Task.isCancelled{return (graph,fallback,false)}
            // If no compatible new recording is left, permit genuinely older
            // played recommendations, never the current or a removed track.
            let retryBlocked=Set(queue.dropFirst(max(0,at-11)).map(\.id)).union(blockedIDs)
            let retry=graph.autoplay(anchor:current ?? anchor,stats:stats,favorites:favorites,recent:recent,playlists:lists,seeds:[],blocked:retryBlocked,queue:upcoming,tuning:tuning,limit:limit)
            return (graph,retry,true)
        }
        recommendationTask=Task{[weak self] in
            guard let self else{work.cancel();return}
            defer{
                if recommendationEpoch==request{
                    recommendationTask=nil;recommendationWorking=false;recommendationAnchor=nil
                }
            }
            let (built,rows,recycled)=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard generation==epoch,recommendationEpoch==request,!Task.isCancelled,player.playbackSessionID==session else{return}
            guard discoveryRevision==revision,isOffline==offline else{
                recommendationTask=nil;recommendationWorking=false;recommendationAnchor=nil
                if startFlow{computeRecommendations(startFlow:true,limit:limit)}else{refillRecommendations(allowPaused:true)}
                return
            }
            guard startFlow || flow || (player.autoplayAnchorID ?? player.track?.id)==anchor?.id else{
                recommendationTask=nil;recommendationWorking=false;recommendationAnchor=nil
                refillRecommendations(allowPaused:true);return
            }
            guard !share.guest,remoteDeviceLabel==nil else{return}
            if let built{graphCache=built;graphCacheOffline=offline}
            let valid=rows.compactMap{track($0.id)}.filter{$0.visible != false && (!isOffline || $0.isLocal || availableLocally($0.id))}
            guard !valid.isEmpty else{
                recommendationStatus=catalog.isEmpty ? "No hay música disponible.":"No hay más canciones compatibles.";return
            }
            recommendationStatus=""
            if startFlow{
                recommendationTask=nil;recommendationWorking=false;recommendationAnchor=nil
                player.start(valid,at:valid[0].id,flowMode:true)
            }else{
                guard player.repeatMode == .off,(flow || autoplayTuning.enabled) else{return}
                if !flow,player.hasManualUpcoming{return}
                let availableSlots=max(0,AutoplayQueuePolicy.target-player.playableUpcomingCount(upTo:AutoplayQueuePolicy.target))
                if availableSlots>0{player.appendAutomatic(Array(valid.prefix(availableSlots)),session:session,allowRecycled:recycled)}
            }
        }
    }
    private func djVault(_ provider:DJProvider)->AIServiceVault?{
        guard let config,let account else{return nil}
        return AIServiceVault(config:config,member:account.id,provider:provider)
    }
    private func refreshDJCredential(){djCredentialReady=(try? djVault(djPreferences.provider)?.read()) != nil}
    func setDJPreferences(_ value:DJPreferences){
        do{try store.write(value,name:"dj-preferences");djPreferences=value;refreshDJCredential()}
        catch{notification="No se pudieron guardar los ajustes de IA."}
    }
    func cachedNoiseData(_ subject:NoiseDataSubject)->NoiseDataResult?{try? store.read(NoiseDataResult.self,name:subject.key)}
    func cachedNoiseAnswer(_ subject:NoiseDataSubject,question:String,previous:NoiseDataResult)->NoiseDataResult? {
        guard previous.questions.contains(question) else{return nil}
        return try? store.read(NoiseDataResult.self,name:subject.answerKey(question,description:previous.text))
    }
    func requestNoiseData(_ subject:NoiseDataSubject,question:String?=nil,previous:NoiseDataResult?=nil,onText:@escaping @Sendable(String)async->Void)async throws->NoiseDataResult{
        if let question,let previous,let cached=cachedNoiseAnswer(subject,question:question,previous:previous){return cached}
        if isOffline,question==nil,let cached=cachedNoiseData(subject){return cached}
        guard let client,let sealed=try djVault(djPreferences.provider)?.read(),!isOffline else{throw NoiseError.invalidConfiguration("Conecta una API key en Ajustes > Servicios y activa internet.")}
        let provider=djPreferences.provider,epoch=generation,currentStore=store
        let context:String,kind:String
        if let question,let previous{
            guard previous.questions.contains(question) else{throw NoiseError.invalidFile}
            context=try subject.followup(description:previous.text,question:question);kind="song_followup"
        }else{context=subject.context;kind=subject.kind.relay}
        for attempt in 1...3{
            do{
                let raw=try await client.generateNoiseData(provider:provider,credential:sealed,kind:kind,context:context,onText:onText)
                guard generation==epoch,provider==djPreferences.provider,!Task.isCancelled,!isOffline else{throw NoiseError.changedAccount}
                if question != nil{
                    guard raw.count<=500,raw.split(whereSeparator:{$0.isWhitespace}).count<=55 else{throw NoiseError.invalidResponse}
                    let answer=NoiseDataResult(text:raw,questions:[],provider:provider)
                    if let question,let previous{try currentStore.write(answer,name:subject.answerKey(question,description:previous.text))}
                    return answer
                }
                let result=try NoiseDataResult(text:raw,kind:subject.kind,provider:provider)
                try currentStore.write(result,name:subject.key)
                return result
            }catch{
                if Task.isCancelled{throw CancellationError()}
                guard generation==epoch,provider==djPreferences.provider,!isOffline else{throw NoiseError.changedAccount}
                if attempt==3{throw error}
                if let e=error as? NoiseError{
                    guard case .remote(let code)=e,code>=500 else{throw error}
                }
                try await Task.sleep(for:.seconds(attempt==1 ? 3:7))
            }
        }
        throw NoiseError.invalidResponse
    }
    func sealDJKey(_ key:String)async throws{
        guard let client,let vault=djVault(djPreferences.provider),!isOffline else{throw NoiseError.noSession}
        let epoch=generation,provider=djPreferences.provider
        let sealed=try await client.sealAI(provider:provider,key:key)
        guard generation==epoch,provider==djPreferences.provider else{throw NoiseError.changedAccount}
        try vault.save(sealed);refreshDJCredential()
    }
    func removeDJKey(){
        do{try djVault(djPreferences.provider)?.remove();refreshDJCredential()}
        catch{notification="No se pudo retirar la credencial de IA."}
    }
    private func mixPlan(id:String,rows:[Track],index:Int,next:Int)->MixPlan? {
        guard let p=playlist(id),rows.indices.contains(index),rows.indices.contains(next),index != next else{return nil}
        // Persisted PWA offsets are authoritative. Chain validation belongs to
        // editing, not replaying an already saved pair from the middle of a playlist.
        return mixIndex(p).playbackPlan(from:rows[index].id,to:rows[next].id,tracks:p.trackIDs)
    }
    func recordRecent(_ track: Track) {
        var next = recentIDs.filter { $0 != track.id }; next.insert(track.id, at: 0)
        if recentIDs != Array(next.prefix(100)){recentIDs=Array(next.prefix(100));enqueueState(recentIDs,name:"recents")}
        var route:String?
        if !player.automaticIDs.contains(track.id){
            if let id=player.originPlaylist,playlist(id)?.trackIDs.contains(track.id)==true{
                route="playlist:"+id
                edit(LibraryOperation(.played,target:id))
            }else if let key=player.originAlbum,key==track.albumKey{route="album:"+key}
        }
        if homeRecents.record(RecentEvent(id:track.id,route:route)){enqueueState(homeRecents,name:"home-recents")}
    }
    var recentCards:[RecentCard]{
        func available(_ track:Track)->Bool{!isOffline || track.isLocal || availableLocally(track.id)}
        return homeRecents.cards(legacy:recentIDs,track:{id in self.track(id).flatMap{available($0) ? $0:nil}},collection:{route in
            if route.hasPrefix("playlist:"),let list=self.playlist(String(route.dropFirst(9))){
                let rows=self.items(list).filter(available)
                if let first=rows.first{return RecentCard(id:route,kind:.playlist,title:list.name,subtitle:"Playlist · \(rows.count) canciones",track:first)}
            }
            if route.hasPrefix("album:"),let first=self.album(String(route.dropFirst(6))).first(where:available){
                return RecentCard(id:route,kind:.album,title:first.albumLabel,subtitle:"Álbum · "+(first.albumArtist ?? first.artistLabel),track:first)
            }
            return nil
        })
    }
    func localAudio(_ track:Track)->URL? {
        if let path=track.localPath,FileManager.default.fileExists(atPath:path){return URL(fileURLWithPath:path)}
        let retained=karaokeSourceStore.audio(track),permanent=permanentAudio(track)
        if let active=karaoke.active,active==retained || active==permanent{return active}
        return permanent ?? retained ?? stagedAudio(track)
    }
    func karaokeSource(_ track:Track)->URL?{
        if track.isLocal{return localAudio(track)}
        let permanent=permanentAudio(track),retained=karaokeSourceStore.audio(track)
        if let retained,karaoke.ready(retained){return retained}
        if let permanent,karaoke.ready(permanent){return permanent}
        return permanent ?? retained
    }
    private func cancelKaraokeSource(){
        karaokeSourceEpoch=UUID();karaokeSourceTask?.cancel();karaokeSourceTask=nil;karaokeSourceID=nil
    }
    private func discardKaraokeSource(_ url:URL){
        let root=karaokeSourceStore.root.appendingPathComponent("audio").standardizedFileURL.path+"/"
        guard url.standardizedFileURL.path.hasPrefix(root),player.track.flatMap({localAudio($0)}) != url else{return}
        try? FileManager.default.removeItem(at:url)
        karaokeSourceIDs=karaokeSourceStore.downloadedIDs(tracks);karaokeSourceRevision=UUID()
    }
    private func requestKaraokeSource(_ id:String)->Bool{
        guard let song=track(id),!song.isLocal,account != nil,song.visible != false,song.duration<=360,let source=song.source else{return false}
        if karaokeSource(song) != nil{return true}
        if isOffline || catalogMutation || karaokeSourceTask != nil{return true}
        if downloadTasks[id] != nil{return true}
        guard let client else{return false}
        let disk=karaokeSourceStore,epoch=generation,request=UUID()
        karaokeSourceEpoch=request;karaokeSourceID=id
        let protected=Set(tracks.filter{karaokeSourceIDs.contains($0.id)}.compactMap{t->URL? in
            guard let file=disk.audio(t),karaoke.ready(file) || t.id==player.track?.id || karaoke.queue.jobs.contains(where:{$0.id==t.id}) else{return nil}
            return file
        })
        karaokeSourceTask=Task(priority:.utility){
            var failed=false
            do{
                guard try disk.trimAudioCache(to:192*1024*1024,protect:protected) else{throw NoiseError.invalidConfiguration("El espacio de Nøise K está lleno. Elimina una preparación.")}
                let signed=try await client.sign(source)
                _=try await disk.download(song,url:signed,source:source,maxBytes:64*1024*1024)
            }catch{failed=true;if generation==epoch,karaokeSourceEpoch==request,!Task.isCancelled{karaoke.reportSourceError(error.localizedDescription)}}
            guard generation==epoch,karaokeSourceEpoch==request,!Task.isCancelled else{return}
            karaokeSourceTask=nil;karaokeSourceID=nil
            karaokeSourceIDs=disk.downloadedIDs(tracks);karaokeSourceRevision=UUID()
            if failed{karaoke.sourceCancelled(id)}else{player.refreshPreparedAudio();karaoke.pump()}
        }
        return true
    }
    private func permanentAudio(_ track:Track)->URL?{
        store.audio(track) ?? manifestByID[track.id].flatMap{store.audio($0)}
    }
    private func stagedAudio(_ track:Track)->URL?{
        guard let source=offlinePrefs.streamQuality.source(for:track) else{return nil}
        return stageStore.audio(track,source:source) ?? stageStore.audio(track)
    }
    // There is at most one cache operation in flight. Its defer owns the
    // slot, even when cancelled; never overlap deletion and file publication.
    private func cancelStage(){stageTask?.cancel()}

    private func prepareNextAudio(){
        guard account != nil,!catalogMutation,!player.remoteDisplay,!player.shareGuest,let client else{
            if stageTask != nil{cancelStage()};return
        }
        let targets=player.playbackCacheTracks
        guard !targets.isEmpty else{
            if stageTask != nil{cancelStage()};return
        }
        let quality=offlinePrefs.streamQuality,cache=stageStore,epoch=generation
        let window=targets.map{row in
            ([row.id,quality.source(for:row) ?? ""]+Set(row.sources.values).sorted()).joined(separator:"|")
        }.sorted()
        if stageWindowKey != window{
            stageWindowKey=window;stagePruneKey=nil;stagePruneRetry = .distantPast
            // A rapid skip, shuffle or queue edit supersedes the old plan.
            // The worker will finish cancellation before reconciling the new one.
            if stageTask != nil{cancelStage();return}
        }
        // If the network disappears, existing staged audio is our offline
        // safety net. Defer eviction until new files can actually be fetched.
        guard !isOffline,!constrainedMemory else{
            if stageTask != nil{cancelStage()};return
        }
        let protected=player.playbackCacheProtectedURLs.filter{$0.isFileURL}
        let cleanupKey=window+protected.map{$0.standardizedFileURL.path}.sorted()
        let safe=player.canPrefetchAudio && preview.item==nil && downloadTasks.isEmpty && karaokeSourceTask==nil
        if stageTask != nil{
            if stageKey != nil,!safe{cancelStage()}
            return
        }
        // Reconcile on window changes even if the new song is still loading
        // or paused; disk enumeration and deletion do not run on the UI actor.
        if stagePruneKey != cleanupKey{
            guard Date()>=stagePruneRetry else{return}
            let request=UUID();stageEpoch=request;stageKey=nil
            stageTask=Task(priority:.utility){[weak self] in
                defer{
                    if let self,self.generation==epoch,self.stageEpoch==request{
                        self.stageTask=nil;self.stageKey=nil;self.prepareNextAudio()
                    }
                }
                let job=Task.detached(priority:.utility){try cache.retainPlaybackAudio(targets,quality:quality,protect:Set(protected))}
                do{
                    let ids=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
                    try Task.checkCancellation()
                    guard let self,self.generation==epoch,self.stageEpoch==request,self.stageWindowKey==window else{return}
                    self.stagePruneKey=cleanupKey;self.updateStagedIDs(ids)
                }catch{
                    if let self,self.generation==epoch,self.stageEpoch==request,!Task.isCancelled{
                        self.stagePruneRetry=Date().addingTimeInterval(10)
                    }
                }
            }
            return
        }
        guard safe else{return}
        let now=Date()
        stageRetry=stageRetry.filter{$0.value>now}
        guard let track=targets.first(where:{row in
            guard !row.isLocal,row.visible != false,self.track(row.id) != nil,
                  let source=quality.source(for:row),source.hasPrefix("r2:"),
                  !downloadIDs.contains(row.id),!karaokeSourceIDs.contains(row.id),!stagedIDs.contains(row.id) else{return false}
            return stageRetry[row.id+"|"+source]==nil
        }),let source=quality.source(for:track) else{return}
        let key=track.id+"|"+source,request=UUID()
        stageKey=key;stageEpoch=request
        stageTask=Task(priority:.background){[weak self] in
            defer{
                if let self,self.generation==epoch,self.stageEpoch==request{
                    // A cancellation at the end of an atomic move may have left
                    // a complete file. Reconcile it rather than trusting stale IDs.
                    if Task.isCancelled{self.stagePruneKey=nil}
                    self.stageKey=nil;self.stageTask=nil;self.prepareNextAudio()
                }
            }
            do{
                let signed=try await client.sign(source)
                try Task.checkCancellation()
                _=try await cache.download(track,url:signed,source:source,maxBytes:32*1024*1024,background:true)
                try Task.checkCancellation()
                guard let self,self.generation==epoch,self.stageEpoch==request,self.stageKey==key,self.stageWindowKey==window else{return}
                self.updateStagedIDs(self.stagedIDs.union([track.id]))
                self.player.refreshPreparedAudio()
            }catch{
                guard let self,self.generation==epoch,self.stageEpoch==request,!Task.isCancelled else{return}
                // Try the next candidate instead of blocking the whole window.
                self.stageRetry[key]=Date().addingTimeInterval(90)
            }
        }
    }
    /// Work files are scoped to an editor session, never added to Downloads or
    /// shared. Resolve through the same authenticated library as playback.
    func mixEditorAudio(_ track:Track,cache:OfflineStore) async throws -> URL {
        let localStore=store,retained=karaokeSourceStore,staged=stageStore
        let manifest=manifestByID[track.id],quality=offlinePrefs.streamQuality,epoch=generation
        let local=await Task.detached(priority:.utility){()->URL? in
            if let path=track.localPath,FileManager.default.fileExists(atPath:path){return URL(fileURLWithPath:path)}
            let audio=localStore.audio(track) ?? manifest.flatMap{localStore.audio($0)}
            if let audio{return audio}
            if let backing=retained.audio(track){return backing}
            if let cached=quality.source(for:track).flatMap({staged.audio(track,source:$0)}) ?? staged.audio(track){
                do{
                    try FileManager.default.createDirectory(at:cache.root,withIntermediateDirectories:true)
                    let copy=cache.root.appendingPathComponent("window-"+OfflineStore.digest(cached.path)).appendingPathExtension(cached.pathExtension)
                    if !FileManager.default.fileExists(atPath:copy.path){
                        let temporary=cache.root.appendingPathComponent(UUID().uuidString+".partial")
                        defer{try? FileManager.default.removeItem(at:temporary)}
                        try FileManager.default.copyItem(at:cached,to:temporary)
                        try Task.checkCancellation()
                        try FileManager.default.moveItem(at:temporary,to:copy)
                    }
                    return copy
                }catch{ /* the rolling window may have changed; use normal resolution */ }
            }
            return nil
        }.value
        try Task.checkCancellation()
        guard generation==epoch else{throw CancellationError()}
        if let local{return local}
        guard account != nil,!isOffline,let client,let source=offlinePrefs.streamQuality.source(for:track),
              self.track(track.id) != nil,track.visible != false else{throw NoiseError.missingAudio}
        let url=try await client.sign(source)
        try Task.checkCancellation()
        guard generation==epoch,!isOffline else{throw CancellationError()}
        let file=try await cache.download(track,url:url,source:source,maxBytes:32*1024*1024)
        try Task.checkCancellation()
        guard generation==epoch else{throw CancellationError()}
        return file
    }
    func recapURL(_ track:Track)async throws->URL{
        guard account != nil,track.visible != false,self.track(track.id) != nil else{throw NoiseError.missingAudio}
        return try await resolveAudio(track)
    }
    private func resolveAudio(_ track: Track) async throws -> URL {
        if let file=localAudio(track){return file}
        guard !isOffline,let client,let source=offlinePrefs.streamQuality.source(for:track)else{throw NoiseError.missingAudio}
        func signed()async throws->URL{
            let url=try await client.sign(source)
            try Task.checkCancellation()
            if let local=localAudio(track){return local}
            guard !isOffline else{throw NoiseError.missingAudio}
            return url
        }
        do{return try await signed()}
        catch{
            try Task.checkCancellation()
            if let local=localAudio(track){return local}
            // One bounded retry for intermittent network, without sharing
            // cancellation with authenticated catalog/download operations.
            if !isOffline,let error=error as? URLError, [.timedOut,.networkConnectionLost,.cannotConnectToHost,.notConnectedToInternet].contains(error.code){
                try await Task.sleep(for:.milliseconds(750))
                try Task.checkCancellation()
                if let local=localAudio(track){return local}
                guard !isOffline else{throw NoiseError.missingAudio}
                return try await signed()
            }
            throw error
        }
    }
    func downloadJob(_ id:String)->DownloadJob?{downloadJobsByID[id]}
    private func saveQueue(_ queue:DownloadQueue)->Bool{
        do{try store.write(queue,name:"download-queue");downloadQueue=queue;return true}
        catch{notification="No se pudo guardar la cola de descargas.";return false}
    }
    func setOfflinePreferences(_ preferences:OfflinePreferences){
        guard preferences != offlinePrefs else{return}
        let previous=isOffline,old=offlinePrefs
        if preferences.streamQuality != old.streamQuality || preferences.offlineOnly != old.offlineOnly{cancelStage()}
        offlinePrefs=preferences;enqueueState(preferences,name:"offline-preferences")
        if previous != isOffline{applyConnectivity(changedOffline:true)}
        else{pumpDownloads()}
    }
    private func applyConnectivity(changedOffline:Bool){
        if isOffline{
            stagePruneKey=nil
            if karaoke.installing { karaoke.cancel() }
            if account != nil{
                let cache=stageStore,rows=tracks,epoch=generation
                Task{
                    let ids=await Task.detached(priority:.utility){cache.downloadedIDs(rows)}.value
                    guard generation==epoch,isOffline else{return}
                    updateStagedIDs(ids)
                }
            }
            cancelStage()
            var updated=downloadQueue;updated.restored()
            if saveQueue(updated){downloadTasks.values.forEach{$0.cancel()}}
        }
        if changedOffline {
            if isOffline {
                loadTask?.cancel();deltaTask?.cancel();syncTask?.cancel();statsTask?.cancel()
                imageWork.cancelAll()
                online=false;syncStatus=journal.pending.isEmpty ? "Modo sin conexión":"Cambios pendientes · sin conexión"
                statsStatus="Estadísticas locales"
                share.stop(markHost:true);friendActivity.stop();inbox.stop();importer.suspend();importGenres.suspend();telegram.suspend();karaokeRelay.stop();stopDeviceLoop();preview.stop(resume:false)
            } else {
                if account != nil {
                    startDeviceLoop();friendActivity.start();share.start();inbox.start();importer.check();importGenres.pump();telegram.reconnectIfNeeded();karaokeRelay.start();scheduleSocialRefresh()
                    refresh();sync();syncStats()
                }else{syncStatus="Modo local"}
            }
            if lyricsTrackID != nil && !lyricsPanelVisible { loadLyrics(for:player.track) }
            if isOffline {cancelKaraokeSource();player.preferAvailableFile()}
            cancelRecommendations();refillRecommendations()
            player.refreshPreparedAudio()
            karaoke.pump()
        }
        pumpDownloads()
        prepareNextAudio()
    }
    var automaticEnabled:Bool{automaticDownloads.enabled}
    var automaticWanted:[Track]{
        if let cached=automaticWantedCache{return cached}
        let wanted=automaticDownloads.wanted(catalog:catalog,favorites:favoriteIDs,playlistTracks:Set(library.playlists.filter{automaticDownloads.rules.contains("playlist:"+$0.id)}.flatMap(\.trackIDs)))
        automaticWantedCache=wanted;return wanted
    }
    var automaticStatus:String{
        if downloadQueue.jobs.contains(where:{$0.automatic==true && $0.phase == .failed}){return "En pausa por un error. Reintenta en Descargas."}
        if isOffline{return "Se reanudará al recuperar conexión"}
        if downloadQueue.paused{return "Descargas pausadas"}
        let rows=automaticWanted,total=rows.count,done=rows.reduce(0){$0+(downloadIDs.contains($1.id) ? 1:0)}
        return "\(done) de \(total) canciones descargadas"
    }
    private func saveAutomatic(_ state:AutomaticDownloads)->Bool{
        guard state != automaticDownloads else{return true}
        automaticDownloads=state;enqueueState(state,name:"automatic-downloads");return true
    }
    func setAutomaticAll(_ enabled:Bool){
        var state=automaticDownloads;state.setAll(enabled)
        guard saveAutomatic(state)else{return}
        if enabled{retryFailedAutomatic()};pumpDownloads()
    }
    func toggleAutomaticRule(_ rule:String){
        var state=automaticDownloads;let enabled = !state.rules.contains(rule);state.setRule(rule,enabled:enabled)
        guard saveAutomatic(state)else{return}
        if enabled{retryFailedAutomatic()};pumpDownloads()
    }
    func setPlaylistAutomatic(_ id:String,enabled:Bool){
        var state=automaticDownloads;state.setRule("playlist:"+id,enabled:enabled)
        guard saveAutomatic(state)else{return};if enabled{retryFailedAutomatic()};pumpDownloads()
    }
    private func retryFailedAutomatic(){
        var q=downloadQueue
        for job in q.jobs where job.automatic==true && job.phase == .failed{q.retry(job.id)}
        if q != downloadQueue{_ = saveQueue(q)}
    }
    private func reconcileAutomatic(){
        guard account != nil, automaticEnabled || downloadQueue.jobs.contains(where:{$0.automatic==true}) else{return}
        var q=downloadQueue
        let queued=downloadQueue.jobs
        let removed=automaticDownloads.reconcile(queue:&q,wanted:automaticWanted,have:downloadIDs,quality:offlinePrefs.downloadQuality,
            canFeed:!isOffline && !busy)
        if q != downloadQueue,saveQueue(q){for id in removed{
            if let prior=queued.first(where:{$0.id==id}),downloadTasks[id]==nil{store.discardPartial(prior.track,source:prior.source)}
            downloadTasks[id]?.cancel();downloadProgress[id]=nil
        }}
    }
    func cachePlaylistArtwork(_ playlist:Playlist){
        let epoch=generation,cover=playlist.cover,tiles=CollectionArtwork.tiles(items(playlist))
        Task(priority:.utility){[weak self] in
            guard let self,self.generation==epoch else{return}
            if let cover,await self.personalArtwork(cover) != nil{return}
            for track in tiles{
                guard self.generation==epoch,!Task.isCancelled else{return}
                _ = await self.artwork(track)
            }
        }
    }
    func enqueueDownloads(_ tracks:[Track]){
        cancelStage()
        guard account != nil else{return}
        var state=automaticDownloads;for track in tracks{state.allow(track.id)};if state != automaticDownloads{_ = saveAutomatic(state)}
        var q=downloadQueue
        guard q.enqueue(tracks,quality:offlinePrefs.downloadQuality,have:downloadIDs)>0 else{return}
        if saveQueue(q){pumpDownloads()}
    }
    func pauseDownloads(_ paused:Bool){
        var q=downloadQueue;q.setPaused(paused)
        guard saveQueue(q)else{return}
        if paused{downloadTasks.values.forEach{$0.cancel()}}
        pumpDownloads()
    }
    func cancelDownload(_ id:String){
        var state=automaticDownloads;state.skip(id);guard saveAutomatic(state)else{return}
        let prior=downloadJob(id)
        var q=downloadQueue;q.cancel(id)
        if saveQueue(q){
            downloadTasks[id]?.cancel()
            if let prior,downloadTasks[id]==nil {store.discardPartial(prior.track,source:prior.source)}
            downloadProgress[id]=nil;karaoke.sourceCancelled(id);pumpDownloads()
        }
    }
    func retryDownload(_ id:String){
        var q=downloadQueue;q.retry(id)
        if saveQueue(q){pumpDownloads()}
    }
    func toggleDownload(_ track:Track){
        if let job=downloadJob(track.id){
            if job.phase == .failed{retryDownload(track.id)}else{cancelDownload(track.id)}
            return
        }
        if downloadIDs.contains(track.id){
            var state=automaticDownloads;state.skip(track.id);guard saveAutomatic(state)else{return}
            do{
                try store.removeAudio(track)
                try stageStore.removeAudio(track)
                stagePruneKey=nil;updateStagedIDs(stagedIDs.subtracting([track.id]))
                if let prior=manifestByID[track.id]{try store.removeAudio(prior)}
                downloadManifest.removeAll{$0.id==track.id}
                try store.write(downloadManifest,name:"download-manifest")
                rebuildIndex();pumpDownloads()
            }catch{notification=error.localizedDescription}
        }else{enqueueDownloads([track])}
    }
    private func pumpDownloads(){
        downloadWakeTask?.cancel();downloadWakeTask=nil
        reconcileAutomatic()
        guard account != nil,let client,!isOffline,!catalogMutation,!downloadQueue.paused else{return}
        let capacity=downloadLimit-downloadTasks.count
        guard capacity>0 else{return}
        var q=downloadQueue
        let jobs=q.begin(capacity:capacity,excluding:Set(downloadTasks.keys))
        if !jobs.isEmpty{cancelStage()}
        if !jobs.isEmpty{
            guard saveQueue(q)else{return}
            for job in jobs{startDownload(job,client:client)}
        }
        if let retry=downloadQueue.jobs.filter({$0.phase == .pending && downloadTasks[$0.id]==nil}).compactMap(\.retryAt).min(),downloadTasks.count<downloadLimit{
            let delay=max(0.5,retry.timeIntervalSinceNow)
            downloadWakeTask=Task{[weak self] in
                try? await Task.sleep(for:.seconds(delay));guard !Task.isCancelled else{return}
                self?.pumpDownloads()
            }
        }
    }
    private func startDownload(_ job:DownloadJob,client:CloudClient){
        let epoch=generation,currentStore=store,id=job.id
        downloadTasks[id]=Task{[weak self] in
            guard let self else{return}
            defer{
                if generation==epoch{
                    if Task.isCancelled,downloadJob(id)==nil{currentStore.discardPartial(job.track,source:job.source)}
                    downloadTasks[id]=nil;downloadProgress[id]=nil;downloadProgressUpdate[id]=nil;pumpDownloads()
                }
            }
            do{
                let url=try await client.sign(job.source)
                try Task.checkCancellation()
                _=try await currentStore.resumeDownload(job.track,url:url,source:job.source,progress:{[weak self] value in
                    Task{@MainActor in
                        guard let self,self.generation==epoch,self.downloadJob(id)?.phase == .active else{return}
                        if let value {
                            let now=ProcessInfo.processInfo.systemUptime
                            if self.downloadProgress[id] != value && (value>=1 || ((self.downloadProgressUpdate[id] ?? 0)+0.15<=now && abs((self.downloadProgress[id] ?? -1)-value)>=0.01)) {
                                self.downloadProgressUpdate[id]=now;self.downloadProgress[id]=value
                            }
                        } else if self.downloadProgress[id] != nil { self.downloadProgress[id]=nil }
                    }
                })
                guard generation==epoch else{return}
                if Task.isCancelled || downloadJob(id)?.phase != .active {
                    if downloadJob(id)==nil{try? currentStore.removeAudio(job.track,source:job.source)}
                    return
                }
                var manifest=downloadManifest;manifest.removeAll{$0.id==id};manifest.append(job.track)
                try currentStore.write(manifest,name:"download-manifest")
                downloadManifest=manifest
                if byID[id] != nil {
                    manifestByID[id]=job.track
                    downloadIDs.insert(id)
                    groupedSearchCache=[:];rankedSearchCache=[:];featuredSearchCache=[:]
                    if graphCacheOffline==true { graphCache=nil;graphCacheOffline=nil }
                } else { rebuildIndex() }
                var updated=downloadQueue;updated.cancel(id);_ = saveQueue(updated)
                if updated.jobs.isEmpty, !automaticEnabled || automaticWanted.allSatisfy({downloadIDs.contains($0.id)}) { inbox.notify(.downloads,"Descargas completadas.") }
                if player.track?.id==id,player.loading{player.preferAvailableFile()}
                else{player.refreshPreparedAudio()}
                karaoke.pump()
                // Cover caching is independent, never holds a queue slot.
                Task{[weak self] in if let self,self.generation==epoch{_ = await self.artwork(job.track,maxPixel:128)}}
            }catch{
                guard generation==epoch else{return}
                if Task.isCancelled{
                    if downloadJob(id)==nil{try? currentStore.removeAudio(job.track,source:job.source)}
                    return
                }
                var updated=downloadQueue
                let status=(error as? NoiseError).flatMap{value -> Int? in if case .remote(let code)=value{return code};return nil}
                let retryable=error is URLError || status == 429 || status.map{$0>=500}==true
                updated.failure(id,message:error.localizedDescription,retryable:retryable)
                _ = saveQueue(updated)
            }
        }
    }
    func cachedMotionCover(_ track:Track)async->URL?{
        guard !track.isLocal,animatedArtworkEnabled,let album=MotionAlbum(track:track)else{return nil}
        let epoch=generation,cache=motionCache,result=await cache.cached(album)
        return generation==epoch && !Task.isCancelled ? result:nil
    }
    func refreshMotionCover(_ track:Track)async->URL?{
        guard !track.isLocal,animatedArtworkEnabled,let album=MotionAlbum(track:track)else{return nil}
        let epoch=generation,cache=motionCache,networkAllowed = !isOffline
        let result=try? await withThrowingTaskGroup(of:URL?.self){group in
            group.addTask{try await cache.refresh(album,allowNetwork:networkAllowed)}
            group.addTask{try await Task.sleep(for:.seconds(18));throw URLError(.timedOut)}
            defer{group.cancelAll()}
            return try await group.next() ?? nil
        }
        return generation==epoch && !Task.isCancelled ? result:nil
    }
    func artistName(_ key:String,rows:[Track])->String{
        rows.lazy.flatMap{[$0.artist]+($0.artists ?? [])}.first{$0.folded==key} ?? key
    }
    func cachedArtistPhoto(_ name:String)async->NSImage?{
        let epoch=generation,photos=artistPhotos,key="artist-thumb|"+name.folded+"|"+artistPhotoRevision.uuidString
        if let image=imageMemory.object(forKey:key as NSString){return image}
        return await imageWork.load(key){[weak self] in
            guard let data=await photos.cached(name),!Task.isCancelled else{return nil}
            let decoded=await Task.detached(priority:.utility){Self.decodeCover(data,maxPixel:512)}.value
            guard let self,self.generation==epoch,!Task.isCancelled,let decoded else{return nil}
            return self.coverImage(decoded,key:key)
        }
    }
    func refreshArtistPhoto(_ name:String,profile:Bool)async->NSImage?{
        guard account != nil,!isOffline,let client else{return nil}
        let epoch=generation,photos=artistPhotos,key="artist-thumb|"+name.folded+"|"+artistPhotoRevision.uuidString
        return await imageWork.load(key+"|refresh|"+String(profile)){[weak self] in
            guard let data=await photos.refresh(name,client:client,profile:profile),!Task.isCancelled else{return nil}
            let decoded=await Task.detached(priority:.utility){Self.decodeCover(data,maxPixel:512)}.value
            guard let self,self.generation==epoch,!Task.isCancelled,let decoded else{return nil}
            return self.coverImage(decoded,key:key)
        }
    }
    func choosePlaylistCover(_ playlist:Playlist){
        guard !playlistCoverBusy.contains(playlist.id)else{return}
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image];panel.allowsMultipleSelection=false;panel.canChooseDirectories=false
        panel.message="Selecciona una imagen de hasta 12 MB."
        guard panel.runModal() == .OK,let url=panel.url else{return}
        let epoch=generation,id=playlist.id
        playlistCoverBusy.insert(id)
        Task{[weak self] in
            defer{if let self,self.generation==epoch{self.playlistCoverBusy.remove(id)}}
            do{
                let data=try await Task.detached(priority:.userInitiated){try PersonalCover.prepare(url)}.value
                guard let self,self.generation==epoch,self.playlist(id) != nil,let inline=PersonalCover.inline(data)else{return}
                _=try? self.store.cacheArtwork(data,key:"personal:"+PersonalCover.reference(data))
                self.edit(LibraryOperation(.playlistCover,target:id,text:inline))
            }catch{if let self,self.generation==epoch{self.notification="No se pudo preparar la portada. Selecciona una imagen de hasta 12 MB."}}
        }
    }
    private struct DecodedCover:@unchecked Sendable{let cg:CGImage}
    nonisolated private static func decodeCover(_ data:Data,maxPixel:Int=1024)->DecodedCover?{
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:maxPixel,
                kCGImageSourceShouldCacheImmediately:true
              ] as CFDictionary) else{return nil}
        return DecodedCover(cg:cg)
    }
    private func coverImage(_ decoded:DecodedCover,key:String?=nil)->NSImage{
        let cg=decoded.cg
        let image=NSImage(cgImage:cg,size:NSSize(width:CGFloat(cg.width),height:CGFloat(cg.height)))
        if let key{imageMemory.setObject(image,forKey:key as NSString,cost:cg.width*cg.height*4)}
        return image
    }
    func personalArtwork(_ value:String,maxPixel:Int=1024)async->NSImage?{
        let epoch=generation
        if !PersonalCover.validReference(value){
            let decoded=await Task.detached(priority:.utility){PersonalCover.bytes(value).flatMap{Self.decodeCover($0,maxPixel:maxPixel)}}.value
            guard generation==epoch,!Task.isCancelled,let decoded else{return nil}
            return coverImage(decoded)
        }
        let key="personal:"+value,currentStore=store, memoryKey=key+"|"+String(maxPixel)
        if let image=imageMemory.object(forKey:memoryKey as NSString){return image}
        return await imageWork.load(memoryKey){[weak self] in
            let cached=await Task.detached(priority:.utility){()->DecodedCover? in
                guard let url=currentStore.artwork(key),let data=try? Data(contentsOf:url),
                      PersonalCover.validJPEG(data),PersonalCover.reference(data)==value else{return nil}
                return Self.decodeCover(data,maxPixel:maxPixel)
            }.value
            guard let self,self.generation==epoch,!Task.isCancelled else{return nil}
            if let cached{return self.coverImage(cached,key:memoryKey)}
            guard !self.isOffline,let client=self.client,let uid=self.account?.id else{return nil}
            do{
                let data=try await client.personalCover(value,expectedUID:uid)
                let decoded=await Task.detached(priority:.utility){()->DecodedCover? in
                    guard let image=Self.decodeCover(data,maxPixel:maxPixel)else{return nil}
                    _=try? currentStore.cacheArtwork(data,key:key);return image
                }.value
                guard self.generation==epoch,!Task.isCancelled,let decoded else{return nil}
                return self.coverImage(decoded,key:memoryKey)
            }catch{return nil}
        }
    }
    func artwork(_ track:Track,maxPixel:Int=1024)async->NSImage?{
        let epoch=generation
        if let cover=track.cover,cover.hasPrefix("data:"){
            // Embedded/local artwork uses the same bounded and cancellable
            // decode pool as remote artwork, instead of one decoder per row.
            let key=["embedded",track.id,String(track.metadataVersion ?? 0),String(cover.utf8.count),String(cover.suffix(48)),String(maxPixel)].joined(separator:"|")
            if let image=imageMemory.object(forKey:key as NSString){return image}
            return await imageWork.load(key){[weak self] in
                let job=Task.detached(priority:.utility){()->DecodedCover? in
                    guard !Task.isCancelled,let comma=cover.firstIndex(of:","),let data=Data(base64Encoded:String(cover[cover.index(after:comma)...]))else{return nil}
                    return Self.decodeCover(data,maxPixel:maxPixel)
                }
                let decoded=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
                guard let self,self.generation==epoch,!Task.isCancelled,let decoded else{return nil}
                return self.coverImage(decoded,key:key)
            }
        }
        guard let key=track.coverKey else{return nil}
        let currentStore=store,memoryKey=key+"|"+String(maxPixel)
        if let image=imageMemory.object(forKey:memoryKey as NSString){return image}
        return await imageWork.load(memoryKey){[weak self] in
            let cached=await Task.detached(priority:.utility){()->DecodedCover? in
                guard let url=currentStore.artwork(key),let data=try? Data(contentsOf:url)else{return nil}
                return Self.decodeCover(data,maxPixel:maxPixel)
            }.value
            guard let self,self.generation==epoch,!Task.isCancelled else{return nil}
            if let cached{return self.coverImage(cached,key:memoryKey)}
            guard !track.isLocal,!self.isOffline,let client=self.client else{return nil}
            do{
                let data=try await client.artwork(key)
                let decoded=await Task.detached(priority:.utility){()->DecodedCover? in
                    guard let image=Self.decodeCover(data,maxPixel:maxPixel)else{return nil}
                    _=try? currentStore.cacheArtwork(data,key:key);return image
                }.value
                guard self.generation==epoch,!Task.isCancelled,let decoded else{return nil}
                return self.coverImage(decoded,key:memoryKey)
            }catch{return nil}
        }
    }
    func setLyricsPreferences(_ prefs:LyricPreferences){
        guard prefs != lyricPrefs else{return}
        lyricPrefs=prefs;enqueueState(prefs,name:"lyric-preferences")
        if lyricsTrackID != nil && !lyricsPanelVisible{loadLyrics(for:player.track)}
    }
    func toggleDownloadedLyrics(){
        guard let track=player.track,lyricsTrackID==track.id else{return}
        let key="lyric-download-"+OfflineStore.digest(track.id)
        do{
            if lyricsDownloaded{
                try store.removeState(name:key)
                try store.removeState(name:"lyrics-"+OfflineStore.digest(track.id))
                lyricsDownloaded=false
            }else if let lyrics,lyrics.hasText{
                try store.write(lyrics,name:key);lyricsDownloaded=true
            }
        }catch{notification="No se pudo guardar el cambio de letra: "+error.localizedDescription}
    }
    /// Prepared on a worker; the main actor only installs the finished document.
    private struct PreparedLyrics:Sendable{
        let document:LyricsDocument
        let rows:[LyricLine]
        let voices:LyricVoiceTimeline
        init(_ document:LyricsDocument){
            self.document=document
            let page=ExpandedLyricPage(document,preferences:LyricPreferences())
            rows=page.rows;voices=page.voices
        }
    }
    private func installLyrics(_ prepared:PreparedLyrics?){
        lyricsVoices=prepared?.voices ?? LyricVoiceTimeline([])
        lyricsDisplay=prepared?.rows ?? []
        lyrics=prepared?.document
    }
    func expandedLyricsRequest(for track:Track)->ExpandedLyricsRequest{
        let prefs=lyricPrefs
        let key=PlaylistMix.key(track.id,prefs.effectiveProvider.rawValue)+"|\(prefs.wordSync)|\(prefs.preferKanji)"
        return ExpandedLyricsRequest(track:track,accountID:account?.id,preferences:prefs,store:store,retainedStore:karaokeSourceStore,
            stagedStore:stageStore,manifest:manifestByID[track.id],quality:offlinePrefs.streamQuality,
            activeKaraoke:karaoke.active,sessionDocument:(lyricsTrackID==track.id ? lyrics:nil) ?? lyricsSession[key],
            offline:isOffline,cloud:account==nil ? nil:client)
    }
    func loadLyrics(for track:Track?,checkLocal:Bool=true){
        guard !expandedPlayer else{return}
        lyricsTask?.cancel();lyricsTask=nil;lyricEpoch=UUID();installLyrics(nil);lyricsLoading=false;lyricsDownloaded=false;lyricsTrackID=track?.id
        guard let track else{return}
        let epoch=generation,request=lyricEpoch,currentStore=store,prefs=lyricPrefs
        let downloadKey="lyric-download-"+OfflineStore.digest(track.id)
        let cacheKey=PlaylistMix.key(track.id,prefs.effectiveProvider.rawValue)+"|\(prefs.wordSync)|\(prefs.preferKanji)"
        let sessionDocument=lyricsSession[cacheKey]
        let manifest=manifestByID[track.id],retainedStore=karaokeSourceStore,stagedStore=stageStore
        let streamQuality=offlinePrefs.streamQuality,activeKaraoke=karaoke.active
        let cloud=account==nil ? nil:client
        lyricsLoading=true
        lyricsTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch,lyricEpoch==request{lyricsLoading=false;lyricsTask=nil}}
            // Filesystem lookup, JSON decode and backing-vocal indexing never run
            // on the UI thread (including cached downloads and sidecar files).
            let work=Task.detached(priority:.utility){()->(saved:LyricsDocument?,prepared:PreparedLyrics?,sidecar:Bool) in
                guard !Task.isCancelled else{return (nil,nil,false)}
                let saved=try? currentStore.read(LyricsDocument.self,name:downloadKey)
                var cached=saved ?? sessionDocument
                if cached==nil{cached=LyricDiskCache.read(currentStore,trackID:track.id,variant:cacheKey)}
                if cached==nil,prefs.effectiveProvider != .karalyr{
                    cached=try? currentStore.read(LyricsDocument.self,name:"lyrics-"+OfflineStore.digest(track.id))
                }
                if checkLocal,saved==nil,!Task.isCancelled{
                    let url:URL?
                    if let path=track.localPath,FileManager.default.fileExists(atPath:path){url=URL(fileURLWithPath:path)}
                    else{
                        let permanent=currentStore.audio(track) ?? manifest.flatMap{currentStore.audio($0)}
                        let retained=retainedStore.audio(track)
                        if let activeKaraoke,activeKaraoke==retained || activeKaraoke==permanent{url=activeKaraoke}
                        else{url=permanent ?? retained ?? streamQuality.source(for:track).flatMap{stagedStore.audio(track,source:$0) ?? stagedStore.audio(track)}}
                    }
                    if let url,let local=LocalLyrics.read(beside:url){return (saved,PreparedLyrics(local),true)}
                }
                return (saved,cached.map(PreparedLyrics.init),false)
            }
            let initial=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard generation==epoch,lyricEpoch==request,!Task.isCancelled,player.track?.id==track.id else{return}
            lyricsDownloaded=initial.saved?.hasText==true
            if let prepared=initial.prepared{installLyrics(prepared);lyricsLoading=false}
            guard !initial.sidecar,!isOffline else{return}
            if let doc=sessionDocument,doc.rank(preferences:prefs)>0,(!prefs.wordSync || doc.hasWords || doc.instrumental){return}
            if let local=lyrics,(local.instrumental || !prefs.wordSync || local.hasWords),
               (!prefs.preferKanji || local.japaneseScore != 1),
               prefs.effectiveProvider == .auto || local.source==prefs.effectiveProvider{return}
            let saved=initial.saved
            await withTaskGroup(of:LyricsDocument?.self){group in
                if prefs.standard{group.addTask{await LyricsRemote.standard(track:track,preferences:prefs,client:cloud)}}
                if prefs.karaoke{group.addTask{await LyricsRemote.karaoke(track:track,preferences:prefs)}}
                var enriched=Set<String>()
                if prefs.wordSync,prefs.standard,let saved,saved.source == .lrclib,let id=saved.sourceID,!saved.hasWords{
                    enriched.insert(id);group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}
                }
                while let candidate=await group.next(){
                    guard self.generation==epoch,self.lyricEpoch==request,self.player.track?.id==track.id,!Task.isCancelled else{group.cancelAll();return}
                    guard let candidate else{continue}
                    let currentRank=self.lyrics?.rank(preferences:prefs) ?? 0,newRank=candidate.rank(preferences:prefs)
                    if newRank>currentRank || (newRank==currentRank && newRank>0 && candidate.source==prefs.effectiveProvider){
                        let prepare=Task.detached(priority:.utility){PreparedLyrics(candidate)}
                        let prepared=await withTaskCancellationHandler(operation:{await prepare.value},onCancel:{prepare.cancel()})
                        guard self.generation==epoch,self.lyricEpoch==request,self.player.track?.id==track.id,!Task.isCancelled else{group.cancelAll();return}
                        self.installLyrics(prepared);self.lyricsLoading=false
                        if self.lyricsDownloaded,candidate.hasText{self.enqueueState(candidate,name:downloadKey,store:currentStore)}
                    }
                    if prefs.wordSync,prefs.standard,candidate.source == .lrclib,!candidate.hasWords,
                       let id=candidate.sourceID,enriched.insert(id).inserted,self.lyrics?.hasWords != true{
                        group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}
                    }
                }
                guard self.generation==epoch,self.lyricEpoch==request,!Task.isCancelled else{return}
                if let doc=self.lyrics{
                    if self.lyricsSession.count>=12{self.lyricsSession.removeAll(keepingCapacity:true)}
                    self.lyricsSession[cacheKey]=doc
                    if doc.rank(preferences:prefs)>0 {
                        try? await LyricDiskCache.shared.write(doc,disk:currentStore,trackID:track.id,variant:cacheKey)
                    }
                }
            }
        }
    }
}
