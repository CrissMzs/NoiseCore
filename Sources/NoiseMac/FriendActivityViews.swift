import SwiftUI
import Combine
import NoiseCore

@MainActor
struct FriendActivityPanel:View{
    let model:AppModel
    @State private var revision=0
    @ObservedObject var activity:FriendActivityCoordinator
    var body:some View{
        let _=revision
        VStack(alignment:.leading,spacing:13){
            HStack{
                Text("Actividad de amigos").font(.headline)
                Spacer()
                Button{model.navigate(.friends);model.settings=false}label:{Label(String(model.socialDirectory?.friends.count ?? 0),systemImage:"person.2")}.buttonStyle(.borderless)
            }
            if model.isOffline{Text("Sin conexión · actividad suspendida").font(.caption).foregroundStyle(.secondary)}
            else if !activity.live{Text(activity.error ?? "Conectando actividad de amigos…").font(.caption).foregroundStyle(.secondary)}
            let friends=(model.socialDirectory?.friends ?? []).sorted{a,b in
                let ap=activity.active(a.id)?.status == .playing,bp=activity.active(b.id)?.status == .playing
                if ap != bp{return ap};return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            if friends.isEmpty{Text("Agrega amigos para ver lo que escuchan.").font(.caption).foregroundStyle(.secondary)}
            else{
                ScrollView(.horizontal){
                    HStack(alignment:.top,spacing:12){
                        ForEach(friends){person in
                            let listening=activity.active(person.id).flatMap{$0.status == .playing ? $0:nil}
                            VStack(spacing:5){
                                Button{model.navigate(.person(person.id));model.settings=false}label:{
                                    ZStack(alignment:.bottomTrailing){
                                        Avatar(model:model,person:person,size:52)
                                            .overlay(Circle().strokeBorder(listening?.status == .playing ? model.color:.clear,lineWidth:2))
                                        if let listening,let song=model.track(listening.trackID){
                                            SongArt(model:model,track:song,radius:6).frame(width:24,height:24).overlay(RoundedRectangle(cornerRadius:6).stroke(.background,lineWidth:2)).offset(x:5,y:2)
                                        }
                                    }
                                }.buttonStyle(.plain)
                                Text(person.name).font(.caption).lineLimit(1)
                                if let listening,let song=model.track(listening.trackID){
                                    Button{model.play(song,in:[song])}label:{Text(song.title).font(.caption2).lineLimit(1)}.buttonStyle(.plain).foregroundStyle(.secondary)
                                    Button{Task{await activity.like(listening)}}label:{Image(systemName:activity.liked.contains(listening.listenID) ? "heart.fill":"heart")}.buttonStyle(.plain).foregroundStyle(model.color)
                                        .disabled(activity.liked.contains(listening.listenID)).help("Me gusta lo que escucha")
                                }
                            }.frame(width:83)
                        }
                    }.padding(.vertical,3)
                }.scrollIndicators(.hidden)
            }
            Toggle("Compartir lo que escucho",isOn:Binding(get:{activity.sharing},set:{activity.setSharing($0)}))
                .disabled(model.isOffline)
            if !activity.live,!model.isOffline,activity.error != nil{Button("Reintentar"){activity.refresh()}}
        }.padding(12).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:13))
        .onReceive(model.settingsChanges){_ in revision+=1}
        .onReceive(model.artworkChanges){_ in revision+=1}
    }
}

