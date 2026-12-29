import SwiftUI
import UIKit
import AVFoundation
import AuthenticationServices
import NoiseCore

enum MobileExperience:String,Identifiable,Hashable,CaseIterable{
    case flow,dj,moments,wrapped,friends,store,dna,connections,universe,sessions,data
    var id:String{rawValue}
    var title:String{switch self{
    case .flow:return "Nøise Flow";case .dj:return "Nøise DJ";case .moments:return "Moments";case .wrapped:return "Wrapped";case .friends:return "Amigos";case .store:return "Tienda";case .dna:return "Tu ADN";case .connections:return "Connections";case .universe:return "Universe";case .sessions:return "Sessions";case .data:return "Nøise Data"
    }}
    var icon:String{switch self{
    case .flow:return "infinity";case .dj:return "waveform";case .moments:return "moon.stars";case .wrapped:return "chart.bar.xaxis";case .friends:return "person.2";case .store:return "bag";case .dna:return "point.3.connected.trianglepath.dotted";case .connections:return "globe.americas";case .universe:return "sparkles";case .sessions:return "clock.arrow.circlepath";case .data:return "text.magnifyingglass"
    }}
    var subtitle:String{switch self{
    case .flow:return "Una sesión hecha para ti";case .dj:return "Escucha lo que te apetece";case .moments:return "Música para este momento";case .wrapped:return "Tus estadísticas de escucha";case .friends:return "Comparte tus gustos";case .store:return "Explora el catálogo";case .dna:return "Cómo aprende Nøise";case .connections:return "Explora artistas relacionados";case .universe:return "Tu universo musical";case .sessions:return "Historial de escucha";case .data:return "Descubre esta canción"
    }}
}
@MainActor
struct MobileFeatureHero:View{
    @ObservedObject var model:MobileModel
    let colors:MobileSurface
    @State private var busy=false
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{NoiseLogo().scaleEffect(1.3);Text("Nøise Flow").font(.title2.bold());Spacer();Image(systemName:"infinity").font(.title)}
            Text("La música que conecta contigo.").font(.subheadline).foregroundStyle(.secondary)
            HStack{
                ForEach(Array(model.rows(model.recent).prefix(3))){track in MobileArt(model:model,track:track).frame(width:48,height:48)}
                Spacer()
                Button{busy=true;Task{let rows=await model.flow();if let first=rows.first{model.play(first,in:rows)};busy=false}}label:{if busy{ProgressView()}else{Label("Escuchar",systemImage:"play.fill").font(.headline)}}.buttonStyle(.borderedProminent).disabled(busy)
            }
        }.padding(19).background(LinearGradient(colors:[colors.panel,colors.accent.opacity(0.10)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
    }
}
@MainActor
struct MobileExperiencePage:View{
    @ObservedObject var model:MobileModel
    let experience:MobileExperience
    @State private var rows:[Track]=[]
    @State private var busy=false
    @State private var error:String?
    @State private var prompt=""
    @State private var reply=""
    @State private var intent:DJIntent?
    @State private var seen=Set<String>()
    @State private var connection:ConnectionTree?
    @State private var selectedPeer:SocialPerson?
    @State private var storeKind=StoreKind.track
    @State private var storeResults:[StoreItem]=[]
    @State private var pinnedSpotify:Bool?
    @State private var submittedStoreQuery=""
    @State private var storeToken=UUID()
    @State private var storeTask:Task<Void,Never>?
    @State private var nextIndex=0
    @State private var hasMore=false
    @State private var period=ListeningSummary.Period.month
    @State private var data:NoiseDataResult?
    @State private var minute=Calendar.current.component(.hour,from:Date())*60+Calendar.current.component(.minute,from:Date())
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:18){
                HStack{Image(systemName:experience.icon).font(.system(size:30));Spacer();NoiseLogo()}
                    .foregroundStyle(.secondary)
                Text(experience.title).font(.system(size:36,weight:.heavy)).tracking(-1.6)
                Text(experience.subtitle).font(.subheadline).foregroundStyle(.secondary)
                content
                if busy{ProgressView().frame(maxWidth:.infinity).padding()}
                if let error{Text(error).font(.footnote).foregroundStyle(.red).textSelection(.enabled)}
            }.padding(18).frame(maxWidth:800)
        }.navigationBarTitleDisplayMode(.inline)
        .task(id:experience){await refresh()}
        .sheet(item:$selectedPeer){peer in NavigationStack{MobileChat(model:model,peer:peer)}}
    }
    @ViewBuilder private var content:some View{
        switch experience{
        case .flow:
            Button("Crear otra sesión"){Task{await refresh()}}.buttonStyle(.bordered)
            playButton;trackRows
        case .dj:
            VStack(alignment:.leading,spacing:12){
                Text(model.djPrefs.useDJ ? "Modo híbrido":"Modo offline").font(.caption.bold()).foregroundStyle(.secondary)
                HStack{TextField("¿Qué quieres escuchar?",text:$prompt).textFieldStyle(.roundedBorder).onSubmit(submitDJ);Button(action:submitDJ){Image(systemName:"paperplane.fill")}.disabled(busy || prompt.isEmpty)}
                if !reply.isEmpty{Text(reply).padding(14).frame(maxWidth:.infinity,alignment:.leading).background(.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:16))}
                if intent?.comand=="ask"{HStack{Button("Sí"){prompt="Sí";submitDJ()};Button("No"){prompt="No";submitDJ()}}.buttonStyle(.bordered)}
            }
            playButton;trackRows
        case .moments:momentView;playButton;trackRows
        case .wrapped:wrappedView
        case .sessions:sessionsView
        case .dna:dnaView
        case .connections,.universe:connectionsView
        case .friends:socialView
        case .store:storeView
        case .data:
            if let data{Text(data.text).font(.body).textSelection(.enabled)}
            else{Text("Configura un proveedor de IA en Ajustes → Servicios para conocer más sobre la canción.").foregroundStyle(.secondary)}
        }
    }
    private var playButton:some View{
        Button{if let first=rows.first{model.play(first,in:rows)}}label:{Label("Reproducir sesión",systemImage:"play.fill").frame(maxWidth:.infinity)}.buttonStyle(.borderedProminent).disabled(rows.isEmpty)
    }
    private var trackRows:some View{
        LazyVStack(spacing:9){
            ForEach(rows){track in Button{model.play(track,in:rows)}label:{HStack(spacing:12){MobileArt(model:model,track:track).frame(width:50,height:50);VStack(alignment:.leading){Text(track.title).font(.headline).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)};Spacer();Image(systemName:"play.fill").font(.caption)}}.buttonStyle(.plain)}
        }
    }
    private var momentView:some View{
        let sky=MomentAtmosphere(minute:minute)
        return VStack(alignment:.leading,spacing:15){
            ZStack(alignment:.topLeading){
                LinearGradient(colors:[Color(red:sky.top.red,green:sky.top.green,blue:sky.top.blue),Color(red:sky.bottom.red,green:sky.bottom.green,blue:sky.bottom.blue)],startPoint:.top,endPoint:.bottom)
                VStack(alignment:.leading){Image(systemName:sky.sunOpacity>sky.moonOpacity ? "sun.max.fill":"moon.stars.fill").font(.system(size:44));Spacer();Text(sky.name).font(.largeTitle.bold());Text(String(format:"%02d:%02d",minute/60,minute%60)).monospacedDigit()}.padding(22).foregroundStyle(.white)
            }.frame(height:210).clipShape(RoundedRectangle(cornerRadius:22))
            Slider(value:Binding(get:{Double(minute)},set:{minute=Int($0)}),in:0...1439,step:1)
            Button("Volver al momento actual"){minute=Calendar.current.component(.hour,from:Date())*60+Calendar.current.component(.minute,from:Date());Task{await refresh()}}.font(.caption)
        }
    }
    private var wrappedView:some View{
        let summary=WrappedSummary(rows:model.listening.rows)
        let stats=ListeningSummary(rows:model.listening.rows,period:period)
        return VStack(alignment:.leading,spacing:16){
            VStack(alignment:.leading,spacing:12){
                Text(summary.monthLabel).font(.headline)
                Text("\(Int(summary.seconds/60))").font(.system(size:68,weight:.black,design:.rounded))
                Text("minutos de música").font(.headline)
                Text(summary.personality.name).font(.title2.bold());Text(summary.personality.detail).font(.subheadline)
                Text("Racha: \(summary.current) días").font(.caption.bold())
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading).background(LinearGradient(colors:[.purple.opacity(0.55),.indigo.opacity(0.24)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
            Picker("Periodo",selection:$period){ForEach(ListeningSummary.Period.allCases){p in Text(p.label).tag(p)}}.pickerStyle(.segmented)
            Text("Artistas más escuchados").font(.title3.bold())
            ForEach(stats.topArtists.prefix(8)){rank in
                VStack(alignment:.leading,spacing:5){HStack{Text(rank.name);Spacer();Text("\(Int(rank.seconds/60)) min").font(.caption).foregroundStyle(.secondary)};ProgressView(value:rank.seconds,total:max(1,stats.topArtists.first?.seconds ?? 1))}
            }
            Text("Canciones más escuchadas").font(.title3.bold())
            ForEach(stats.topSongs.prefix(8)){rank in HStack{Text(rank.name).lineLimit(1);Spacer();Text("\(rank.plays)").font(.caption.monospacedDigit())}}
            if !summary.capsule.isEmpty{Button("Guardar Nøise Capsule"){model.edit(.init(.createCapsule,target:UUID().uuidString.lowercased(),text:summary.capsuleName,trackIDs:summary.capsule.map(\.trackID)))}.buttonStyle(.borderedProminent)}
        }
    }
    private var sessionsView:some View{
        VStack(alignment:.leading,spacing:12){
            if model.sessions.visible().isEmpty{Text("Las sesiones del día aparecen a partir de las 20:00.").foregroundStyle(.secondary)}
            ForEach(model.sessions.visible()){session in
                Button{let tracks=model.rows(session.trackIDs);if let first=tracks.first{model.play(first,in:tracks)}}label:{HStack{Image(systemName:"clock").font(.title2);VStack(alignment:.leading){Text(session.day).bold();Text("\(Int(session.seconds/60)) min · \(session.trackIDs.count) canciones").font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"play.circle")}.padding(15).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:14))}.buttonStyle(.plain)
            }
        }
    }
    private var dnaView:some View{
        let report=try? DNAReport(.object(["rows":.array(model.listening.rows.map(\.raw)),"favorites":.array(model.library.favorites.map{.string($0)})]),catalog:model.catalog)
        return VStack(alignment:.leading,spacing:12){
            ForEach(DNAReport.rules.indices,id:\.self){index in let rule=DNAReport.rules[index];HStack{Text(rule.1);Spacer();Text(String(format:"%.0f",report?.counts[rule.0] ?? 0)).font(.headline.monospacedDigit())}.padding(12).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:12))}
            Text("Tus artistas").font(.title3.bold())
            ForEach(Array((report?.artists ?? [:]).keys.sorted().prefix(12)),id:\.self){key in HStack{Text(key);Spacer();Text(String(format:"%.1f",report?.artists[key] ?? 0)).monospacedDigit()}}
        }
    }
    private var connectionsView:some View{
        VStack(alignment:.leading,spacing:12){
            if let connection{
                HStack{MobileArt(model:model,track:connection.root).frame(width:86,height:86);VStack(alignment:.leading){Text(connection.root.artistLabel).font(.title2.bold());Text("\(connection.nodes.count) conexiones").font(.caption)};Spacer()}
                LazyVStack(spacing:8){
                    ForEach(connection.nodes){node in
                        Button{connectionRefresh(node.connection.track)}label:{HStack{Circle().fill(.secondary.opacity(0.4)).frame(width:9,height:9);MobileArt(model:model,track:node.connection.track).frame(width:44,height:44);Text(node.connection.label).font(.subheadline.bold());Spacer();Image(systemName:"chevron.right").font(.caption)}.padding(.leading,CGFloat(node.level-1)*14)}.buttonStyle(.plain)
                    }
                }
            }else{Text("Reproduce una canción o importa música para explorar conexiones.").foregroundStyle(.secondary)}
        }
    }
    private var socialView:some View{
        VStack(alignment:.leading,spacing:14){
            if let social=model.social{
                HStack{Text("Tu código");Spacer();Text(social.code).font(.headline.monospaced());Button{UIPasteboard.general.string=social.code}label:{Image(systemName:"doc.on.doc")}}
                HStack{TextField("Código de amigo",text:$prompt).textFieldStyle(.roundedBorder);Button("Agregar"){Task{await run{try await model.addFriend(prompt);prompt=""}}}}
                ForEach(social.friends){person in Button{selectedPeer=person}label:{HStack{Image(systemName:"person.crop.circle.fill").font(.largeTitle);Text(person.name).font(.headline);Spacer();Image(systemName:"message")}}.buttonStyle(.plain)}
                if social.friends.isEmpty{Text("Agrega a alguien con su código.").foregroundStyle(.secondary)}
            }else{Text("Inicia sesión y conéctate para acceder a Amigos.").foregroundStyle(.secondary)}
            Button("Actualizar"){Task{await refresh()}}.buttonStyle(.bordered)
        }
    }
    private var storeView:some View{
        VStack(alignment:.leading,spacing:12){
            Picker("Servicio",selection:$model.storeProvider){ForEach(MobileStoreProvider.allCases){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented)
            Picker("Tipo",selection:$storeKind){ForEach(StoreKind.allCases){k in Text(k.label).tag(k)}}.pickerStyle(.segmented)
            HStack{TextField("Buscar en tienda",text:$prompt).textFieldStyle(.roundedBorder).onSubmit{searchStore(reset:true)};Button{searchStore(reset:true)}label:{Image(systemName:"magnifyingglass")}}
            if model.effectiveSpotify{NavigationLink("Tu música de Spotify"){MobileStoreCollection(model:model,personal:true)}}
            let index=model.storeMatchIndex
            ForEach(storeResults,id:\.self){item in
                HStack{
                    AsyncImage(url:item.cover){image in image.resizable().scaledToFill()}placeholder:{Image(systemName:"music.note").frame(maxWidth:.infinity,maxHeight:.infinity)}.frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:8))
                    VStack(alignment:.leading){Text(item.title).font(.headline).lineLimit(1);Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                    Spacer()
                    if item.kind != .track{NavigationLink{MobileStoreCollection(model:model,item:item)}label:{Image(systemName:"chevron.right")}}else if let track=index.match(item),model.playable(track){
                        Button{model.play(track,in:[track])}label:{Image(systemName:"play.circle.fill")}
                        if model.member != nil,model.localURL(track)==nil{Button{model.enqueue([track])}label:{Image(systemName:"icloud.and.arrow.down")}}
                    }else{Text("No disponible").font(.caption2).foregroundStyle(.secondary)}
                }
            }
            if hasMore{Button("Mostrar más"){searchStore(reset:false)}.disabled(busy)}
        }.onChange(of:model.storeProvider){_,_ in resetStore()}
            .onChange(of:storeKind){_,_ in resetStore()}
            .onChange(of:prompt){_,_ in resetStore()}
            .onChange(of:model.member?.id){_,_ in resetStore()}
            .onDisappear{storeTask?.cancel();storeTask=nil;storeToken=UUID();busy=false}
    }
    private func run(_ task:()async throws->Void)async{busy=true;error=nil;defer{busy=false};do{try await task()}catch{self.error=error.localizedDescription}}
    private func refresh()async{
        await run{
            switch experience{
            case .flow:rows=await model.flow()
            case .moments:rows=MomentSelection(catalog:model.visible,daily:model.listening.rows,hourly:model.moments.rows).tracks.filter{model.playable($0)}
            case .connections,.universe:if let root=model.player.track ?? model.visible.first{connection=await model.connections(root,universe:experience == .universe)}
            case .friends:try await model.refreshSocial()
            case .data:if let root=model.player.track{data=try await model.noiseData(root)}
            default:break
            }
        }
    }
    private func connectionRefresh(_ track:Track){Task{await run{connection=await model.connections(track,universe:experience == .universe)}}}
    private func submitDJ(){let text=prompt.trimmingCharacters(in:.whitespacesAndNewlines);guard !text.isEmpty,!busy else{return};prompt="";Task{await run{let result=try await model.dj(text,previous:intent,seen:seen);intent=result.0;reply=result.0.response;rows=result.1;seen.formUnion(rows.map(\.id))}}}
    private func resetStore(){
        storeTask?.cancel();storeTask=nil;storeToken=UUID();storeResults=[];nextIndex=0;hasMore=false;pinnedSpotify=nil;busy=false;error=nil
    }
    private func searchStore(reset:Bool){
        let term=prompt.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty,!busy else{return}
        if reset{resetStore();submittedStoreQuery=term}
        guard term==submittedStoreQuery else{return}
        let token=storeToken,kind=storeKind,offset=nextIndex,provider=pinnedSpotify
        busy=true;error=nil
        storeTask=Task{
            defer{if token==storeToken{busy=false;storeTask=nil}}
            do{
                let page:StorePageResult
                if let provider{page=try await model.searchStore(term,kind:kind,useSpotify:provider,index:offset)}
                else{page=try await model.searchIntegratedStore(term,kind:kind,index:offset)}
                guard token==storeToken,!Task.isCancelled else{return}
                if let first=page.items.first{pinnedSpotify=first.id.hasPrefix("s")}
                var seen=Set(storeResults.map(\.id));storeResults += page.items.filter{seen.insert($0.id).inserted}
                nextIndex += page.advance;hasMore=page.hasNext && page.advance>0
            }catch{if token==storeToken{self.error=MobileTransferError.description(error)}}
        }
    }
}

