import SwiftUI
import AppKit
import AVFoundation
import NoiseCore

enum Route: Hashable {
    case home, search, library, favorites, downloads, storage, album(String), artist(String), playlist(String), queue, friends, chat(String, String), wrapped, session(String)
    var title: String {
        switch self {
        case .home: return "Inicio"
        case .search: return "Buscar"
        case .library: return "Biblioteca"
        case .favorites: return "Favoritas"
        case .downloads: return "Descargadas"
        case .storage: return "Almacenamiento"
        case .album: return "Álbum"
        case .artist: return "Artista"
        case .playlist: return "Playlist"
        case .queue: return "Cola"
        case .friends: return "Amigos"
        case .wrapped:return "Estadísticas"
        case .session:return "Nøise Session"
        case .chat: return "Chat"
        }
    }
}
enum ThemeMode: String, CaseIterable, Identifiable {
    case light, dark, oled, system
    var id: String { rawValue }
    var label: String { switch self { case .light: return "Claro"; case .dark: return "Oscuro"; case .oled: return "OLED"; case .system: return "Sistema" } }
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
        Palette(id: "mauve", label: "Malva", rgb: 0x9969af)
    ]
}
extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255)/255, green: Double((hex >> 8) & 255)/255, blue: Double(hex & 255)/255) }
}
@MainActor
final class AppModel: ObservableObject {
    let player = NativePlayer()
    @Published private(set) var catalog: [Track] = []
    @Published private(set) var local: [Track] = []
    @Published private(set) var journal = LibraryJournal()
    @Published private(set) var listening=ListeningJournal()
    @Published private(set) var sessions=ListeningSessions()
    @Published private(set) var statsStatus="Local"
    private var listenTracker=ListeningTracker()
    private var statsTask:Task<Void,Never>?
    @Published private(set) var account: Member?
    @Published private(set) var config: Deployment?
    @Published private(set) var downloadIDs = Set<String>()
    @Published private(set) var downloading = Set<String>()
    @Published private(set) var recentIDs: [String] = []
    @Published private(set) var online = false
    @Published private(set) var busy = false
    @Published private(set) var syncStatus = "Modo local"
    @Published var notification: String?
    @Published var route: Route = .home
    @Published var search = ""
    @Published var settings = false
    @Published private(set) var expandedPlayer = false
    @Published var theme: ThemeMode {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    @Published var paletteID: String {
        didSet { UserDefaults.standard.set(paletteID, forKey: "palette") }
    }
    @Published var lyrics: LyricsDocument?
    @Published var lyricsLoading = false
    @Published var folderName = ""
    @Published var scanningFolder = false
    private let root: URL
    private var client: CloudClient?
    private(set) var store: OfflineStore
    private var byID: [String: Track] = [:]
    private var downloadManifest: [Track] = []
    private let imageMemory = NSCache<NSString, NSImage>()
    private var imageJobs: [String: Task<Data?, Never>] = [:]
    private var generation = UUID()
    private var syncTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var folderTask: Task<Void, Never>?
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var autoSync: Task<Void, Never>?
    private var history: [Route] = []

    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NøiseCore", isDirectory: true)
        store = OfflineStore(root: root.appendingPathComponent("guest"))
        theme = ThemeMode(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "light") ?? .light
        paletteID = UserDefaults.standard.string(forKey: "palette") ?? "lavender"
        imageMemory.countLimit = 120
        imageMemory.totalCostLimit = 64 * 1024 * 1024
        player.resolve = { [weak self] song in
            guard let self else { throw NoiseError.changedAccount }
            return try await self.resolveAudio(song)
        }
        player.localURL={[weak self] track in self?.localAudio(track)}
        player.mixPlanProvider={[weak self] id,rows,index,next in self?.mixPlan(id:id,rows:rows,index:index,next:next)}
        player.onAudioPreferencesChanged={[weak self] prefs in
            guard let self else{return};try? self.store.write(prefs,name:"audio-preferences")
        }
        player.onListenSample={[weak self] track,entry,position,duration,rate,local in
            guard let self,self.account != nil,!track.isLocal else{return}
            let deltas=self.listenTracker.sample(track:track,entry:entry,position:position,duration:duration,rate:rate,local:local,clock:ProcessInfo.processInfo.systemUptime)
            self.recordListening(deltas)
        }
        player.onListenBoundary={[weak self] reason in
            guard let self else{return}
            let deltas=self.listenTracker.boundary(reason);self.recordListening(deltas)
        }
        player.onStarted = { [weak self] song in self?.recordRecent(song) }
        player.onSnapshot = { [weak self] snapshot in
            guard let self else { return }
            try? self.store.write(snapshot, name: "playback")
        }
    }
    var socialClient: CloudClient? { account == nil ? nil : client }
    var color: Color { (Palette.all.first(where: { $0.id == paletteID }) ?? Palette.all[0]).color }
    var library: LibrarySnapshot { journal.view }
    var tracks: [Track] {
        if account == nil { return local }
        let known = Set(catalog.map(\.id))
        return catalog + downloadManifest.filter { !known.contains($0.id) && store.audio($0) != nil }
    }
    var favorites: [Track] { library.favorites.compactMap { byID[$0] } }
    var playlists: [Playlist] {
        library.playlists.enumerated().sorted { a,b in
            if a.element.pinned != b.element.pinned { return a.element.pinned }
            let x = a.element.pinned ? (a.element.raw["libraryOrder"]["pinAt"].number ?? 0) : a.element.lastPlayed
            let y = b.element.pinned ? (b.element.raw["libraryOrder"]["pinAt"].number ?? 0) : b.element.lastPlayed
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }
    var downloaded: [Track] { tracks.filter { downloadIDs.contains($0.id) } }
    var recents: [Track] { recentIDs.compactMap { byID[$0] } }
    var canBack: Bool { !history.isEmpty }
    func track(_ id: String) -> Track? { byID[id] }
    func playlist(_ id: String) -> Playlist? { library.playlists.first { $0.id == id } }
    func items(_ playlist: Playlist) -> [Track] { playlist.trackIDs.compactMap { byID[$0] } }
    func album(_ key: String) -> [Track] {
        tracks.filter { $0.albumKey == key }.sorted {
            if ($0.discNumber ?? 1) != ($1.discNumber ?? 1) { return ($0.discNumber ?? 1) < ($1.discNumber ?? 1) }
            if ($0.trackNumber ?? 0) != ($1.trackNumber ?? 0) { return ($0.trackNumber ?? 0) < ($1.trackNumber ?? 0) }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }
    func artist(_ key: String) -> [Track] { tracks.filter { ([$0.artist] + ($0.artists ?? [])).contains { $0.folded == key } } }
    // Explicit desktop transport action only. Never invoke from play/restore,
    // navigation, artwork, track changes, or lyrics.
    func openExpandedPlayer() {
        guard player.track != nil else{return}
        expandedPlayer=true
    }
    func closeExpandedPlayer(){expandedPlayer=false}
    func navigate(_ next: Route, topLevel: Bool = false) {
        if route == next { return }
        if topLevel { history = [] } else { history.append(route) }
        route = next
    }
    func back() { if let previous = history.popLast() { route = previous } }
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
        autoSync?.cancel()
        autoSync = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { break }
                if let self, self.account != nil { self.sync();self.syncStats() }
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
            try await client.signOut()
            resetWork()
            account = nil; catalog = []; recentIDs = []; journal = LibraryJournal(); downloadIDs = []
            store = OfflineStore(root: root.appendingPathComponent("guest"))
            loadDisk(); syncStatus = "Modo local"; online = false
            route = .home; history = []
        } catch { notification = error.localizedDescription }
    }
    private func resetWork() {
        generation = UUID()
        loadTask?.cancel(); loadTask = nil; syncTask?.cancel(); syncTask = nil;statsTask?.cancel();statsTask=nil; lyricsTask?.cancel(); folderTask?.cancel()
        downloadTasks.values.forEach { $0.cancel() }; downloadTasks = [:]; downloading = []; lyrics = nil
        imageJobs.values.forEach { $0.cancel() }; imageJobs = [:]; imageMemory.removeAllObjects()
        downloadManifest = []
        player.stop();closeExpandedPlayer();listening=ListeningJournal();sessions=ListeningSessions();statsStatus="Local";busy = false; scanningFolder = false
    }
    private func activate(_ member: Member, config: Deployment) {
        account = member
        local = []; folderName = ""
        catalog = []; journal = LibraryJournal(); recentIDs = []; downloadIDs = []
        store = OfflineStore.scoped(root: root, deployment: config, userID: member.id)
        loadDisk(); syncStatus = "Biblioteca local"
    }
    private func loadDisk() {
        do {
            if account != nil {
                catalog = try store.read([Track].self, name: "catalog") ?? []
                downloadManifest = try store.read([Track].self, name: "download-manifest") ?? []
            }
            journal = try store.read(LibraryJournal.self, name: "library") ?? LibraryJournal()
            listening=try store.read(ListeningJournal.self,name:"listening") ?? ListeningJournal()
            sessions=try store.read(ListeningSessions.self,name:"sessions") ?? ListeningSessions()
            try store.write(listening,name:"listening")
            recentIDs = try store.read([String].self, name: "recents") ?? []
            player.audioPreferences=(try store.read(NativeAudioPreferences.self,name:"audio-preferences") ?? NativeAudioPreferences()).normalized
            rebuildIndex()
            if let saved = try store.read(PlaybackSnapshot.self, name: "playback") {
                player.restore(saved, tracks: byID)
            }
        } catch { notification = "No se pudo leer la copia local: " + error.localizedDescription }
    }
    private func rebuildIndex() {
        byID = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        downloadIDs = Set(tracks.filter { store.audio($0) != nil }.map(\.id))
    }
    func refresh() {
        guard account != nil, let client, loadTask == nil else { return }
        let epoch = generation, currentStore = store
        busy = true
        sync();syncStats()
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch { busy = false; loadTask = nil } }
            do {
                _ = try await client.verifyMembership()
                let progressModel = self
                let remote = try await client.catalog { count in
                    await progressModel.reportCatalogProgress(count, epoch: epoch)
                }
                guard generation == epoch else { return }
                try currentStore.write(remote.map { $0.withoutEphemeralCover() }, name: "catalog")
                catalog = remote; rebuildIndex(); online = true
                if player.track == nil, let saved = try? currentStore.read(PlaybackSnapshot.self, name: "playback") {
                    player.restore(saved, tracks: byID)
                }
                syncStatus = journal.pending.isEmpty ? "En línea" : "Cambios pendientes"
            } catch {
                guard generation == epoch, !Task.isCancelled else { return }
                online = false; syncStatus = "Modo local"
                notification = "No se pudo actualizar el catálogo. Se mantiene la copia local."
            }
        }
    }
    private func reportCatalogProgress(_ count: Int, epoch: UUID) {
        if generation == epoch { syncStatus = "Catálogo · \(count) canciones" }
    }
    func isLiked(_ song: Track) -> Bool { library.favorites.contains(song.id) }
    func toggleFavorite(_ song: Track) {
        let removed=isLiked(song)
        edit(LibraryOperation(.favorite,target:song.id,flag:!removed))
        if removed,!isLiked(song),account != nil,!song.isLocal {
            let d=ListeningDelta(track:song,day:ListeningDay.key(Date()),seconds:0,local:false,plays:0,loopMax:0,decision:.removedLikes,entry:UUID(),at:Date())
            recordListening([d])
        }
    }
    func createPlaylist(_ name: String) {
        let text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        edit(LibraryOperation(.createPlaylist, target: UUID().uuidString.lowercased(), text: String(text.prefix(120))))
    }
    func edit(_ proposed: LibraryOperation) {
        var operation = proposed
        if let p = playlist(operation.target) {
            if operation.action == .visibility {
                operation.created = max(operation.created.rounded(.down), (p.raw["visibilityUpdatedAt"].number ?? 0)+1)
            } else if operation.action == .pin {
                if operation.flag == true && playlists.filter({ $0.pinned && $0.id != p.id }).count >= 4 {
                    notification = "Puedes fijar hasta cuatro playlists."; return
                }
                operation.created = max(operation.created.rounded(.down), (p.raw["libraryOrder"]["pinAt"].number ?? 0)+1)
            }
        }
        var updated = journal
        if account == nil { updated.base.apply(operation) } else { updated.pending.append(operation) }
        do {
            try store.write(updated, name: "library")
            journal = updated
            if operation.target==player.originPlaylist,[.mixEnabled,.mixPair,.removeMixPair,.removeTrack,.deletePlaylist].contains(operation.action){player.refreshMix()}
            if account != nil { syncStatus = "Cambios pendientes"; sync() }
        } catch { notification = "No se pudo guardar el cambio: " + error.localizedDescription }
    }
    func sync() {
        guard account != nil, let client, syncTask == nil else { return }
        let epoch = generation, currentStore = store
        syncTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch { syncTask = nil } }
            do {
                repeat {
                    guard generation == epoch else { return }
                    let pending = journal.pending
                    let snapshot = try await client.flush(pending)
                    guard generation == epoch else { return }
                    var updated = journal
                    updated.acknowledge(Set(pending.map(\.id)), remote: snapshot)
                    try currentStore.write(updated, name: "library")
                    journal = updated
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
        guard account != nil,!deltas.isEmpty else{return}
        var stats=listening,localSessions=sessions
        for delta in deltas where !delta.track.isLocal{stats.record(delta);localSessions.record(delta)}
        do{
            try store.write(stats,name:"listening");listening=stats
            try store.write(localSessions,name:"sessions");sessions=localSessions
            statsStatus="Cambios pendientes"
        }catch{notification="No se pudieron guardar las estadísticas locales."}
    }
    func flushListening(){let deltas=listenTracker.flush();recordListening(deltas)}
    func syncStats(){
        guard let client,let uid=account?.id,statsTask==nil else{return}
        let epoch=generation,currentStore=store
        statsTask=Task{[weak self] in
            guard let self else{return}
            defer{if generation==epoch{statsTask=nil}}
            do{
                statsStatus="Sincronizando"
                for _ in 0..<20{
                    let sent=listening.patch,version=listening.version
                    let answer=try await client.syncListeningStats(version:version,rows:sent,expectedUID:uid)
                    guard generation==epoch,account?.id==uid,!Task.isCancelled else{return}
                    var updated=listening
                    if let snapshot=answer.snapshot{updated.integrate(snapshot:snapshot,version:answer.version)}
                    else{updated.acknowledge(sent:sent,version:answer.version)}
                    try currentStore.write(updated,name:"listening");listening=updated
                    if listening.dirty.isEmpty || (answer.snapshot==nil && sent.count<250){break}
                }
                statsStatus=listening.dirty.isEmpty ? "Sincronizado":"Cambios pendientes"
            }catch{
                guard generation==epoch,!Task.isCancelled else{return}
                statsStatus="Estadísticas locales · sin sincronizar"
            }
        }
    }
    func chooseFolder() {
        guard account == nil, let folder = LocalMusic.chooseFolder() else { return }
        let epoch = generation
        folderTask?.cancel(); scanningFolder = true; folderName = folder.lastPathComponent
        folderTask = Task { [weak self] in
            let result = await LocalMusic.scan(folder)
            guard let self, generation == epoch, !Task.isCancelled, account == nil else { return }
            local = result; rebuildIndex(); scanningFolder = false
            if player.track == nil, let saved = try? store.read(PlaybackSnapshot.self, name: "playback") {
                player.restore(saved, tracks: byID)
            }
            if result.isEmpty { notification = "No se encontraron audios compatibles en esta carpeta." }
        }
    }
    func clearFolder() { folderTask?.cancel(); player.stop(); scanningFolder = false; local = []; folderName = ""; rebuildIndex() }
    func play(_ song: Track, in rows: [Track]) {
        var origin:String?
        if case .playlist(let id) = route, playlist(id)?.trackIDs.contains(song.id) == true {
            origin=id
            if playlist(id)?.mix.enabled==true{player.shuffle=false}
            edit(LibraryOperation(.played, target: id))
        }
        player.start(rows, at: song.id,originPlaylist:origin)
    }
    private func mixPlan(id:String,rows:[Track],index:Int,next:Int)->MixPlan? {
        guard let p=playlist(id),p.mix.enabled,rows.indices.contains(index),rows.indices.contains(next),p.trackIDs.contains(rows[index].id),p.trackIDs.contains(rows[next].id),index != next else{return nil}
        let from=rows[index],to=rows[next],mix=p.mix,plan=mix.plan(from.id,to.id)
        let floor:Double
        if index>0,p.trackIDs.contains(rows[index-1].id) {
            let prior=mix.plan(rows[index-1].id,from.id)
            floor=prior.incomingFloor(prior.window(outDuration:rows[index-1].duration,inDuration:from.duration))
        }else{floor=0}
        return try? plan.constrained(outDuration:from.duration,inDuration:to.duration,outgoingFloor:floor)
    }
    func recordRecent(_ track: Track) {
        var next = recentIDs.filter { $0 != track.id }; next.insert(track.id, at: 0)
        recentIDs = Array(next.prefix(100)); try? store.write(recentIDs, name: "recents")
    }
    func localAudio(_ track:Track)->URL? {
        if let path=track.localPath,FileManager.default.fileExists(atPath:path){return URL(fileURLWithPath:path)}
        return store.audio(track)
    }
    private func resolveAudio(_ track: Track) async throws -> URL {
        if let file=localAudio(track){return file}
        guard let client, let source = track.source else { throw NoiseError.missingAudio }
        return try await client.sign(source)
    }
    func toggleDownload(_ track: Track) {
        if downloading.contains(track.id) { downloadTasks[track.id]?.cancel(); return }
        if downloadIDs.contains(track.id) {
            do {
                try store.removeAudio(track); downloadIDs.remove(track.id)
                downloadManifest.removeAll { $0.id == track.id }
                try store.write(downloadManifest, name: "download-manifest")
                rebuildIndex()
            }
            catch { notification = error.localizedDescription }
            return
        }
        guard let client, let source = track.source, !track.isLocal else { return }
        let epoch = generation, currentStore = store
        downloading.insert(track.id)
        downloadTasks[track.id] = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch { downloading.remove(track.id); downloadTasks[track.id] = nil } }
            do {
                let url = try await client.sign(source)
                _ = try await currentStore.download(track, url: url)
                guard generation == epoch else { return }
                downloadIDs.insert(track.id)
                downloadManifest.removeAll { $0.id == track.id }
                downloadManifest.append(track.withoutEphemeralCover())
                try currentStore.write(downloadManifest, name: "download-manifest")
                _ = await artwork(track)
            } catch {
                guard generation == epoch, !Task.isCancelled else { return }
                notification = "No se pudo descargar " + track.title + ". " + error.localizedDescription
            }
        }
    }
    func artwork(_ track: Track) async -> NSImage? {
        if let cover = track.cover, cover.hasPrefix("data:"), let comma = cover.firstIndex(of: ","),
           let bytes = Data(base64Encoded: String(cover[cover.index(after: comma)...])) { return NSImage(data: bytes) }
        guard let key = track.coverKey else { return nil }
        let currentStore = store, epoch = generation
        if let image = imageMemory.object(forKey: key as NSString) { return image }
        if let job = imageJobs[key] {
            let data = await job.value
            guard generation == epoch else { return nil }
            return imageMemory.object(forKey: key as NSString) ?? data.flatMap { NSImage(data: $0) }
        }
        let job = Task<Data?, Never> { [weak self] in
            guard let self else { return nil }
            let data: Data
            if let cached = currentStore.artwork(key), let bytes = try? Data(contentsOf: cached), NSImage(data: bytes) != nil {
                data = bytes
            } else if let client = self.client {
                do {
                    let bytes = try await client.artwork(key)
                    try Task.checkCancellation()
                    guard self.generation == epoch, NSImage(data: bytes) != nil else { return nil }
                    _ = try? currentStore.cacheArtwork(bytes, key: key); data = bytes
                } catch { return nil }
            } else { return nil }
            guard self.generation == epoch, let image = NSImage(data: data) else { return nil }
            let cost = Int(min(16_000_000, max(1, image.size.width * image.size.height * 4)))
            self.imageMemory.setObject(image, forKey: key as NSString, cost: cost)
            return data
        }
        imageJobs[key] = job
        let data = await job.value
        guard generation == epoch else { return nil }
        imageJobs[key] = nil
        return imageMemory.object(forKey: key as NSString) ?? data.flatMap { NSImage(data: $0) }
    }
    func loadLyrics(for track: Track?) {
        lyricsTask?.cancel(); lyrics = nil; lyricsLoading = false
        guard let track else { return }
        let epoch = generation, currentStore = store
        let key = "lyrics-" + OfflineStore.digest(track.id)
        if let cached = try? currentStore.read(LyricsDocument.self, name: key) { lyrics = cached; return }
        guard let client, account != nil else { return }
        lyricsLoading = true
        lyricsTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == epoch && player.track?.id == track.id { lyricsLoading = false } }
            do {
                let result = try await client.lyrics(track)
                guard generation == epoch, player.track?.id == track.id, !Task.isCancelled else { return }
                lyrics = result
                if let result { try? currentStore.write(result, name: key) }
            } catch { }
        }
    }
}
