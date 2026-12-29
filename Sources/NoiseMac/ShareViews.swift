import SwiftUI
import AppKit
import NoiseCore

@MainActor
struct ShareAvatar:View{
    let model:AppModel
    let name:String
    let reference:String?
    var size:CGFloat=32
    @State private var picture:NSImage?
    var body:some View{
        ZStack{
            Circle().fill(model.color.opacity(0.16))
            if let picture{Image(nsImage:picture).resizable().scaledToFill()}
            else{Image(systemName:"person.fill").font(.system(size:size*0.45)).foregroundStyle(model.color)}
        }.frame(width:size,height:size).clipShape(Circle()).help(name)
        .task(id:reference){
            picture=nil
            guard let reference else{return}
            let image=await model.personalArtwork(reference)
            if !Task.isCancelled{picture=image}
        }
    }
}

@MainActor
struct ShareControlButton:View{
    @ObservedObject var model:AppModel
    @ObservedObject var share:ShareCoordinator
    var color:Color
    @State private var open=false
    var body:some View{
        Button{open.toggle()}label:{
            ZStack(alignment:.topTrailing){
                if share.active{
                    HStack(spacing:-7){
                        ForEach(Array(share.members.filter{$0.status=="joined"}.prefix(2))){member in
                            ShareAvatar(model:model,name:member.name,reference:member.avatar,size:19)
                        }
                        if share.members.isEmpty{Image(systemName:"person.2.fill").font(.system(size:16))}
                    }
                }else{Image(systemName:"antenna.radiowaves.left.and.right").font(.system(size:15))}
                if !share.invited.isEmpty{
                    Circle().fill(Color.red).frame(width:8,height:8).offset(x:3,y:-2)
                }
            }.foregroundStyle(share.active ? model.color:color).frame(minWidth:29,minHeight:32)
        }.buttonStyle(.plain).help(share.party == nil ? "Nøise Share":"Nøise Party")
        .accessibilityLabel("Transmitir · Nøise Share").disabled(model.account==nil || model.isOffline)
        .popover(isPresented:$open,arrowEdge:.bottom){
            VStack(alignment:.leading,spacing:12){
                Text("Transmitir").font(.headline)
                if let active=model.activePlaybackDevice{
                    if active != model.currentDeviceID{
                        Button{model.transferDeviceHere()}label:{Label("Transferir a este Mac",systemImage:"laptopcomputer")}
                            .disabled(!model.canTransferDevices)
                    }else{Label("Este Mac · Reproduciendo",systemImage:"checkmark.circle.fill").foregroundStyle(model.color)}
                }
                Text("Dispositivos conectados").font(.caption).foregroundStyle(.secondary)
                ForEach(model.connectedDevices.filter{$0.id != model.currentDeviceID}){device in
                    Button{model.transferDevice(to:device.id)}label:{
                        HStack{Image(systemName:"antenna.radiowaves.left.and.right");Text(device.label).lineLimit(1);Spacer();if device.id==model.activePlaybackDevice{Image(systemName:"checkmark.circle.fill").foregroundStyle(model.color)}}
                    }.buttonStyle(.plain).disabled(!model.canTransferDevices || device.id==model.activePlaybackDevice)
                }
                if model.connectedDevices.allSatisfy({$0.id==model.currentDeviceID}){Text("No hay otros dispositivos conectados").font(.caption).foregroundStyle(.secondary)}
                if !model.deviceStatus.isEmpty{Text(model.deviceStatus).font(.caption).foregroundStyle(.secondary)}
                if model.remoteDeviceLabel==nil{Divider();SharePanel(model:model,share:share)}
            }.padding(14).frame(width:350).onAppear{model.wakeDeviceSnapshot()}
        }
    }
}