@MainActor
struct MobileChat:View{
    @ObservedObject var model:MobileModel
    let peer:SocialPerson
    @State private var messages:[ChatMessage]=[]
    @State private var text=""
    @State private var blend:BlendState?
    @State private var error:String?
    @State private var sending=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(spacing:8){
            if let blend,blend.status != .new{
                VStack(alignment:.leading,spacing:8){
                    Label("Nøise Blend",systemImage:"circle.hexagongrid.fill").font(.headline)
                    switch blend.status{
                    case .invited:HStack{Button("Aceptar"){updateBlend(.accept)};Button("Rechazar"){updateBlend(.reject)}}
                    case .waiting:HStack{Text("Invitación pendiente");Button("Cancelar"){updateBlend(.cancel)}}
                    case .ready:Button("Guardar Blend"){model.edit(.init(.createBlend,target:blend.id ?? UUID().uuidString.lowercased(),text:"Blend · "+peer.name,trackIDs:blend.tracks))}
                    default:Text(blend.status.rawValue).font(.caption)
                    }
                }.padding().frame(maxWidth:.infinity,alignment:.leading).background(.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:14))
            }
            ScrollViewReader{proxy in
                ScrollView{
                    LazyVStack(spacing:10){
                        ForEach(messages,id:\.key){message in
                            HStack{if message.from==model.member?.id{Spacer(minLength:40)};Text(message.text.isEmpty ? message.ref:message.text).padding(12).background(.secondary.opacity(message.from==model.member?.id ? 0.25:0.12),in:RoundedRectangle(cornerRadius:16));if message.from != model.member?.id{Spacer(minLength:40)}}.id(message.key)
                        }
                    }.padding(.vertical,10)
                }.onChange(of:messages.last?.key){_,key in if let key{withAnimation(.easeOut(duration:0.2)){proxy.scrollTo(key,anchor:.bottom)}}}
            }
            if let error{Text(error).font(.caption).foregroundStyle(.red)}
            HStack{TextField("Mensaje",text:$text,axis:.vertical).textFieldStyle(.roundedBorder);Button(action:send){Image(systemName:"paperplane.fill")}.disabled(sending || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
        }.padding().navigationTitle(peer.name).navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cerrar"){dismiss()}};ToolbarItem(placement:.primaryAction){Menu{Button("Invitar a Blend"){updateBlend(.invite)};Button("Actualizar Blend"){updateBlend(.status)};Button("Actualizar mensajes"){Task{await refresh()}}}label:{Image(systemName:"circle.hexagongrid")}}}
        .task{await refresh();do{blend=try await model.blend(peer.id,action:.status)}catch{};while !Task.isCancelled{try? await Task.sleep(for:.seconds(5));if !Task.isCancelled{await refresh()}}}
    }
    private func refresh()async{do{let new=try await model.messages(peer.id);guard !Task.isCancelled else{return};messages=ChatMessage.merge(messages,new)}catch{if !Task.isCancelled{self.error=error.localizedDescription}}}
    private func send(){let outgoing=text;guard !outgoing.isEmpty else{return};sending=true;Task{defer{sending=false};do{let message=try await model.send(peer.id,text:outgoing);messages=ChatMessage.merge(messages,[message]);if text==outgoing{text=""};error=nil}catch{self.error=error.localizedDescription}}}
    private func updateBlend(_ action:BlendAction){Task{do{let result=try await model.blend(peer.id,action:action,invitation:blend?.invitationID);withAnimation(.spring(response:0.45,dampingFraction:0.75)){blend=result}}catch{self.error=error.localizedDescription}}}
}

