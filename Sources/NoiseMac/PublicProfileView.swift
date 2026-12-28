import SwiftUI
import AppKit
import Combine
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
    private var own:Bool{owner==model.account?.id}
    private var person:SocialPerson?{own ? (model.socialDirectory?.profile ?? profile?.person):profile?.person}
    @Environment(\.colorScheme) private var scheme
    @AppStorage("noiseReferenceBase") private var referenceBase="https://crissmzs.github.io/sonora/"
    private var shareURL:URL?{
        guard var parts=URLComponents(string:referenceBase),parts.scheme=="https",parts.host != nil else{return nil}
        parts.queryItems=[URLQueryItem(name:"noise-link",value:ChatReference.profile(owner).code)]
        return parts.url
    }
    var body:some View{
        VStack(alignment:.leading,spacing:18){
            if model.isOffline && (!own || playlistID != nil){Text("Conéctate para consultar este contenido.").foregroundStyle(.secondary)}
            else{
                HStack{
                    Button{model.back()}label:{Label("Volver",systemImage:"chevron.left")}.buttonStyle(.plain).disabled(!model.canBack)
                    Spacer()
                    if loading{ProgressView().controlSize(.small)}
                    Button{Task{await refresh()}}label:{Label("Actualizar",systemImage:"arrow.clockwise")}.disabled(loading || model.isOffline)
                }
                if playlistID==nil,let person{
                    profileHeader(person)
                    if own || model.socialDirectory?.friends.contains(where:{$0.id==person.id})==true{
                        ProfileMusicActivity(model:model,activity:model.friendActivity,person:person,own:own)
                    }
                    SectionTitle(title:"Playlists públicas")
                    if own{
                        Text("Solo las playlists públicas aparecen en tu perfil.").font(.caption).foregroundStyle(.secondary)
                        let lists=model.playlists.filter(\.isPublic)
                        if lists.isEmpty{Text("No hay playlists públicas.").foregroundStyle(.secondary)}
                        ForEach(lists){list in
                            Button{model.navigate(.playlist(list.id))}label:{
                                HStack(spacing:12){
                                    CollectionCover(model:model,tracks:model.playlistTiles(list),cover:list.cover).frame(width:52)
                                    VStack(alignment:.leading){Text(list.name).font(.headline);Text("\(list.trackIDs.count) canciones").font(.caption).foregroundStyle(.secondary)}
                                    Spacer();Image(systemName:"chevron.right").foregroundStyle(.secondary)
                                }.padding(8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }else{
                        if summaries.isEmpty{Text("No hay playlists públicas.").foregroundStyle(.secondary)}
                        ForEach(summaries){row in PublicPlaylistRow(model:model,summary:row)}
                        if profile?.more==true{Button("Mostrar más"){Task{await fetch(more:true)}}.disabled(loading)}
                    }
                }else if let profile,let list=profile.detail{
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
                            ImmersiveCollectionHero(model:model,kind:"PLAYLIST",title:list.name,subtitle:profile.person.name,metadata:"\(tracks.count) canciones disponibles",onSubtitle:{model.navigate(.person(owner))}){
                                CollectionMosaic(model:model,tracks:tracks,cover:list.cover)
                            }
                        }
                        HStack{
                            if !tracks.isEmpty{Button{model.playShared(list)}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent)}
                            if owner != model.account?.id{Button(model.isLinked(list) ? "Quitar de biblioteca":"Guardar en biblioteca"){Task{do{try await model.followPlaylist(list)}catch{self.error=error.localizedDescription}}}.disabled(model.linkedBusy)}
                        }
                        TrackList(model:model,tracks:tracks,numbered:true)
                }else if !loading,error.isEmpty{
                    Text("Consultando perfil…").foregroundStyle(.secondary)
                }
                if !error.isEmpty{Text(error).font(.callout).foregroundStyle(.secondary)}
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
        .sheet(isPresented:$editing){if let person=model.socialDirectory?.profile{SocialProfileEditor(model:model,person:person)}}
        .task(id:owner+"|"+(playlistID ?? "")){await refresh();if playlistID != nil{await model.refreshLinked()}}
    }
    private func refresh()async{
        guard !model.isOffline else{return}
        if own && playlistID==nil{await model.refreshSocialDirectory(force:true)}
        else{await fetch()}
        model.friendActivity.refresh();if !own && playlistID==nil{model.friendActivity.refreshRecentTracks()}
    }
    private func profileHeader(_ person:SocialPerson)->some View{
        let colors=NoiseColors(model:model,scheme:scheme)
        return VStack(alignment:.leading,spacing:16){
            HStack(spacing:22){
                ZStack(alignment:.bottomTrailing){
                    Avatar(model:model,person:person,size:110)
                    if own{ProfileStreakBadge(model:model).offset(x:7,y:5)}
                }
                VStack(alignment:.leading,spacing:8){
                    HStack(spacing:10){
                        Text(person.name).font(.system(size:34,weight:.bold)).lineLimit(2)
                        if own{
                            IconButton(symbol:"pencil",label:"Editar perfil"){editing=true}.disabled(model.isOffline || model.socialBusy)
                            IconButton(symbol:"doc.on.doc",label:"Copiar código de amigo"){
                                if let code=model.socialDirectory?.code,!code.isEmpty{NSPasteboard.general.clearContents();NSPasteboard.general.setString(code,forType:.string);model.notification="Código de amigo copiado"}
                            }.disabled(model.socialDirectory?.code.isEmpty != false)
                        }
                    }
                    Label(own ? (model.approvals?.admin==true ? "Nøise Owner":model.approvals?.role=="moderator" ? "Moderador":"Colaborador"):person.isFriend ? "Amigo":"Colaborador",systemImage:own && model.approvals?.admin==true ? "shield":"person")
                        .font(.caption.weight(.medium)).padding(.horizontal,10).padding(.vertical,5).background(colors.soft,in:Capsule())
                }
                Spacer(minLength:0)
            }.padding(23).frame(maxWidth:.infinity,alignment:.leading)
                .background(colors.panel,in:RoundedRectangle(cornerRadius:20))
            HStack(spacing:10){
                if let shareURL{ShareLink(item:shareURL){Label("Compartir perfil",systemImage:"link")}}
                if own{
                    Button{model.navigate(.friends)}label:{Label("Amigos",systemImage:"person.2")}
                    Button{model.navigate(.messages)}label:{Label("Mensajes",systemImage:"bubble.left")}
                }else if model.socialDirectory?.friends.contains(where:{$0.id==person.id})==true{
                    Button{model.navigate(.chat(person.id,person.name))}label:{Label("Mensaje",systemImage:"bubble.left")}.buttonStyle(.borderedProminent)
                }
            }.controlSize(.large)
        }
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
        }catch{if !Task.isCancelled{self.error=error.localizedDescription;if !more,profile==nil{summaries=[]}}}
    }
}

/// Own profile only: the PWA never exposes another person's private streak.
@MainActor
struct ProfileStreakBadge:View{
    let model:AppModel
    @State private var days=0
    private var tint:Color{
        switch WrappedSummary.streakTier(days){case "purple":return .purple;case "strong":return .orange;case "lit":return .yellow;default:return .secondary}
    }
    var body:some View{
        HStack(spacing:3){
            Image(systemName:days>=3 ? "flame.fill":"flame").font(.system(size:13,weight:.semibold))
            Text(String(days)).font(.caption.bold().monospacedDigit())
        }.foregroundStyle(tint).padding(.horizontal,8).padding(.vertical,5)
            .background(.regularMaterial,in:Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.4),lineWidth:1))
            .help("Racha global: \(days) días")
            .accessibilityLabel("Racha global: \(days) días")
            .onReceive(model.$listening.map{GlobalListeningStreak.current($0.rows)}.removeDuplicates()){days=$0}
    }
}

