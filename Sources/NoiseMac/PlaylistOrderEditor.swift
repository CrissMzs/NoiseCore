import SwiftUI
import NoiseCore

@MainActor
struct PlaylistOrderEditor:View {
    private struct Row:Identifiable { let id=UUID();let trackID:String }
    @ObservedObject var model:AppModel
    let playlist:Playlist
    @State private var draft:[Row]
    @State private var message=""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let owner:String?
    init(model:AppModel,playlist:Playlist) {
        self.model=model;self.playlist=playlist
        owner=model.account?.id
        _draft=State(initialValue:playlist.trackIDs.map { Row(trackID:$0) })
    }
    private var changed:Bool { draft.map(\.trackID) != playlist.trackIDs }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("Reordenar "+playlist.name).font(.title2.bold()).lineLimit(2)
            List {
                ForEach(Array(draft.enumerated()),id:\.element.id) { index,entry in
                    HStack(spacing:12) {
                        Text("\(index+1)").monospacedDigit().font(.caption).foregroundStyle(.secondary).frame(width:28,alignment:.trailing)
                        let song=model.track(entry.trackID)
                        SongArt(model:model,track:song,radius:8).frame(width:44,height:44)
                        VStack(alignment:.leading,spacing:3) {
                            Text(song?.title ?? "Canción no disponible").lineLimit(1).font(.headline)
                            Text(song?.artistLabel ?? "Referencia conservada").lineLimit(1).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        IconButton(symbol:"chevron.up",label:"Subir canción"){move(index,index-1)}.disabled(index==0)
                        IconButton(symbol:"chevron.down",label:"Bajar canción"){move(index,index+1)}.disabled(index==draft.count-1)
                    }.padding(.vertical,4)
                }.onMove { from,to in
                    withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)) { draft.move(fromOffsets:from,toOffset:to) }
                }
            }.listStyle(.plain)
            HStack {
                Text(message.isEmpty ? (changed ? "Cambios sin guardar":"Arrastra las canciones para cambiar su orden."):message)
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancelar"){dismiss()}
                Button("Guardar"){
                    guard owner==model.account?.id,let current=model.playlist(playlist.id) else {message="La cuenta o playlist cambió.";return}
                    let order=draft.map(\.trackID)
                    guard current.trackIDs==playlist.trackIDs else {
                        message="La playlist cambió. Cierra y vuelve a abrir el editor.";return
                    }
                    model.edit(LibraryOperation(.reorderTracks,target:playlist.id,trackIDs:order))
                    if model.playlist(playlist.id)?.trackIDs==order { dismiss() }
                    else { message="No se pudo guardar el orden local." }
                }.buttonStyle(.borderedProminent).disabled(!changed)
            }
        }.padding(24).frame(minWidth:550,idealWidth:660,minHeight:440,idealHeight:620)
    }
    private func move(_ from:Int,_ to:Int) {
        guard draft.indices.contains(from),draft.indices.contains(to) else{return}
        withAnimation(reduceMotion ? nil:.easeInOut(duration:0.18)) {
            let entry=draft.remove(at:from);draft.insert(entry,at:to)
        }
    }
}