@MainActor
struct MobileMixEditor:View{
    @ObservedObject var model:MobileModel
    let playlist:Playlist
    @State private var selected=0
    @State private var plan=MixPlan()
    @State private var basePlan=MixPlan()
    @State private var message=""
    @State private var waveA:[WaveformBin]=[]
    @State private var waveB:[WaveformBin]=[]
    private var currentPlaylist:Playlist{model.playlists.first(where:{$0.id==playlist.id}) ?? playlist}
    private var tracks:[Track]{model.rows(currentPlaylist.trackIDs)}
    private var remotePlan:MixPlan?{guard tracks.indices.contains(selected+1),tracks.indices.contains(selected)else{return nil};return currentPlaylist.mix.plan(tracks[selected].id,tracks[selected+1].id)}
    var body:some View{
        if tracks.count>=2{
            DisclosureGroup("Modo mezclas"){
                VStack(alignment:.leading,spacing:12){
                    Toggle("Mezclas de playlist",isOn:Binding(get:{currentPlaylist.mix.enabled},set:{model.edit(.init(.mixEnabled,target:playlist.id,flag:$0))}))
                    Picker("Transición",selection:$selected){ForEach(0..<(tracks.count-1),id:\.self){i in Text(tracks[i].title+" → "+tracks[i+1].title).tag(i)}}
                    HStack{Text("Duración");Slider(value:$plan.duration,in:1...25,step:1);Text("\(Int(plan.duration)) s")}
                    if tracks.indices.contains(selected+1){
                        let a=tracks[selected],b=tracks[selected+1]
                        let window=plan.window(outDuration:a.duration,inDuration:b.duration)
                        Text("Salida: "+a.title).font(.caption.bold())
                        wave(waveA,mark:window.outStart/max(1,a.duration))
                        Slider(value:Binding(get:{window.outStart},set:{plan.outOffset=a.duration-plan.duration*plan.outRate-$0}),in:0...max(1,a.duration-plan.duration*plan.outRate),step:0.5)
                        Text(String(format:"%.1f s",window.outStart)).font(.caption.monospacedDigit())
                        Text("Entrada: "+b.title).font(.caption.bold())
                        wave(waveB,mark:window.inStart/max(1,b.duration))
                        Slider(value:$plan.inOffset,in:0...max(1,b.duration-plan.duration),step:0.5)
                        HStack{Text("Velocidad salida");Slider(value:$plan.outRate,in:0.75...1.25,step:0.01);Text(String(format:"%.2fx",plan.outRate))}
                        HStack{Text("Velocidad entrada");Slider(value:$plan.inRate,in:0.75...1.25,step:0.01);Text(String(format:"%.2fx",plan.inRate))}
                        curve("Volumen salida",points:$plan.outVolume,range:0...1)
                        curve("Volumen entrada",points:$plan.inVolume,range:0...1)
                        curve("Bajos salida",points:$plan.outBass,range:-18...6)
                        curve("Bajos entrada",points:$plan.inBass,range:-18...6)
                        Button("Guardar transición"){save(a,b)}.buttonStyle(.borderedProminent)
                    }
                    if !message.isEmpty{Text(message).font(.caption).foregroundStyle(.secondary)}
                }.padding(.vertical,10)
            }.padding(14).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:14)).onAppear(perform:load).onChange(of:selected){_,_ in load()}.onChange(of:remotePlan){_,latest in
                guard let latest,latest != basePlan else{return}
                if plan==basePlan{plan=latest;basePlan=latest;message="Mezcla actualizada"}else{message="La transición cambió en otro dispositivo; vuelve a seleccionarla antes de guardar."}
            }
        }
    }
    private func load(){
        guard tracks.indices.contains(selected+1)else{return}
        let a=tracks[selected],b=tracks[selected+1],id=selected
        plan=currentPlaylist.mix.plan(a.id,b.id);basePlan=plan;message="";waveA=[];waveB=[]
        let first=model.localURL(a),second=model.localURL(b)
        Task{
            let values=await Task.detached(priority:.utility){((first.flatMap{try? AudioWaveform.read($0,count:96)}) ?? [],(second.flatMap{try? AudioWaveform.read($0,count:96)}) ?? [])}.value
            if selected==id{waveA=values.0;waveB=values.1}
        }
    }
    private func wave(_ bins:[WaveformBin],mark:Double)->some View{
        Canvas{context,size in
            for (i,b) in bins.enumerated(){
                let dx=size.width/CGFloat(max(1,bins.count)),x=CGFloat(i)*dx
                let h=max(1,CGFloat(b.peak)*size.height)
                context.fill(Path(roundedRect:CGRect(x:x,y:(size.height-h)/2,width:max(1,dx-1),height:h),cornerRadius:1),with:.color(.secondary.opacity(0.7)))
            }
            let x=size.width*CGFloat(min(1,max(0,mark)))
            context.fill(Path(CGRect(x:x,y:0,width:2,height:size.height)),with:.color(.white))
        }.frame(height:36).background(.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:7))
    }
    private func curve(_ title:String,points:Binding<[MixPoint]>,range:ClosedRange<Double>)->some View{
        DisclosureGroup(title){
            ForEach(points.wrappedValue.indices,id:\.self){i in
                HStack{Text(String(format:"%.1fs",points.wrappedValue[i].t*plan.duration)).font(.caption.monospacedDigit());Slider(value:Binding(get:{points.wrappedValue[i].v},set:{points.wrappedValue[i].v=$0}),in:range);if i>0 && i<points.wrappedValue.count-1{Button{points.wrappedValue.remove(at:i)}label:{Image(systemName:"minus.circle")}}}
            }
            Button("Añadir punto"){var values=points.wrappedValue;guard values.count<24 else{return};let gaps=zip(values,values.dropFirst()).map{($0.0.t,$0.1.t)};guard let pair=gaps.max(by:{($0.1-$0.0)<($1.1-$1.0)})else{return};let t=(pair.0+pair.1)/2;values.append(MixPoint(t:t,v:MixPlan.curveValue(values,at:t)));points.wrappedValue=values.sorted{$0.t<$1.t}}
        }
    }
    private func save(_ a:Track,_ b:Track){
        guard remotePlan==basePlan else{message="La transición cambió en otro dispositivo. Selecciona otra y vuelve a esta.";return}
        if selected>0{let prior=tracks[selected-1],previous=currentPlaylist.mix.plan(prior.id,a.id);guard plan.canFollow(previous:previous,previousDuration:prior.duration,currentDuration:a.duration,nextDuration:b.duration)else{message="La transición se cruza con la anterior.";return}}
        if tracks.indices.contains(selected+2){let c=tracks[selected+2],next=currentPlaylist.mix.plan(b.id,c.id);guard next.canFollow(previous:plan,previousDuration:a.duration,currentDuration:b.duration,nextDuration:c.duration)else{message="La transición se cruza con la siguiente.";return}}
        model.edit(.init(.mixPair,target:playlist.id,text:PlaylistMix.key(a.id,b.id),mixPlan:plan));basePlan=plan;message="Transición guardada"
    }
}
@MainActor
struct MobileAISettings:View{
    @ObservedObject var model:MobileModel
    @State private var key=""
    @State private var status=""
    var body:some View{
        Form{
            Picker("Proveedor",selection:$model.djPrefs.provider){ForEach(DJProvider.allCases){Text($0.label).tag($0)}}
            Toggle("Usar IA para DJ",isOn:$model.djPrefs.useDJ)
            SecureField("Clave API",text:$key)
            Button("Guardar en llavero"){Task{do{try await model.saveAI(key);key="";status="Credencial guardada"}catch{status=error.localizedDescription}}}.disabled(key.isEmpty)
            Text(status).font(.caption)
        }.navigationTitle("Inteligencia artificial").onChange(of:model.djPrefs){_,_ in model.saveDJPrefs()}
    }
}
@MainActor
final class MobileSpotifyAuth:NSObject,ObservableObject,ASWebAuthenticationPresentationContextProviding{
    private var session:ASWebAuthenticationSession?
    func presentationAnchor(for session:ASWebAuthenticationSession)->ASPresentationAnchor{
        UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap(\.windows).first(where:{$0.isKeyWindow}) ?? ASPresentationAnchor()
    }
    func connect(_ login:SpotifyLogin,completion:@escaping (Result<URL,Error>)->Void){
        let auth=ASWebAuthenticationSession(url:login.url,callbackURLScheme:SpotifyLogin.scheme){url,error in
            Task{@MainActor in if let url{completion(.success(url))}else{completion(.failure(error ?? NoiseError.invalidResponse))}}
        };auth.presentationContextProvider=self;session=auth
        if !auth.start(){completion(.failure(NoiseError.invalidResponse))}
    }
}
@MainActor
struct MobileSpotifySettings:View{
    @ObservedObject var model:MobileModel
    @StateObject private var auth=MobileSpotifyAuth()
    @State private var status=""
    var body:some View{
        Form{
            TextField("Spotify Client ID",text:$model.spotifyClient).textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("Callback: "+SpotifyLogin.callback).font(.caption).textSelection(.enabled)
            Button("Conectar Spotify"){do{let login=try model.spotifyLogin();auth.connect(login){result in Task{do{try await model.connectSpotify(login,callback:result.get());status="Spotify conectado"}catch{status=error.localizedDescription}}}}catch{status=error.localizedDescription}}
            Text(status).font(.caption)
        }.navigationTitle("Spotify")
    }
}
@MainActor
struct MobileEQSettings:View{
    @ObservedObject var model:MobileModel
    var body:some View{
        Form{
            Toggle("Activar Nøise EQ",isOn:$model.audioPrefs.equalizer.enabled)
            Menu("Preajustes"){ForEach(EqualizerState.presets.keys.sorted(),id:\.self){preset in Button(preset){model.audioPrefs.equalizer.preset(preset)}}}
            ForEach(model.audioPrefs.equalizer.bands.indices,id:\.self){index in
                VStack(alignment:.leading){HStack{Text("\(Int(model.audioPrefs.equalizer.bands[index].frequency)) Hz");Spacer();Text(String(format:"%+.1f dB",model.audioPrefs.equalizer.bands[index].gain)).monospacedDigit()};Slider(value:$model.audioPrefs.equalizer.bands[index].gain,in:-12...12,step:0.5)}
            }
            HStack{Text("Ganancia");Slider(value:$model.audioPrefs.equalizer.master,in:-12...6,step:0.5)}
        }.navigationTitle("Nøise EQ")
    }
}
@MainActor
struct MobileAnimatedArt:View{
    @ObservedObject var model:MobileModel
    var track:Track?
    @State private var video:URL?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    private var motionAllowed:Bool{model.motionEnabled && !model.lowPower && !reduce && phase == .active}
    var body:some View{
        MobileArt(model:model,track:track)
            .overlay{if motionAllowed,let video{MobileVideoCover(url:video).clipShape(RoundedRectangle(cornerRadius:9))}}
            .task(id:[track?.id ?? "",model.member?.id ?? "",String(motionAllowed)].joined(separator:"|")){
                video=nil
                if let track,motionAllowed{let url=await model.motionURL(track);if !Task.isCancelled{withAnimation(.easeInOut(duration:0.3)){video=url}}}
            }
    }
}
struct MobileVideoCover:UIViewRepresentable{
    let url:URL
    final class Cover:UIView{
        override class var layerClass:AnyClass{AVPlayerLayer.self}
        var videoLayer:AVPlayerLayer{layer as! AVPlayerLayer}
        var looper:AVPlayerLooper?
        var url:URL?
        func show(_ file:URL){
            guard url != file else{return};url=file
            let player=AVQueuePlayer();player.isMuted=true
            looper=AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:file))
            videoLayer.player=player;videoLayer.videoGravity = .resizeAspectFill;player.play()
        }
    }
    func makeUIView(context:Context)->Cover{let view=Cover();view.show(url);return view}
    func updateUIView(_ uiView:Cover,context:Context){uiView.show(url)}
    static func dismantleUIView(_ uiView:Cover,coordinator:()){uiView.videoLayer.player?.pause();uiView.videoLayer.player=nil;uiView.looper=nil}
}
@MainActor
struct MobileCarView:View{
    @ObservedObject var model:MobileModel
    @ObservedObject var player:MobilePlayer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var phase
    private var meterAllowed:Bool{model.wavesEnabled && !model.lowPower && !reduce && phase == .active}
    var body:some View{
        GeometryReader{g in
            VStack(spacing:10){
                HStack{Button{dismiss()}label:{Image(systemName:"xmark.circle.fill").font(.title)};Spacer();TimelineView(.periodic(from:Date(),by:30)){time in Text(time.date.formatted(.dateTime.hour().minute())).font(.title2.monospacedDigit().bold())};Spacer();Image(systemName:"car.fill")}
                let layout:AnyLayout=g.size.width>g.size.height ? AnyLayout(HStackLayout(spacing:24)):AnyLayout(VStackLayout(spacing:16))
                layout{
                    VStack(spacing:12){
                        MobileAnimatedArt(model:model,track:player.track).frame(maxWidth:min(275,g.size.width*0.65),maxHeight:g.size.height*0.52)
                        Text(player.track?.title ?? "Nøise").font(.title2.bold()).lineLimit(1)
                        Text(player.track?.artistLabel ?? "").foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing:32){Button{player.previous()}label:{Image(systemName:"backward.end.fill")};Button{player.toggle()}label:{Image(systemName:player.playing ? "pause.circle.fill":"play.circle.fill").font(.system(size:53))};Button{player.next()}label:{Image(systemName:"forward.end.fill")}}.font(.title2)
                    }.frame(maxWidth:.infinity)
                    VStack{MobileLyrics(model:model,player:player);if meterAllowed{LyricRibbons(active:player.playing,color:.white,amplitude:{player.visualAmplitude}).frame(height:55)}}.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }.padding(18)
        }.background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
            .onAppear{model.setLyricsPresentation(true);player.useVisualMeter(meterAllowed)}.onDisappear{model.setLyricsPresentation(false);player.useVisualMeter(false)}.onChange(of:meterAllowed){_,active in player.useVisualMeter(active)}
    }
}

