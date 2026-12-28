import SwiftUI
import NoiseCore

@MainActor
struct ChatAttachment:View{
    @ObservedObject var model:AppModel
    let reference:ChatReference
    var body:some View{
        switch reference {
        case .song(let id):
            if let song=model.track(id),!song.isLocal,song.visible != false{
                Button{model.play(song,in:[song])}label:{
                    HStack{
                        SongArt(model:model,track:song,radius:7).frame(width:44,height:44)
                        VStack(alignment:.leading){Text(song.title).bold();Text(song.artistLabel).font(.caption)}.lineLimit(1)
                        Image(systemName:"play.fill")
                    }.padding(5).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }else{Text("Canción no disponible").font(.caption)}
        case .profile(let id):
            let person=id==model.account?.id ? model.socialDirectory?.profile:model.socialDirectory?.people.first{$0.id==id}
            Button{model.navigate(.person(id))}label:{HStack{ShareAvatar(model:model,name:person?.name ?? "Perfil de Nøise",reference:person?.avatar,size:38);Text(person?.name ?? "Perfil de Nøise");Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.plain)
        case .playlist(let code):
            Button{model.shareTarget = .fromChat(code)}label:{Label("Abrir playlist compartida",systemImage:"music.note.list")}.buttonStyle(.plain).disabled(model.isOffline)
        }
    }
}

@MainActor
struct ChatAttachmentPicker:View{
    @ObservedObject var model:AppModel
    @ObservedObject var conversation:Conversation
    @State private var query=""
    @State private var busy=false
    @State private var failure=""
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{Text("Adjuntar a la conversación").font(.headline);Spacer();Button("Cerrar"){dismiss()}}
            TextField("Buscar canción o playlist",text:$query).textFieldStyle(.roundedBorder)
            ScrollView{
                LazyVStack(alignment:.leading,spacing:10){
                    Button{attach(.profile(conversation.uid))}label:{Label("Mi perfil",systemImage:"person.crop.circle")}
                    ForEach(model.playlists.filter{$0.isPublic && matches($0.name)}){p in
                        Button{
                            busy=true
                            Task{
                                defer{busy=false}
                                do{let code=try await model.playlistCode(p);attach(.playlist(code))}
                                catch{failure=error.localizedDescription}
                            }
                        }label:{Label(p.name,systemImage:"music.note.list")}
                    }
                    Divider()
                    ForEach(Array(model.catalog.lazy.filter{$0.visible != false && !$0.isLocal && self.matches($0.title+" "+$0.artistLabel)}.prefix(40))){track in
                        Button{attach(.song(track.id))}label:{
                            HStack{SongArt(model:model,track:track).frame(width:34,height:34);Text(track.title);Text(track.artistLabel).foregroundStyle(.secondary)}.lineLimit(1)
                        }
                    }
                }.buttonStyle(.plain).disabled(busy)
            }
            if busy{ProgressView().controlSize(.small)}
            if !failure.isEmpty{Text(failure).font(.caption).foregroundStyle(.red)}
        }.padding(20).frame(width:415,height:430)
    }
    private func matches(_ string:String)->Bool{query.isEmpty || string.localizedCaseInsensitiveContains(query)}
    private func attach(_ ref:ChatReference){
        guard conversation.uid==model.account?.id,ChatReference(ref.code) != nil else{return}
        conversation.attachment=ref.code;dismiss()
    }
}
