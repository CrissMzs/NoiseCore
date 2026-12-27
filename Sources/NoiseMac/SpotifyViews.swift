import SwiftUI
import Combine
import AuthenticationServices
import NoiseCore

@MainActor
struct SpotifySettings: View {
    let model:AppModel
    @State private var revision=0
    @Environment(\.webAuthenticationSession) private var session
    @State private var busy = false
    @State private var message = ""
    var body: some View {
        let _=revision
        Group{if model.account != nil {
            VStack(alignment:.leading,spacing:12) {
                Text("Spotify").font(.title3.bold())
                Picker("Tienda",selection:Binding(get:{model.provider},set:{model.provider=$0})) {
                    ForEach(CatalogProvider.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).onChange(of:model.provider) { _,value in
                    let store=model.store;Task.detached(priority:.utility){try? store.write(value,name:"catalog-provider")}
                }
                if let spotify = model.spotify {
                    Button("Desconectar Spotify") {
                        Task {
                            do {
                                try await spotify.disconnect()
                                guard model.spotify === spotify else { return }
                                model.spotify = nil
                                model.provider = .automatic
                                try model.store.removeState(name:"spotify-linked")
                                try model.store.removeState(name:"spotify-import")
                            } catch { message = error.localizedDescription }
                        }
                    }
                } else {
                    Text("Registra esta URL de redirección en tu aplicación de Spotify.").font(.callout)
                    Text(SpotifyLogin.callback).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    HStack {
                        TextField("Client ID",text:Binding(get:{model.spotifyID},set:{model.spotifyID=$0})).textFieldStyle(.roundedBorder)
                        Button("Conectar") { Task { await connect() } }.disabled(model.isOffline)
                        if busy { ProgressView().controlSize(.small) }
                    }.disabled(busy)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            }
        }}.onReceive(model.$provider.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$spotify.receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.$spotifyID.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
        .onReceive(model.settingsChanges){_ in revision+=1}
    }
    private func connect() async {
        let disk = model.store
        busy = true
        message = ""
        defer { busy = false }
        do {
            let login = try SpotifyLogin(client:model.spotifyID.trimmingCharacters(in:.whitespacesAndNewlines))
            try disk.write(login.client,name:"spotify-id")
            let url = try await session.authenticate(using:login.url,callbackURLScheme:SpotifyLogin.scheme)
            guard model.store.root == disk.root, !model.isOffline else { return }
            let service = SpotifyCatalog(scope:disk.root.lastPathComponent,client:login.client)
            try await service.connect(login,callback:url)
            guard model.store.root == disk.root else { return }
            try disk.write(true,name:"spotify-linked")
            model.spotifyID = login.client
            model.spotify = service
            model.setStoreEnabled(true)
        } catch { message = error.localizedDescription }
    }
}

private struct SpotifyMissing:Codable,Equatable {
    let link:String,title:String,artist:String,album:String
    let duration:Double
    init(_ item:StoreItem,link:String){self.link=link;title=item.title;artist=item.artist;album=item.album;duration=item.duration}
    func match(_ catalog:[Track])->Track? {
        let candidates=catalog.filter { row in
            row.title.folded==title.folded && (row.artist.folded==artist.folded || (row.artists ?? []).contains(where:{$0.folded==artist.folded})) &&
            (duration<=0 || abs(row.duration-duration)<=3)
        }
        if let exact=candidates.first(where:{!album.isEmpty && $0.albumLabel.folded==album.folded}){return exact}
        return candidates.count==1 ? candidates.first:nil
    }
}
private struct ImportProgress: Codable {
    var playlist: String?
    var name: String
    var offset: Int
    var found: [String]
    var missing: Int
    var complete: Bool
    var missingLinks:[String]?
    var missingRows:[SpotifyMissing]?
    var source: StoreItem? {
        guard let playlist else { return nil }
        return StoreItem(spotify:.object(["name":.string(name),"id":.string(playlist)]),kind:.playlist)
    }
}

@MainActor
struct SpotifyImport: View {
    @ObservedObject var model: AppModel
    @State private var checkpoint: ImportProgress?
    @State private var choices: [StoreItem] = []
    @State private var results: [String] = []
    @State private var title = ""
    @State private var message = ""
    @State private var task: Task<Void,Never>?
    @State private var download = false
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                if let checkpoint, task == nil {
                    if !checkpoint.complete {
                        Button("Reanudar · " + String(checkpoint.offset)) { load(library:false,item:checkpoint.source,resume:checkpoint) }
                    }
                    Button("Descartar") { discard() }
                }
                Menu("Importar de Spotify") {
                    Button("Tus me gusta") { load(library:false) }
                    Button("Mis playlists") { load(library:true) }
                    if !choices.isEmpty {
                        Divider()
                        ForEach(choices) { item in Button(item.title) { load(library:false,item:item) } }
                    }
                }.fixedSize().disabled(task != nil || checkpoint != nil)
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Pausar") { task?.cancel();task = nil;message = "" }
                }
                if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            if !choices.isEmpty && task == nil && checkpoint == nil {
                Menu("Elegir playlist") { ForEach(choices) { item in Button(item.title) { load(library:false,item:item) } } }.fixedSize()
            }
            if let saved=checkpoint,saved.complete,model.telegram.owner,let missing=saved.missingLinks,!missing.isEmpty {
                Button("Añadir "+String(missing.count)+" faltantes a la cola de Telegram"){
                    let accepted=model.telegram.enqueueLinks(missing)
                    guard !accepted.isEmpty else{message="La cola de Telegram está llena o no disponible.";return}
                    var next=saved;next.missingLinks=missing.filter{!accepted.contains($0)}
                    do{try model.store.write(next,name:"spotify-import");checkpoint=next;message="Solicitudes preparadas · "+String(accepted.count);model.navigate(.telegram)}
                    catch{message=error.localizedDescription}
                }
            }
            if let saved=checkpoint,saved.complete,let missing=saved.missingRows,!missing.isEmpty {
                Button("Revisar faltantes ya publicados"){recheck(saved)}
            }
            if !results.isEmpty {
                HStack {
                    TextField("Nombre",text:$title)
                    Toggle("Descargar",isOn:$download)
                    Button("Guardar en biblioteca") {
                        do { try model.saveImport(title,ids:results,download:download);discard() }
                        catch { message = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.onAppear {
            checkpoint = try? model.store.read(ImportProgress.self,name:"spotify-import")
            if let saved = checkpoint {
                title = saved.name
                if saved.complete { results = saved.found }
                message = "\(saved.name) · \(saved.found.count) únicas · \(saved.missing) sin coincidencia"
            }
        }.onDisappear { task?.cancel(); task = nil }
    }
    private func recheck(_ saved:ImportProgress) {
        var changed=saved,known=Set(saved.found),stillMissing:[SpotifyMissing]=[]
        for row in saved.missingRows ?? [] {
            if let match=row.match(model.catalog){
                if known.insert(match.id).inserted{changed.found.append(match.id)}
                changed.missing=max(0,changed.missing-1)
            }else{stillMissing.append(row)}
        }
        changed.missingRows=stillMissing
        let missing=Set(stillMissing.map(\.link));changed.missingLinks=changed.missingLinks?.filter{missing.contains($0)}
        do{try model.store.write(changed,name:"spotify-import");checkpoint=changed;results=changed.found;message="\(changed.found.count) disponibles · \(changed.missing) faltantes"}
        catch{message=error.localizedDescription}
    }
    private func discard() {
        do {
            try model.store.removeState(name:"spotify-import")
            checkpoint = nil
            results = []
            message = ""
        } catch { message = error.localizedDescription }
    }
    private func load(library: Bool, item: StoreItem? = nil, resume: ImportProgress? = nil) {
        guard let service = model.spotify else { return }
        results = []
        title = item?.title ?? "Me gusta · Spotify"
        message = "Consultando Spotify…"
        guard resume?.playlist == nil || item != nil else { message = "Playlist no válida"; return }
        let tracks = model.catalog
        let activityID=UUID()
        model.spotifyImportActivity=(activityID,"Consultando Spotify")
        task = Task {
            defer {
                if model.spotifyImportActivity?.id == activityID { model.spotifyImportActivity=nil }
                if !Task.isCancelled { task = nil }
            }
            do {
                let index = await Task.detached(priority:.utility) { StoreMatchIndex(catalog:tracks) }.value
                var offset = resume?.offset ?? 0, found = resume?.found ?? [], lists = [StoreItem]()
                var seen = Set(found)
                var missing = resume?.missing ?? 0
                var missingLinks=resume?.missingLinks ?? []
                var seenMissing=Set(missingLinks)
                var missingRows=resume?.missingRows ?? []
                seenMissing.formUnion(missingRows.map(\.link))
                while true {
                    try Task.checkCancellation()
                    guard !model.isOffline, model.spotify === service else { throw NoiseError.changedAccount }
                    let page = try await service.page(kind:library ? .playlist : .track,index:offset,context:item,personal:item == nil)
                    try Task.checkCancellation()
                    guard model.spotify === service else { throw NoiseError.changedAccount }
                    offset += page.advance
                    missing += page.advance - page.items.count
                    for row in page.items {
                        if library { if seen.insert(row.id).inserted { lists.append(row) } }
                        else if let track = index.match(row) { if seen.insert(track.id).inserted { found.append(track.id) } }
                        else { missing += 1;if let link=row.telegramLink,seenMissing.insert(link).inserted{missingLinks.append(link);missingRows.append(SpotifyMissing(row,link:link))} }
                    }
                    if !library {
                        let saved = ImportProgress(playlist:item?.remoteID,name:title,offset:offset,found:found,missing:missing,complete:!page.hasNext,missingLinks:missingLinks,missingRows:missingRows)
                        try model.store.write(saved,name:"spotify-import")
                        checkpoint = saved
                    }
                    message = "\(offset) revisadas"
                    if model.spotifyImportActivity?.id == activityID { model.spotifyImportActivity=(activityID,message) }
                    if !page.hasNext { break }
                }
                if library { choices = lists; message = "\(lists.count) playlists" }
                else {
                    results = found
                    message = "\(found.count) únicas en Nøise · \(missing) sin coincidencia · \(offset-found.count-missing) repetidas"
                }
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
}