@MainActor
struct MobileMonthlyStories:View{
    @ObservedObject var model:MobileModel
    let summary:WrappedSummary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var page=0
    @State private var elapsed=0.0
    @State private var paused=false
    var body:some View{
        VStack(spacing:14){
            HStack(spacing:3){ForEach(WrappedSummary.durations.indices,id:\.self){i in GeometryReader{g in Capsule().fill(.white.opacity(0.2)).overlay(alignment:.leading){Capsule().fill(.white).frame(width:g.size.width*CGFloat(i<page ? 1:i==page ? min(1,elapsed/WrappedSummary.durations[page]):0))}}.frame(height:3)}}
            HStack{Text(summary.monthLabel+" / NØISE").font(.caption.bold());Spacer();Button{paused.toggle()}label:{Image(systemName:paused ? "play.fill":"pause.fill")};Button{dismiss()}label:{Image(systemName:"xmark")}}
            ScrollView{story.frame(maxWidth:500).frame(maxWidth:.infinity).padding(.vertical,25)}.id(page).transition(.opacity)
            HStack{Button{move(-1)}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.disabled(page==0);Spacer();Text("\(page+1)/12").font(.caption);Spacer();Button{if page==11{dismiss()}else{move(1)}}label:{Image(systemName:"chevron.right").frame(width:44,height:44)}}
        }.padding(18).foregroundStyle(.white).tint(.white).background(LinearGradient(colors:[.black,.indigo.opacity(0.9),.purple.opacity(0.8)],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
        .task(id:page){while !Task.isCancelled{do{try await Task.sleep(for:.milliseconds(100))}catch{return};if !paused && phase == .active{elapsed=min(WrappedSummary.durations[page],elapsed+0.1);if elapsed>=WrappedSummary.durations[page] && page<11{move(1);return}}}}
    }
    private func move(_ d:Int){withAnimation(reduced ? nil:.easeInOut(duration:0.24)){page=min(11,max(0,page+d));elapsed=0}}
    private func hero(_ title:String,_ rank:WrappedSummary.Rank?)->some View{VStack(spacing:20){Text(title).font(.headline);MobileArt(model:model,track:rank.flatMap{model.rows([$0.trackID]).first}).frame(maxWidth:220);Text(rank?.name ?? "Sin datos").font(.largeTitle.bold()).multilineTextAlignment(.center);Text("\(Int((rank?.seconds ?? 0)/60)) min · \(rank?.plays ?? 0) reproducciones")}}
    private func metric(_ title:String,_ value:String,_ detail:String,_ symbol:String)->some View{VStack(spacing:25){Text(title).font(.title3.bold());Image(systemName:symbol).font(.system(size:90,weight:.thin));Text(value).font(.system(size:46,weight:.heavy)).minimumScaleFactor(0.5).multilineTextAlignment(.center);Text(detail).multilineTextAlignment(.center)}}
    private func ranking(_ title:String,_ ranks:[WrappedSummary.Rank])->some View{VStack(alignment:.leading,spacing:15){Text(title).font(.largeTitle.bold());ForEach(Array(ranks.enumerated()),id:\.offset){i,r in HStack{Text(String(i+1));MobileArt(model:model,track:model.rows([r.trackID]).first).frame(width:45,height:45);Text(r.name).lineLimit(2);Spacer();Text("\(Int(r.seconds/60)) min").font(.caption)}}}}
    @ViewBuilder private var story:some View{
        if summary.seconds<=0{metric("Tu resumen mensual","Sin escuchas","Escucha música para crear tu resumen.","music.note")}
        else{switch page{
        case 0:hero("Tu artista más escuchado",summary.topArtists.first)
        case 1:ranking("Tus artistas",summary.topArtists)
        case 2:hero("Tu canción del mes",summary.topSongs.first)
        case 3:ranking("Tus 5 canciones",summary.topSongs)
        case 4:metric("Tu día más musical",summary.bestDay?.id ?? "—","\(Int((summary.bestDay?.seconds ?? 0)/60)) minutos","sun.max")
        case 5:metric("Tu personalidad",summary.personality.name,summary.personality.detail,"sparkles")
        case 6:metric("Racha mensual","\(summary.longest) días","Días consecutivos de escucha","flame")
        case 7:hero("En bucle",summary.loop)
        case 8:hero("Obsesión del mes",summary.obsession)
        case 9:ranking("Tus géneros",summary.topGenres)
        case 10:metric("Tu resumen","\(Int(summary.seconds/60)) min","\(summary.songCount) canciones · \(summary.artistCount) artistas","waveform")
        default:VStack(spacing:20){metric("Nøise Capsule",summary.monthLabel,"\(summary.capsule.count) canciones","waveform");Button("Guardar playlist"){model.edit(.init(.createCapsule,target:UUID().uuidString.lowercased(),text:summary.capsuleName,trackIDs:summary.capsule.map(\.trackID)));dismiss()}.buttonStyle(.borderedProminent)}
        }}
    }
}

@MainActor
struct MobileConnectSection:View{
    @ObservedObject var model:MobileModel
    @State private var working=false
    @State private var status=""
    var body:some View{
        Section("Transmitir"){
            if let active=model.activePlaybackDevice{
                if active == model.currentDeviceID{
                    Label("Este iPhone · Reproduciendo",systemImage:"checkmark.circle.fill").foregroundStyle(.tint)
                }else{
                    Button{run{try await model.takeDevice()}}label:{Label("Transferir a este iPhone",systemImage:"iphone")}
                        .disabled(!model.canTransferDevices || working)
                }
            }else{Text("No hay reproducción activa").foregroundStyle(.secondary)}
            ForEach(model.connectedDevices.filter{$0.id != model.currentDeviceID}){device in
                Button{run{try await model.transferDevice(to:device.id)}}label:{
                    HStack{Image(systemName:"antenna.radiowaves.left.and.right");Text(device.label).lineLimit(1);Spacer();if device.id==model.activePlaybackDevice{Image(systemName:"checkmark.circle.fill")}}
                }.disabled(!model.canTransferDevices || device.id==model.activePlaybackDevice || working)
            }
            if model.connectedDevices.allSatisfy({$0.id==model.currentDeviceID}){
                Text("No hay otros dispositivos conectados").font(.caption).foregroundStyle(.secondary)
            }
            if working{ProgressView()}
            if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
        }
        .task{if model.deviceSnapshot==nil{_ = try? await model.deviceRequest("snapshot")}}
    }
    private func run(_ action:@escaping ()async throws->Void){
        guard !working else{return};working=true;status=""
        Task{defer{working=false};do{try await action();status="Transferencia solicitada"}catch{status=error.localizedDescription}}
    }
}
@MainActor
struct MobileConnectPage:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        Form{MobileConnectSection(model:model)}
            .navigationTitle("Transmitir").toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
    }
}
@MainActor
struct MobileSharePage:View{
    @ObservedObject var model:MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode=ShareMode.single
    @State private var status=""
    @State private var working=false
    @State private var search=""
    var body:some View{
        Form{
            MobileConnectSection(model:model)
            Section("Nøise Share"){
                if let room=model.shareSnapshot?.room{
                    Text(room.mode.title).font(.headline)
                    Text(room.phase=="preparing" ? "Preparando":room.phase=="scheduled" ? "Sincronizando":room.playing ? "Reproduciendo":"En pausa").foregroundStyle(.secondary)
                    if let id=room.trackID,let track=model.rows([id]).first{HStack{MobileArt(model:model,track:track).frame(width:45,height:45);Text(track.title).lineLimit(2)}}
                    ForEach(model.shareSnapshot?.members ?? []){member in HStack{Text(member.name);Spacer();Text(member.status=="joined" ? "Conectado":"Invitado").font(.caption)}}
                    if room.host==model.member?.id{
                        ForEach(model.social?.friends ?? []){peer in Button("Invitar "+peer.name){request(.invite,["p_room":.string(room.id),"p_user":.string(peer.id)])}}
                        Button(room.party == nil ? "Activar Nøise Party":"Desactivar Nøise Party"){request(room.party == nil ? .partyEnable:.partyDisable,["p_room":.string(room.id),"p_duration":.number(model.player.duration)])}
                    }else if room.party==nil{
                        HStack{ForEach(["prev","toggle","next"],id:\.self){command in Button{request(.command,["p_room":.string(room.id),"p_command":.string(command),"p_position":.number(0),"p_track":.null])}label:{Image(systemName:command=="prev" ? "backward.end.fill":command=="next" ? "forward.end.fill":"playpause.fill").frame(maxWidth:.infinity)}}}
                    }
                    if let party=room.party{
                        Text("Nøise Party").font(.headline)
                        Text(party.closed ? "Votación cerrada":"\(Int(party.remaining(position:model.shareSnapshot?.position() ?? 0))) s para votar")
                        ForEach(party.candidates){candidate in Button{request(.partyVote,["p_room":.string(room.id),"p_entry":.string(party.round),"p_track":.string(candidate.id)])}label:{HStack{Text(model.rows([candidate.id]).first?.title ?? "Canción");Spacer();Text("\(candidate.votes) votos")}}.disabled(party.closed || model.member.map{party.votes[$0.id] != nil}==true)}
                        TextField("Buscar canción para proponer",text:$search)
                        if !search.isEmpty,!party.closed{ForEach(model.visible.filter{$0.matches(search) && !$0.isLocal}.prefix(8)){song in Button(song.title){request(.partyPropose,["p_room":.string(room.id),"p_entry":.string(party.round),"p_track":.string(song.id)])}}}
                    }
                    Button(room.host==model.member?.id ? "Finalizar sala":"Salir de sala",role:.destructive){request(room.host==model.member?.id ? .end:.leave,["p_room":.string(room.id)])}
                }else{
                    Picker("Modo",selection:$mode){ForEach(ShareMode.allCases,id:\.self){Text($0.title).tag($0)}}
                    Button("Crear sala"){request(.create,["p_mode":.string(mode.rawValue)])}
                    ForEach(model.shareSnapshot?.invites ?? []){invite in VStack(alignment:.leading){Text(invite.name);HStack{Button("Aceptar"){request(.accept,["p_room":.string(invite.id)])};Button("Rechazar"){request(.decline,["p_room":.string(invite.id)])}}.buttonStyle(.bordered)}}
                    Button("Actualizar invitaciones"){request(.snapshot)}
                }
            }.disabled(model.activePlaybackDevice != nil && !model.ownsDevice)
            if model.shareSnapshot?.room != nil{
                Section("Cola compartida"){
                    NavigationLink{MobileQueuePage(model:model,readOnly:true)}label:{
                        Label("Ver cola de la sesión",systemImage:"list.bullet")
                    }
                }
            }
            if working{ProgressView()}
            if !status.isEmpty{Text(status).font(.caption)}
        }.navigationTitle("Compartir música").toolbar{ToolbarItem(placement:.confirmationAction){Button("Listo"){dismiss()}}}
        .task{try? await model.refreshSocial();if model.shareSnapshot==nil{_ = try? await model.shareRequest(.snapshot)};if model.deviceSnapshot==nil{_ = try? await model.deviceRequest("snapshot")}}
    }
    private func request(_ action:ShareAction,_ args:[String:JSONValue]=[:]){run{_ = try await model.shareRequest(action,args:args)}}
    private func run(_ body:@escaping ()async throws->Void){guard !working else{return};working=true;status="";Task{defer{working=false};do{try await body()}catch{status=error.localizedDescription}}}
}
@MainActor
struct MobileAdminPage:View{
    @ObservedObject var model:MobileModel
    @State private var status=""
    @State private var busy=false
    @State private var rejecting:ApprovalItem?
    @State private var deleting:ManagedUser?
    @State private var name=""
    @State private var email=""
    @State private var password=""
    var body:some View{
        Form{
            if let permissions=model.approvals{
                if permissions.allows(.approve){Section("Aprobaciones"){
                    if permissions.items.isEmpty{Text("No hay solicitudes pendientes")}
                    ForEach(permissions.items){item in VStack(alignment:.leading,spacing:6){Text(item.title).font(.headline);Text(item.artist).font(.caption);HStack{if item.allows(.approve){Button("Aprobar"){run{try await model.review(item,decision:.approve)}}};if permissions.permits(.reject),item.allows(.reject){Button("Rechazar",role:.destructive){rejecting=item}}}.buttonStyle(.bordered)}}
                }}
                if permissions.allows(.addUsers){Section("Añadir usuario"){TextField("Nombre",text:$name);TextField("Correo",text:$email).keyboardType(.emailAddress).textInputAutocapitalization(.never);SecureField("Contraseña",text:$password);Button("Crear"){run{try await model.changeUser(.create(name:name,email:email,password:password));name="";email="";password=""}}.disabled(name.isEmpty || !ManagedUserAction.validPassword(password))}}
                if permissions.admin || permissions.allows(.deleteUsers){Section("Usuarios"){
                    ForEach(model.managedUsers){user in VStack(alignment:.leading){Text(user.name).font(.headline);Text(user.email).font(.caption);Text(user.active ? user.role:"Suspendido").font(.caption);if let uid=model.member?.id{HStack{if user.editable(by:permissions,me:uid){Button(user.active ? "Suspender":"Activar"){run{try await model.changeUser(user.active ? .suspend(user):.activate(user))}}};if user.deletable(by:permissions,me:uid){Button("Eliminar",role:.destructive){deleting=user}}}.buttonStyle(.bordered)}}}
                    if model.managedNext != nil{Button("Más usuarios"){run{try await model.loadUsers(next:true)}}}
                }}
                if !permissions.admin && permissions.permissions.isEmpty{Text("No tienes permisos administrativos.")}
            }
            if busy{ProgressView()}
            if !status.isEmpty{Text(status).font(.caption)}
            Button("Actualizar"){refresh()}
        }.navigationTitle("Administración").task{refresh()}
        .alert("Rechazar solicitud",isPresented:Binding(get:{rejecting != nil},set:{if !$0{rejecting=nil}})){Button("Rechazar",role:.destructive){if let item=rejecting{run{try await model.review(item,decision:.reject)}};rejecting=nil};Button("Cancelar",role:.cancel){rejecting=nil}}message:{Text("Se rechazará la canción seleccionada.")}
        .alert("Eliminar usuario",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}})){Button("Eliminar",role:.destructive){if let user=deleting{run{try await model.changeUser(.delete(user))}};deleting=nil};Button("Cancelar",role:.cancel){deleting=nil}}message:{Text("Confirma la eliminación del usuario seleccionado.")}
    }
    private func refresh(){run{try await model.loadApprovals();if let d=model.approvals,d.admin || d.allows(.deleteUsers){try await model.loadUsers()}}}
    private func run(_ body:@escaping ()async throws->Void){guard !busy else{return};busy=true;status="";Task{defer{busy=false};do{try await body()}catch{status=error.localizedDescription}}}
}