@MainActor
struct SharePanel:View{
    @ObservedObject var model:AppModel
    @ObservedObject var share:ShareCoordinator
    var body:some View{
        VStack(alignment:.leading,spacing:13){
            HStack{
                Text(share.party == nil ? "Nøise Share":"Nøise Party").font(.title2.bold())
                Spacer()
                if share.busy{ProgressView().controlSize(.small)}
            }
            ScrollView{
                VStack(alignment:.leading,spacing:13){
                    if !share.invited.isEmpty{
                        Text("Invitaciones").font(.headline)
                        ForEach(share.invited){invite in
                            HStack(spacing:8){
                                ShareAvatar(model:model,name:invite.name,reference:share.people.first{$0.id==invite.host}?.avatar)
                                Text(invite.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer()
                                Button("Rechazar"){perform(.decline,id:invite.id)}.buttonStyle(.borderless)
                                Button("Unirse"){perform(.accept,id:invite.id)}.buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    if !share.guest{
                        Text("Modo de escucha").font(.headline)
                        ForEach(ShareMode.allCases,id:\.self){mode in
                            Button{perform(.mode,mode:mode)}label:{
                                HStack{
                                    Image(systemName:mode == .single ? "speaker.wave.2":"person.2.wave.2")
                                    Text(mode.title).font(.subheadline)
                                    Spacer()
                                    Image(systemName:share.mode==mode ? "checkmark.circle.fill":"circle").foregroundStyle(share.mode==mode ? model.color:.secondary)
                                }.padding(9).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
                            }.buttonStyle(.plain)
                        }
                    }
                    if let room=share.room{
                        if room.waiting{
                            HStack(alignment:.top){
                                ProgressView().controlSize(.small)
                                VStack(alignment:.leading){
                                    Text(room.phase=="preparing" ? "Sincronizando dispositivos":"Inicio sincronizado").font(.subheadline.bold())
                                    Text(room.phase=="preparing" ? "\(room.readyCount) de \(room.joinedCount) preparados":"\(room.startedCount) de \(room.joinedCount) reproduciendo").font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical,5)
                        }
                        HStack{Text("En la sesión").font(.headline);Spacer();Text("\(share.members.filter{$0.status=="joined"}.count)/8").font(.caption).foregroundStyle(.secondary)}
                        ForEach(share.members.filter{$0.status=="joined"}){member in
                            memberRow(member,detail:member.id==room.host ? "Anfitrión":member.id==model.account?.id ? "Tú":"Escuchando",remove:share.host && member.id != model.account?.id)
                        }
                        if share.host,!share.members.filter({$0.status=="invited"}).isEmpty{
                            Text("Pendientes de unirse").font(.headline)
                            ForEach(share.members.filter{$0.status=="invited"}){member in memberRow(member,detail:"Invitación enviada",remove:true)}
                        }
                        DisclosureGroup("Cola compartida"){
                            ShareQueuePreview(model:model,player:model.player)
                        }
                        if share.needsPlay{Button("Sincronizar audio"){share.unlock()}.buttonStyle(.borderedProminent).frame(maxWidth:.infinity)}
                        if share.host{
                            Button(share.party==nil ? "Iniciar Nøise Party":"Terminar Nøise Party"){perform(share.party==nil ? .partyEnable:.partyDisable)}
                        }
                    }
                    if !share.guest{
                        Text("Invitar amigos").font(.headline)
                        let available=share.people.filter{person in !share.members.contains{$0.id==person.id}}
                        if available.isEmpty{Text("No hay amigos disponibles para invitar.").font(.caption).foregroundStyle(.secondary)}
                        ForEach(available){person in
                            HStack{
                                ShareAvatar(model:model,name:person.name,reference:person.avatar)
                                Text(person.name).lineLimit(1)
                                Spacer()
                                Button{perform(.invite,id:person.id)}label:{Image(systemName:"plus.circle.fill").font(.title3)}.buttonStyle(.plain).foregroundStyle(model.color)
                                    .help("Invitar a "+person.name).disabled(share.members.count>=8)
                            }
                        }
                    }
                    if share.active{Button(share.host ? "Terminar sesión":"Salir de la sesión",role:.destructive){perform(share.host ? .end:.leave)}.frame(maxWidth:.infinity)}
                }.padding(.trailing,3).disabled(share.busy)
            }.frame(maxHeight:440)
            if let error=share.error{Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)}
        }.padding(16).task{share.signal();await share.reloadPeople()}
    }
    private func memberRow(_ member:ShareMember,detail:String,remove:Bool)->some View{
        HStack{
            ShareAvatar(model:model,name:member.name,reference:member.avatar)
            VStack(alignment:.leading,spacing:2){Text(member.name).lineLimit(1);Text(detail).font(.caption).foregroundStyle(.secondary)}
            Spacer()
            if remove{Button(role:.destructive){perform(.remove,id:member.id)}label:{Image(systemName:"xmark.circle")}.buttonStyle(.plain).help("Eliminar de la sesión")}
        }
    }
    private func perform(_ action:ShareAction,id:String?=nil,mode:ShareMode?=nil){Task{await share.action(action,id:id,mode:mode)}}
}

@MainActor
private struct ShareQueuePreview:View{
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    var body:some View{
        let rows=model.visibleQueue().filter{$0.id>=model.visibleQueueIndex}
        if rows.isEmpty{Text("Esperando la cola de reproducción…").font(.caption).foregroundStyle(.secondary)}
        else{
            ForEach(rows.prefix(8)){row in
                HStack{
                    SongArt(model:model,track:row.track,radius:6).frame(width:31,height:31)
                    VStack(alignment:.leading){Text(row.track.title).lineLimit(1);Text(row.track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                    Spacer()
                    if row.id==model.visibleQueueIndex{Image(systemName:"waveform").foregroundStyle(model.color)}
                }
            }
            Button("Ver cola completa (\(rows.count))"){model.openQueue()}.buttonStyle(.borderless)
        }
    }
}

@MainActor
struct PartyRibbon:View{
    @ObservedObject var model:AppModel
    @ObservedObject var share:ShareCoordinator
    @State private var expanded=false
    var body:some View{
        if let party=share.party{
            VStack(alignment:.leading,spacing:8){
                Button{withAnimation(.easeInOut(duration:0.18)){expanded.toggle()}}label:{
                    HStack{
                        Image(systemName:"person.3.sequence.fill").foregroundStyle(model.color)
                        Text("Nøise Party").font(.subheadline.bold())
                        Text("\(party.candidates.count) propuestas").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if party.closed{Text("Votación cerrada").font(.caption.bold())}
                        else{TimelineView(.periodic(from:.now,by:1)){_ in Text(party.duration>0 ? durationLabel(share.partyRemaining()):"Esperando audio").font(.caption.monospacedDigit())}}
                        Image(systemName:expanded ? "chevron.up":"chevron.down").font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if expanded{
                    if party.candidates.isEmpty{Text("Elige una canción para proponerla.").font(.caption).foregroundStyle(.secondary)}
                    else{
                        ScrollView(.horizontal){
                            HStack(spacing:8){
                                ForEach(party.candidates){candidate in
                                    if let song=model.track(candidate.id){
                                        HStack(spacing:7){
                                            SongArt(model:model,track:song,radius:6).frame(width:38,height:38)
                                            VStack(alignment:.leading,spacing:3){
                                                Text(song.title).font(.caption.weight(.semibold)).lineLimit(1)
                                                Text(song.artistLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                                HStack(spacing:-5){
                                                    ForEach(Array(candidate.users.prefix(3)),id:\.self){id in
                                                        let member=share.members.first{$0.id==id}
                                                        ShareAvatar(model:model,name:member?.name ?? "Amigo",reference:member?.avatar,size:15)
                                                    }
                                                }
                                            }.frame(width:110,alignment:.leading)
                                            Button{share.vote(song.id)}label:{
                                                VStack(spacing:3){Image(systemName:party.votes[model.account?.id ?? ""]==song.id ? "checkmark.circle.fill":"hand.thumbsup");Text("\(candidate.votes)").font(.caption2.monospacedDigit())}
                                            }.buttonStyle(.plain).disabled(party.closed || party.votes[model.account?.id ?? ""] != nil).help("Votar")
                                        }.padding(7).background(.secondary.opacity(0.11),in:RoundedRectangle(cornerRadius:10))
                                            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(party.winner==song.id ? model.color:.clear,lineWidth:2))
                                    }
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                }
            }.padding(.horizontal,13).padding(.vertical,8)
                .background(.secondary.opacity(0.06))
                .onChange(of:party.round){_,_ in expanded=false}
                .onChange(of:party.proposals[model.account?.id ?? ""]?.track){_,value in if value != nil{expanded=true}}
        }
    }
}