@MainActor
struct SocialNotificationPage:View{
    @ObservedObject var model:AppModel
    @ObservedObject var activity:FriendActivityCoordinator
    @ObservedObject var share:ShareCoordinator
    var body:some View{
        VStack(alignment:.leading,spacing:18){
            HStack{
                Text("Notificaciones").font(.largeTitle.bold())
                Spacer()
                IconButton(symbol:"arrow.clockwise",label:"Actualizar"){activity.refresh();share.signal()}
            }
            if !share.invited.isEmpty{
                SectionTitle(title:"Nøise Share")
                ForEach(share.invited){invite in
                    HStack{
                        ShareAvatar(model:model,name:invite.name,reference:share.people.first{$0.id==invite.host}?.avatar)
                        Text(invite.name+" te invitó a Share").font(.callout).lineLimit(2)
                        Spacer()
                        Button("Rechazar"){Task{await share.action(.decline,id:invite.id)}}
                        Button("Unirse"){Task{await share.action(.accept,id:invite.id)}}.buttonStyle(.borderedProminent)
                    }.padding(8).disabled(share.busy || !share.canUse)
                }
            }
            if !model.unreadChats.isEmpty {
                SectionTitle(title:"Mensajes")
                ForEach(model.unreadChats.keys.sorted(),id:\.self) { peer in
                    let name=model.unreadChats[peer] ?? "Chat"
                    Button { model.navigate(.chat(peer,name)) } label: { Label(name,systemImage:"message.fill") }
                }
            }
            SectionTitle(title:"Me gusta")
            if activity.visibleNotices.isEmpty{EmptyMessage(icon:"heart",title:"No hay notificaciones",detail:"Aquí aparecerán los likes de tus amigos mientras escuchas música.")}
            ForEach(activity.visibleNotices){notice in
                HStack(spacing:11){
                    Button{Task{await activity.read(notice.id)}}label:{
                        HStack(spacing:10){
                            SongArt(model:model,track:model.track(notice.trackID),radius:8).frame(width:45,height:45)
                            VStack(alignment:.leading,spacing:4){
                                Text(notice.sender+" le dio like a tu canción").font(.callout.weight(.semibold))
                                Text(model.track(notice.trackID)?.title ?? "Canción de tu biblioteca").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if notice.read==nil{Image(systemName:"heart.fill").foregroundStyle(model.color)}
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    IconButton(symbol:"xmark",label:"Descartar"){Task{await activity.read(notice.id,dismiss:true)}}
                }.padding(8).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
            }
            if let error=activity.error{Text(error).font(.caption).foregroundStyle(.secondary)}
        }.task{activity.refresh()}
    }
}

@MainActor
struct ProfileToolbarButton:View{
    let model:AppModel
    let activity:FriendActivityCoordinator
    let share:ShareCoordinator
    let person:SocialPerson
    @State private var open=false
    @State private var unread=0
    private func refreshUnread(){
        let count=activity.unread+share.invited.count+model.unreadChats.count
        if count != unread{unread=count}
    }
    var body:some View{
        Button{open.toggle()}label:{
            ZStack(alignment:.topTrailing){
                Avatar(model:model,person:person,size:24)
                if unread>0{
                    Text(unread>99 ? "99+":String(unread)).font(.system(size:9,weight:.bold)).foregroundStyle(.white)
                        .padding(.horizontal,4).padding(.vertical,2).background(.red,in:Capsule()).offset(x:8,y:-6)
                }
            }
        }.buttonStyle(.plain).help("Perfil y ajustes").padding(.leading,4)
            .popover(isPresented:$open,arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:12){
                    Button{open=false;model.navigate(.person(person.id))}label:{
                        HStack{Avatar(model:model,person:person,size:35);VStack(alignment:.leading){Text(person.name).font(.headline);Text("Ver perfil").font(.caption).foregroundStyle(.secondary)};Spacer()}
                    }.buttonStyle(.plain)
                    Divider()
                    Button{open=false;model.navigate(.notifications)}label:{HStack{Label("Notificaciones",systemImage:"bell");Spacer();if unread>0{Text(String(unread)).foregroundStyle(model.color)}}}.buttonStyle(.plain)
                    Button{open=false;model.navigate(.friends)}label:{Label("Amigos",systemImage:"person.2")}.buttonStyle(.plain)
                    Button{open=false;model.navigate(.messages)}label:{Label("Mensajes",systemImage:"bubble.left.and.bubble.right")}.buttonStyle(.plain)
                    if model.remoteDeviceLabel != nil{Button{open=false;model.transferDeviceHere()}label:{Label("Transferir a este Mac",systemImage:"laptopcomputer")}.buttonStyle(.plain)}
                    Button{open=false;model.settings=true}label:{Label("Ajustes",systemImage:"gearshape")}.buttonStyle(.plain)
                }.padding(15).frame(width:215)
            }
            .onAppear{refreshUnread()}
            .onReceive(model.$unreadChats.map{$0.count}.removeDuplicates().receive(on:RunLoop.main)){_ in refreshUnread()}
            .onReceive(activity.objectWillChange.receive(on:RunLoop.main)){_ in refreshUnread()}
            .onReceive(share.objectWillChange.receive(on:RunLoop.main)){_ in refreshUnread()}
    }
}

/// The rail is an overlay of Home, not a column in the layout. Only a small
/// circular edge is hit-testable until the pointer enters that particular row.
@MainActor
struct FriendEdgeRail:View{
    let model:AppModel
    @ObservedObject var activity:FriendActivityCoordinator
    @Environment(\.noiseVisualsActive) private var visualsActive
    private struct Entry:Identifiable{
        let person:SocialPerson
        let activity:FriendActivity
        var id:String{person.id}
    }
    var body:some View{
        if visualsActive,activity.live{
            let friends=model.socialDirectory?.friends ?? []
            let rows=friends.compactMap{person -> Entry? in
                guard let entry=activity.active(person.id),entry.status == .playing else{return nil}
                return Entry(person:person,activity:entry)
            }
            VStack(alignment:.trailing,spacing:7){
                ForEach(rows){row in
                    FriendEdgeBubble(model:model,person:row.person,entry:row.activity,activity:activity)
                }
            }.padding(.vertical,12)
        }
    }
}

@MainActor
private struct FriendEdgeBubble:View{
    let model:AppModel
    let person:SocialPerson
    let entry:FriendActivity
    @ObservedObject var activity:FriendActivityCoordinator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var hovering=false
    @State private var pinned=false
    private var expanded:Bool{hovering || pinned}
    private var song:Track?{model.track(entry.trackID).flatMap{!$0.isLocal && $0.visible != false ? $0:nil}}
    var body:some View{
        let colors=NoiseColors(model:model,scheme:scheme)
        let liked=activity.liked.contains(entry.listenID)
        HStack(spacing:9){
            Button{
                if expanded{model.navigate(.person(person.id))}
                else{pinned=true}
            }label:{
                ZStack(alignment:.bottomTrailing){
                    Avatar(model:model,person:person,size:44)
                    SongArt(model:model,track:song,radius:6).frame(width:23,height:23)
                        .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(colors.panel,lineWidth:2))
                        .offset(x:4,y:2)
                }.padding(.trailing,4)
            }.buttonStyle(.plain).accessibilityLabel("Perfil de "+person.name)
            if expanded{
                VStack(alignment:.leading,spacing:3){
                    Text(person.name).font(.caption.weight(.semibold)).lineLimit(1)
                    Button{if let song{model.play(song,in:[song])}}label:{
                        VStack(alignment:.leading,spacing:2){
                            Text(song?.title ?? "Escuchando música").font(.system(size:12,weight:.medium)).lineLimit(1)
                            if let song{Text(song.artistLabel).font(.caption2).foregroundStyle(colors.muted).lineLimit(1)}
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.plain).disabled(song==nil)
                }
                Button{Task{await activity.like(entry)}}label:{
                    Image(systemName:liked ? "heart.fill":"heart").font(.system(size:16,weight:.medium))
                        .foregroundStyle(liked ? Color.red:colors.text).frame(width:28,height:32)
                }.buttonStyle(.plain).disabled(liked).help(liked ? "Ya diste like":"Me gusta lo que escucha")
                .accessibilityLabel(liked ? "Ya diste like":"Me gusta lo que escucha")
            }
        }.padding(7).frame(width:expanded ? 255:62,alignment:.leading)
            .background(colors.raised,in:Capsule())
            .overlay(Capsule().strokeBorder(colors.line,lineWidth:1))
            .frame(width:expanded ? 255:15,height:58,alignment:.leading)
            .clipped()
            .contentShape(Rectangle())
            .onHover{inside in
                withAnimation(systemReduceMotion || disableMotion ? nil:.easeOut(duration:0.20)){
                    hovering=inside
                    if !inside{pinned=false}
                }
            }
            .accessibilityElement(children:expanded ? .contain:.ignore)
            .accessibilityLabel(expanded ? "" : person.name+" está escuchando "+(song?.title ?? "música"))
            .accessibilityAction(named:Text("Mostrar actividad")){pinned=true}
    }
}
