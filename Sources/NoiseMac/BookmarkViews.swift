import SwiftUI
import NoiseCore

@MainActor
struct BookmarkPage:View {
    @ObservedObject var model:AppModel
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            Text("Marcadores musicales").font(.largeTitle.bold())
            Text("Tus momentos favoritos · "+(model.account == nil ? "En este Mac":model.syncStatus)).foregroundStyle(.secondary)
            BookmarkRows(model:model,rows:model.bookmarks)
        }
    }
}
@MainActor
struct BookmarkEditor:View {
    @ObservedObject var model:AppModel
    let song:Track
    @Environment(\.dismiss) private var dismiss
    @State private var time=""
    @State private var name=""
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack{Text("Marcadores musicales").font(.title2.bold());Spacer();IconButton(symbol:"xmark",label:"Cerrar"){dismiss()}}
            HStack(spacing:12){
                SongArt(model:model,track:song,radius:12).frame(width:64,height:64)
                VStack(alignment:.leading){Text(song.title).font(.headline);Text(song.artistLabel).foregroundStyle(.secondary)}
            }
            TextField("Posición (segundos)",text:$time).textFieldStyle(.roundedBorder)
            if model.player.track?.id==song.id {
                Button("Usar posición actual · "+durationLabel(model.player.position)){time=String(format:"%.2f",model.player.position)}
                    .buttonStyle(.borderless)
            }
            TextField("Nombre (opcional)",text:$name).textFieldStyle(.roundedBorder)
            Button{if let seconds=Double(time.replacingOccurrences(of:",",with:".")){model.addBookmark(song,time:seconds,label:name);name=""}}label:{Label("Guardar marcador",systemImage:"bookmark.fill")}
                .buttonStyle(.borderedProminent).disabled(Double(time.replacingOccurrences(of:",",with:"."))==nil)
            Divider()
            ScrollView {BookmarkRows(model:model,rows:model.bookmarks.filter{$0.track==song.id})}.frame(maxHeight:270)
        }.padding(24).frame(width:475)
            .onAppear {time=String(format:"%.2f",model.player.track?.id==song.id ? model.player.position:0)}
    }
}
@MainActor
private struct BookmarkRows:View {
    @ObservedObject var model:AppModel
    let rows:[MusicBookmark]
    @State private var rename:MusicBookmark?
    @State private var remove:MusicBookmark?
    @State private var confirmRemove=false
    @State private var label=""
    @AppStorage("noiseReferenceBase") private var base="https://crissmzs.github.io/sonora/"
    var body:some View {
        if rows.isEmpty {
            EmptyMessage(icon:"bookmark",title:"Sin marcadores",detail:"Guarda un momento desde las opciones de la canción.")
        } else {
            LazyVStack(spacing:7) {
                ForEach(rows){row in
                    let song=model.track(row.track)
                    HStack(spacing:9){
                        Button{model.playBookmark(row)}label:{
                            HStack(spacing:11){
                                SongArt(model:model,track:song,radius:8).frame(width:43,height:43)
                                VStack(alignment:.leading,spacing:4){
                                    Text(row.label.isEmpty ? song?.title ?? "Marcador":row.label).font(.headline).lineLimit(1)
                                    Text([row.label.isEmpty ? nil:song?.title,durationLabel(row.time)].compactMap{$0}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName:"play.fill").foregroundStyle(model.color)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(song==nil)
                        if let song,!song.isLocal,song.visible != false,let root=URL(string:base),let url=row.referenceURL(base:root){
                            ShareLink(item:url){Image(systemName:"link").frame(width:24,height:24)}.buttonStyle(.borderless).help("Compartir marcador")
                        }
                        IconButton(symbol:"pencil",label:"Editar marcador"){label=row.label;rename=row}
                        IconButton(symbol:"trash",label:"Eliminar marcador"){remove=row;confirmRemove=true}
                    }.padding(9).background(.secondary.opacity(0.055),in:RoundedRectangle(cornerRadius:11))
                }
            }
            .sheet(item:$rename){row in
                VStack(alignment:.leading,spacing:14){
                    Text("Editar marcador").font(.title2.bold())
                    TextField("Nombre",text:$label).textFieldStyle(.roundedBorder)
                    HStack{Button("Cancelar"){rename=nil};Spacer();Button("Guardar"){model.edit(LibraryOperation(.renameBookmark,target:row.id,text:label));rename=nil}.buttonStyle(.borderedProminent)}
                }.padding(22).frame(width:330)
            }
            .confirmationDialog("¿Eliminar marcador?",isPresented:$confirmRemove){
                Button("Eliminar",role:.destructive){if let remove{model.edit(LibraryOperation(.removeBookmark,target:remove.id))};remove=nil}
                Button("Cancelar",role:.cancel){remove=nil}
            }
        }
    }
}
