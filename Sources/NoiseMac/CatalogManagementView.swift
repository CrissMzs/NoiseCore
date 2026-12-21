import SwiftUI
import NoiseCore

@MainActor
struct CatalogManagementView:View {
    @ObservedObject var model:AppModel
    @State private var access:CatalogPrivileges?
    @State private var query=""
    @State private var editing:Track?
    @State private var deleting:Track?
    @State private var error=""
    @State private var limit=60
    @State private var showStorage=false
    @State private var showBulk=false
    @State private var showGenres=false
    @State private var optimize:Track?
    private var rows:[Track] {
        let clean=query.folded
        return model.catalog.filter { clean.isEmpty || ($0.title+" "+$0.artistLabel+" "+$0.albumLabel).folded.contains(clean) }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Administrar catálogo").font(.largeTitle.bold())
            if model.isOffline {
                EmptyMessage(icon:"wifi.slash",title:"Sin conexión",detail:"Los cambios del catálogo compartido necesitan conexión.")
            } else if let access {
                if access.owner || access.deleteTracks {
                    if access.owner{
                        HStack{
                            Button{showStorage=true}label:{Label("Almacenamiento y simulador",systemImage:"chart.bar.xaxis")}
                            Button{showBulk=true}label:{Label("Metadatos",systemImage:"gearshape.2")}
                            Button{showGenres=true}label:{Label("Géneros",systemImage:"music.note.list")}
                        }.buttonStyle(.bordered).disabled(model.catalogMutation)
                    }
                    TextField("Buscar canción, artista o álbum",text:$query).textFieldStyle(.roundedBorder)
                        .onChange(of:query){_,_ in limit=60}
                    let found=rows
                    Text("\(found.count) canciones").font(.caption).foregroundStyle(.secondary)
                    LazyVStack(spacing:6) {
                        ForEach(found.prefix(limit)) { song in
                            HStack(spacing:12) {
                                SongArt(model:model,track:song,radius:8).frame(width:44,height:44)
                                VStack(alignment:.leading,spacing:3) {
                                    Text(song.title).font(.headline).lineLimit(1)
                                    Text(song.artistLabel+" · "+song.albumLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if access.owner {
                                    if song.sources["original"] != nil,song.quality != "128"{
                                        Button("Optimizar"){optimize=song}.disabled(song.id==model.player.track?.id)
                                    }
                                    Button("Editar metadatos"){editing=song}
                                }
                                if access.deleteTracks { Button(role:.destructive){deleting=song}label:{Image(systemName:"trash")}.help("Eliminar del catálogo compartido") }
                            }.padding(8).background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:10))
                        }
                    }.disabled(model.catalogMutation || model.busy)
                    if found.count>limit { Button("Mostrar más"){limit+=60} }
                } else {
                    EmptyMessage(icon:"lock.shield",title:"Acceso restringido",detail:"Tu cuenta no tiene permisos para administrar estas canciones.")
                }
            } else if error.isEmpty {
                ProgressView("Comprobando permisos…").controlSize(.small)
            }
            if model.catalogMutation { ProgressView("Aplicando cambios…").controlSize(.small) }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary).font(.callout);Button("Comprobar acceso"){Task{await loadAccess()}} }
        }.task(id:[model.account?.id ?? "",String(model.isOffline)]) { await loadAccess() }
        .sheet(item:$editing) { song in CatalogMetadataEditor(model:model,song:song) }
        .sheet(isPresented:$showStorage){CloudStoragePanel(model:model)}
        .sheet(isPresented:$showBulk){CatalogBulkPanel(model:model)}
        .sheet(isPresented:$showGenres){GenreMaintenancePanel(model:model)}
        .sheet(item:$optimize){track in OptimizeTrackPanel(model:model,track:track)}
        .alert("Eliminar del catálogo compartido",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { song in
            Button("Cancelar",role:.cancel){}
            Button("Eliminar de R2",role:.destructive) {
                Task {
                    do { try await model.mutateCatalog(song,edit:nil) }
                    catch { self.error=error.localizedDescription }
                }
            }
        } message: { song in Text("Se retirará «"+song.title+"» de la biblioteca compartida. Las copias que ya estén descargadas permanecerán localmente.") }
    }
    private func loadAccess() async {
        access=nil;error=""
        guard !model.isOffline, model.account != nil else { return }
        do { access=try await model.catalogPrivileges() }
        catch { self.error=error.localizedDescription }
    }
}
@MainActor
private struct CatalogMetadataEditor:View {
    @ObservedObject var model:AppModel
    let song:Track
    @State private var edit:CatalogMetadataEdit
    @State private var artistLines:String
    @State private var status=""
    @Environment(\.dismiss) private var dismiss
    init(model:AppModel,song:Track) {
        self.model=model;self.song=song
        let values=CatalogMetadataEdit(song)
        _edit=State(initialValue:values);_artistLines=State(initialValue:values.artists.joined(separator:"\n"))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(song.title).font(.title2.bold()).lineLimit(2)
            Form {
                TextField("Artista visible",text:$edit.artist)
                VStack(alignment:.leading) {
                    Text("Artistas (uno por línea)").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text:$artistLines).font(.body).frame(height:82).border(.secondary.opacity(0.15))
                }
                TextField("Álbum",text:$edit.album)
                TextField("Artista del álbum",text:$edit.albumArtist)
                Stepper("Pista: \(edit.trackNumber)",value:$edit.trackNumber,in:0...999)
                Stepper("Disco: \(edit.discNumber)",value:$edit.discNumber,in:1...999)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if model.catalogMutation { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancelar"){dismiss()}.disabled(model.catalogMutation)
                Button("Guardar"){
                    Task {
                        do { try await model.mutateCatalog(song,edit:edit);dismiss() }
                        catch { status=error.localizedDescription }
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled(edit.request==nil || model.catalogMutation || model.isOffline || model.busy)
            }
        }.padding(24).frame(width:460).interactiveDismissDisabled(model.catalogMutation)
        .onChange(of:artistLines){_,v in edit.artists=v.split(separator:"\n").map(String.init)}
    }
}
