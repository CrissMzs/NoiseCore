import SwiftUI
import AppKit
import NoiseCore

enum MusicShareTarget:Identifiable{
    case song(Track),playlist(Playlist),resolve,fromChat(String)
    var id:String{switch self{case .song(let song):"song:"+song.id;case .playlist(let list):"playlist:"+list.id;case .resolve:"resolve";case .fromChat(let code):"chat:"+code}}
}
@MainActor
struct MusicSharePanel:View{
    @ObservedObject var model:AppModel
    let target:MusicShareTarget
    @Environment(\.dismiss) private var dismiss
    @State private var guest:GuestSongLink?
    @State private var code=""
    @State private var input=""
    @State private var playlist:SharedPlaylist?
    @State private var busy=false
    @State private var error=""
    @State private var copied=false
    @AppStorage("noiseReferenceBase") private var referenceBase="https://crissmzs.github.io/sonora/"
    private var incoming:MusicReference?{URL(string:referenceBase).flatMap{MusicReference(input,base:$0)}}
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{Text(title).font(.title2.bold());Spacer();IconButton(symbol:"xmark",label:"Cerrar"){dismiss()}}
            switch target{
            case .song(let track):
                HStack{SongArt(model:model,track:track).frame(width:64);VStack(alignment:.leading){Text(track.title).font(.headline);Text(track.artistLabel).foregroundStyle(.secondary)}}
                Text("Cualquiera que tenga el enlace de invitado podrá escuchar solamente esta canción durante 24 horas.").font(.callout)
                if let guest{
                    output(guest.url.absoluteString)
                    HStack{ShareLink(item:guest.url);Spacer();Text("Caduca "+guest.expires.formatted(date:.abbreviated,time:.shortened)).font(.caption)}
                }else{Button("Crear enlace de invitado (24 h)"){run{guest=try await model.guestLink(track)}}.buttonStyle(.borderedProminent).disabled(busy)}
            case .playlist(let list):
                Text(list.name).font(.headline);Text("Comparte tu playlist pública original por código de Nøise.").foregroundStyle(.secondary)
                if !code.isEmpty{output(code);ShareLink(item:code)}
                else{Button("Generar código"){run{code=try await model.playlistCode(list)}}.buttonStyle(.borderedProminent).disabled(busy)}
            case .resolve,.fromChat:
                TextField("Código o enlace Nøise",text:$input).textFieldStyle(.roundedBorder)
                Button("Abrir referencia"){openReference()}.buttonStyle(.borderedProminent).disabled(busy || incoming==nil)
                if let playlist{
                    Text(playlist.name).font(.title3.bold())
                    if let name=playlist.owner{
                        if let uid=playlist.ownerID{Button(name){dismiss();model.navigate(.person(uid))}.buttonStyle(.plain)}
                        else{Text(name).foregroundStyle(.secondary)}
                    }
                    if playlist.ownerID != nil,playlist.playlistID != nil,playlist.ownerID != model.account?.id{
                        Button(model.isLinked(playlist) ? "Quitar de biblioteca":"Guardar en biblioteca"){run{try await model.followPlaylist(playlist)}}.disabled(busy || model.linkedBusy)
                    }
                    let rows=playlist.trackIDs.compactMap{model.track($0)}.filter{!$0.isLocal && $0.visible != false}
                    CollectionCover(model:model,tracks:rows,cover:playlist.cover).frame(width:108)
                    Text("\(rows.count) de \(playlist.trackIDs.count) canciones disponibles").font(.caption)
                    if !rows.isEmpty{Button{model.playShared(playlist);dismiss()}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)}
                    ScrollView{LazyVStack(alignment:.leading){ForEach(rows){song in HStack{SongArt(model:model,track:song).frame(width:38);Text(song.title);Spacer();Text(song.artistLabel).foregroundStyle(.secondary)}.font(.callout)}}}.frame(maxHeight:250)
                }
            }
            if busy{ProgressView().controlSize(.small)}
            if !error.isEmpty{Text(error).foregroundStyle(.secondary).font(.callout)}
        }.padding(24).frame(width:450).task{
            if case .fromChat(let code)=target{input=code;run{playlist=try await model.sharedPlaylist(code)}}
            await model.refreshLinked()
        }
    }
    private func openReference(){
        guard let incoming else{return}
        switch incoming.reference {
        case .playlist(let code):run{playlist=try await model.sharedPlaylist(code)}
        case .profile(let id):
            guard model.account != nil,!model.isOffline else{error="Inicia sesión y conéctate para abrir este perfil.";return}
            dismiss();model.navigate(.person(id))
        case .song(let id):
            guard let song=model.track(id),!song.isLocal,song.visible != false else {error="Canción no disponible en tu biblioteca.";return}
            guard !model.share.active else{error="Finaliza Nøise Share antes de abrir una canción.";return}
            dismiss();model.playBookmark(MusicBookmark(track:id,time:incoming.position ?? 0))
        }
    }
    private var title:String{switch target{case .song:"Compartir canción";case .playlist:"Compartir playlist";case .resolve,.fromChat:"Abrir código Nøise"}}
    private func output(_ value:String)->some View{
        HStack{
            Text(value).font(.system(.callout,design:.monospaced)).textSelection(.enabled).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
            Button(copied ? "Copiado":"Copiar"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(value,forType:.string);copied=true}
        }.padding(11).background(.quaternary.opacity(0.3),in:RoundedRectangle(cornerRadius:8))
    }
    private func run(_ work:@escaping @MainActor ()async throws->Void){
        guard !busy else{return}
        busy=true;error=""
        Task{@MainActor in defer{busy=false};do{try await work()}catch{self.error=error.localizedDescription}}
    }
}