@MainActor
struct MobileStoreCollection:View{
    @ObservedObject var model:MobileModel
    var item:StoreItem?=nil
    var personal=false
    @State private var kind=StoreKind.playlist
    @State private var rows:[StoreItem]=[]
    @State private var next=0
    @State private var more=true
    @State private var busy=false
    @State private var status=""
    @State private var generation=UUID()
    var body:some View{
        let index=model.storeMatchIndex
        var seen=Set<String>()
        let matches=rows.compactMap{index.match($0)}.filter{seen.insert($0.id).inserted}
        let playable=matches.filter{model.playable($0)}
        return List{
            if personal{Picker("Biblioteca",selection:$kind){Text("Playlists").tag(StoreKind.playlist);Text("Favoritas").tag(StoreKind.track)}.pickerStyle(.segmented)}
            if rows.contains(where:{$0.kind == .track}){
                Section{
                    Text("\(matches.count) coincidencias en tu biblioteca de \(rows.count) resultados cargados").font(.caption)
                    Button("Reproducir disponibles"){if let song=playable.first{model.play(song,in:playable)}}.disabled(playable.isEmpty)
                    Button("Descargar disponibles en Nøise"){model.enqueue(matches)}.disabled(matches.allSatisfy{model.localURL($0) != nil})
                    Button("Guardar coincidencias en playlist"){let count=model.importMatches(rows,name:item?.title ?? "Importación Spotify");status="\(count) canciones guardadas"}.disabled(matches.isEmpty)
                }
            }
            if item?.kind == .artist{
                ForEach(ArtistReleaseKind.allCases,id:\.self){kind in
                    let group=rows.filter{$0.releaseKind==kind}
                    if !group.isEmpty{
                        Section(kind == .album ? "Álbumes":kind == .ep ? "EP":kind == .single ? "Singles":"Otras publicaciones"){
                            ForEach(group){row in storeRow(row,match:index.match(row),playable:playable)}
                        }
                    }
                }
            }else{
                ForEach(rows){row in storeRow(row,match:index.match(row),playable:playable)}
            }
            if more{Button("Cargar más"){Task{await load()}}.disabled(busy)}
            if busy{ProgressView()}
            if !status.isEmpty{Text(status).font(.caption)}
        }.navigationTitle(item?.title ?? "Spotify")
        .task(id:kind.rawValue+"|"+(model.member?.id ?? "")+"|"+String(model.online)+"|"+String(model.offline)){
            generation=UUID();rows=[];next=0;more=true;busy=false;status="";await load()
            if item?.kind == .artist{
                for _ in 0..<29{guard more,status.isEmpty,!Task.isCancelled else{break};await load()}
            }
        }
    }
    private func storeRow(_ row:StoreItem,match:Track?,playable:[Track])->some View{
        HStack{
            AsyncImage(url:row.cover){image in image.resizable().scaledToFill()}placeholder:{Image(systemName:"music.note").frame(maxWidth:.infinity,maxHeight:.infinity)}.frame(width:44,height:44).clipShape(RoundedRectangle(cornerRadius:7))
            VStack(alignment:.leading){Text(row.title).lineLimit(2);Text(row.artist).font(.caption).foregroundStyle(.secondary)}
            Spacer()
            if row.kind != .track{NavigationLink{MobileStoreCollection(model:model,item:row)}label:{Image(systemName:"chevron.right")}}
            else if let match,model.playable(match){
                Button{model.play(match,in:playable)}label:{Image(systemName:"play.circle")}.buttonStyle(.borderless)
                if model.member != nil,model.localURL(match)==nil{Button{model.enqueue([match])}label:{Image(systemName:"icloud.and.arrow.down")}.buttonStyle(.borderless)}
                else{Image(systemName:"checkmark.circle").foregroundStyle(.secondary)}
            }else{Text("No disponible").font(.caption2).foregroundStyle(.secondary)}
        }
    }
    private func load()async{
        guard !busy,more else{return};busy=true;status="";let token=generation
        defer{if token==generation{busy=false}}
        do{
            let page:StorePageResult
            if let item{page=try await model.storeCollection(item,index:next)}else{page=try await model.spotifyPersonal(kind:kind,index:next)}
            guard token==generation,!Task.isCancelled else{return}
            var seen=Set(rows.map(\.id));rows += page.items.filter{seen.insert($0.id).inserted}
            next += page.advance;more=page.hasNext && page.advance>0
        }catch{if token==generation{status=error.localizedDescription}}
    }
}
