import SwiftUI
import NoiseCore
@MainActor
struct PublicPlaylistRow:View{
    @ObservedObject var model:AppModel
    let summary:PublicPlaylistSummary
    var body:some View{
        Button{model.navigate(.personPlaylist(summary.ownerID,summary.playlistID))}label:{
            HStack(spacing:12){
                SongArt(model:model,track:nil,personalCover:summary.cover).frame(width:52,height:52)
                VStack(alignment:.leading){Text(summary.name).font(.headline);Text(summary.ownerName+" · \(summary.count) canciones").font(.caption).foregroundStyle(.secondary)}
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(.secondary)
            }.padding(8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
@MainActor
struct PublicProfileView:View{
    @ObservedObject var model:AppModel
    let owner:String
    var playlistID:String?
    @AppStorage("noiseLegacyPlaylistDesign") private var legacyPlaylist=false
    @State private var profile:PublicProfile?
    @State private var summaries:[PublicPlaylistSummary]=[]
    @State private var loading=false
    @State private var error=""
    @State private var editing=false
    var body:some View{
        VStack(alignment:.leading,spacing:18){
            if model.isOffline{Text("Conéctate para consultar este contenido.").foregroundStyle(.secondary)}
            else{
                HStack{
                    Text(playlistID == nil ? "Perfil":"Playlist compartida").font(.largeTitle.bold())
                    Spacer()
                    if loading{ProgressView().controlSize(.small)}
                    Button{Task{await fetch()}}label:{Label("Actualizar",systemImage:"arrow.clockwise")}.disabled(loading)
                }
                if let profile{
                    if let list=profile.detail{
                        let tracks=list.trackIDs.compactMap{model.track($0)}.filter{!$0.isLocal && $0.visible != false}
                        if legacyPlaylist{
                            HStack(alignment:.bottom,spacing:20){
                                CollectionCover(model:model,tracks:tracks,cover:list.cover).frame(width:160)
                                VStack(alignment:.leading,spacing:5){
                                    Text(list.name).font(.largeTitle.bold())
                                    Button(profile.person.name){model.navigate(.person(owner))}.buttonStyle(.plain)
                                    Text("\(tracks.count) canciones disponibles").foregroundStyle(.secondary)
                                }
                            }
                        }else{
                            ImmersiveCollectionHero(model:model,kind:"PLAYLIST",title:list.name,subtitle:profile.person.name,metadata:"\(tracks.count) canciones disponibles"){
                                CollectionMosaic(model:model,tracks:tracks,cover:list.cover)
                            }
                            Button{model.navigate(.person(owner))}label:{Label(profile.person.name,systemImage:"person.circle")}.buttonStyle(.plain)
                        }
                        HStack{
                            if !tracks.isEmpty{Button{model.playShared(list)}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)}
                            if owner != model.account?.id{Button(model.isLinked(list) ? "Quitar de biblioteca":"Guardar en biblioteca"){Task{do{try await model.followPlaylist(list)}catch{self.error=error.localizedDescription}}}.disabled(model.linkedBusy)}
                        }
                        TrackList(model:model,tracks:tracks,numbered:true)
                    }else{
                        HStack(spacing:16){
                            Avatar(model:model,person:owner==model.account?.id ? model.socialDirectory?.profile ?? profile.person:profile.person,size:85)
                            VStack(alignment:.leading){Text(owner==model.account?.id ? model.socialDirectory?.profile.name ?? profile.person.name:profile.person.name).font(.title.bold());Text(owner==model.account?.id ? "Tú":profile.person.isFriend ? "Amigo":"Colaborador").foregroundStyle(.secondary)}
                            Spacer()
                            if owner==model.account?.id,model.socialDirectory != nil{Button("Editar perfil"){editing=true}.disabled(model.isOffline || model.socialBusy)}
                            else if profile.person.isFriend{Button{model.navigate(.chat(owner,profile.person.name))}label:{Label("Mensaje",systemImage:"bubble.left")}}
                        }
                        SectionTitle(title:"Playlists públicas")
                        if summaries.isEmpty{Text("No hay playlists públicas.").foregroundStyle(.secondary)}
                        ForEach(summaries){row in PublicPlaylistRow(model:model,summary:row)}
                        if profile.more{Button("Mostrar más"){Task{await fetch(more:true)}}.disabled(loading)}
                    }
                }
                if !error.isEmpty{Text(error).font(.callout).foregroundStyle(.secondary)}
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .sheet(isPresented:$editing){if let person=model.socialDirectory?.profile{SocialProfileEditor(model:model,person:person)}}
        .task(id:owner+"|"+(playlistID ?? "")){await fetch();await model.refreshLinked()}
    }
    private func fetch(more:Bool=false)async{
        guard !loading else{return}
        loading=true;error="";defer{loading=false}
        do{
            let result=try await model.fetchPublicProfile(owner:owner,playlist:playlistID,offset:more ? summaries.count:0)
            guard !Task.isCancelled else{return}
            profile=result
            if !more{summaries=[]}
            var seen=Set(summaries.map(\.id));summaries+=result.playlists.filter{seen.insert($0.id).inserted}
        }catch{if !Task.isCancelled{self.error=error.localizedDescription;if !more{profile=nil;summaries=[]}}}
    }
}