@MainActor
private struct ProfileMusicActivity:View{
    let model:AppModel
    @ObservedObject var activity:FriendActivityCoordinator
    let person:SocialPerson
    let own:Bool
    @State private var ownTrack:Track?
    private var current:Track?{
        if own{return ownTrack}
        guard let entry=activity.active(person.id),entry.status == .playing else{return nil}
        return model.track(entry.trackID).flatMap{!$0.isLocal && $0.visible != false ? $0:nil}
    }
    private var recentArtists:[(String,Track)]{
        let recent=own ? model.recents:(activity.recentTracks[person.id] ?? []).compactMap{model.track($0)}.filter{!$0.isLocal && $0.visible != false}
        var seen=Set<String>(),rows:[(String,Track)]=[]
        for track in recent{
            for name in track.artists?.isEmpty==false ? track.artists!:[track.artist]{
                if !name.isEmpty,seen.insert(name.folded).inserted{rows.append((name,track))}
                if rows.count>=8{return rows}
            }
        }
        return rows
    }
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            SectionTitle(title:"Actividad musical")
            if let current{
                Button{model.play(current,in:[current])}label:{
                    HStack(spacing:12){
                        SongArt(model:model,track:current,radius:9).frame(width:56,height:56)
                        VStack(alignment:.leading,spacing:4){
                            Text("Escuchando ahora").font(.caption).foregroundStyle(.secondary)
                            Text(current.title).font(.headline).lineLimit(1)
                            Text(current.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer();Image(systemName:"play.fill")
                    }.padding(10).background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                }.buttonStyle(.plain)
            }
            Text("Artistas recientes").font(.subheadline.weight(.semibold))
            let rows=recentArtists
            if rows.isEmpty{Text(own ? "Todavía no hay artistas recientes.":"Aún no hay actividad reciente compartida.").font(.callout).foregroundStyle(.secondary)}
            else{
                ScrollView(.horizontal){
                    HStack(alignment:.top,spacing:14){
                        ForEach(rows.indices,id:\.self){index in
                            let (name,track)=rows[index]
                            Button{model.navigate(.artist(name.folded))}label:{
                                VStack(spacing:7){
                                    ArtistPortrait(model:model,name:name,fallback:track,radius:0).frame(width:76,height:76).clipShape(Circle())
                                    Text(name).font(.caption).lineLimit(1)
                                }.frame(width:88)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical,4)
                }.scrollIndicators(.hidden)
            }
        }.onReceive(model.player.$track.combineLatest(model.player.$playing).map{track,playing in playing ? track:nil}.removeDuplicates()){value in
            if own{ownTrack=value}
        }
    }
}
