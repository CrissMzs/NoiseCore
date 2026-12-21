import SwiftUI
import AuthenticationServices
import NoiseCore

@MainActor
struct SpotifySettings: View {
    @ObservedObject var model: AppModel
    @Environment(\.webAuthenticationSession) private var session
    @State private var busy = false
    @State private var message = ""
    var body: some View {
        if model.account != nil {
            VStack(alignment:.leading,spacing:12) {
                Text("Spotify").font(.title3.bold())
                Picker("Tienda",selection:$model.provider) {
                    ForEach(CatalogProvider.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).onChange(of:model.provider) { _,value in
                    try? model.store.write(value,name:"catalog-provider")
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
                            } catch { message = error.localizedDescription }
                        }
                    }
                } else {
                    Text("Registra esta URL de redirección en tu aplicación de Spotify.").font(.callout)
                    Text(SpotifyLogin.callback).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    HStack {
                        TextField("Client ID",text:$model.spotifyID).textFieldStyle(.roundedBorder)
                        Button("Conectar") { Task { await connect() } }.disabled(model.isOffline)
                        if busy { ProgressView().controlSize(.small) }
                    }.disabled(busy)
                }
                if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            }
        }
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

@MainActor
struct SpotifyImport: View {
    @ObservedObject var model: AppModel
    @State private var choices: [StoreItem] = []
    @State private var results: [String] = []
    @State private var title = ""
    @State private var message = ""
    @State private var task: Task<Void,Never>?
    @State private var download = false
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Menu("Importar de Spotify") {
                    Button("Tus me gusta") { load(library:false) }
                    Button("Mis playlists") { load(library:true) }
                    if !choices.isEmpty {
                        Divider()
                        ForEach(choices) { item in Button(item.title) { load(library:false,item:item) } }
                    }
                }.fixedSize().disabled(task != nil)
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancelar") { task?.cancel();task = nil;message = "" }
                }
                if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            if !choices.isEmpty && task == nil && results.isEmpty {
                Menu("Elegir playlist") { ForEach(choices) { item in Button(item.title) { load(library:false,item:item) } } }.fixedSize()
            }
            if !results.isEmpty {
                HStack {
                    TextField("Nombre",text:$title)
                    Toggle("Descargar",isOn:$download)
                    Button("Guardar en biblioteca") {
                        do { try model.saveImport(title,ids:results,download:download);results = [] }
                        catch { message = error.localizedDescription }
                    }.buttonStyle(.borderedProminent).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.onDisappear { task?.cancel(); task = nil }
    }
    private func load(library: Bool, item: StoreItem? = nil) {
        guard let service = model.spotify else { return }
        results = []
        title = item?.title ?? "Me gusta · Spotify"
        message = "Consultando Spotify…"
        let tracks = model.catalog
        task = Task {
            defer { if !Task.isCancelled { task = nil } }
            do {
                let index = await Task.detached(priority:.utility) { StoreMatchIndex(catalog:tracks) }.value
                var offset = 0, found = [String](), lists = [StoreItem](), seen = Set<String>()
                var missing = 0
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
                        else { missing += 1 }
                    }
                    message = "\(offset) revisadas"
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
