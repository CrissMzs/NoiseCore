import SwiftUI
import AppKit
import NoiseCore

@MainActor
struct Avatar: View {
    var person: SocialPerson
    var size: CGFloat = 43
    var body: some View {
        ZStack {
            Circle().fill(.secondary.opacity(0.12))
            if let avatar = person.avatar, avatar.hasPrefix("data:image/jpeg;base64,"),
               let data = Data(base64Encoded: String(avatar.dropFirst("data:image/jpeg;base64,".count))),
               let image = NSImage(data:data) {
                Image(nsImage:image).resizable().scaledToFill().frame(width:size,height:size).clipShape(Circle())
            } else {
                Image(systemName:"person.fill").font(.system(size:size*0.42)).foregroundStyle(.secondary)
            }
        }.frame(width:size,height:size)
    }
}
@MainActor
struct FriendsPage: View {
    @ObservedObject var model: AppModel
    @State private var directory: SocialDirectory?
    @State private var code = ""
    @State private var loading = false
    @State private var error: String?
    @State private var selected: SocialPerson?
    @State private var confirmRemove = false
    var body: some View {
        VStack(alignment:.leading,spacing:20) {
            HStack {
                Text("Amigos").font(.system(size:31,weight:.bold))
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                IconButton(symbol:"arrow.clockwise",label:"Actualizar") { Task { await refresh() } }.disabled(loading)
            }
            if let directory {
                HStack(alignment:.center,spacing:14) {
                    Avatar(person:directory.profile,size:58)
                    VStack(alignment:.leading,spacing:5) {
                        Text(directory.profile.name).font(.title2.bold())
                        Text(directory.code).font(.system(.callout,design:.monospaced)).textSelection(.enabled).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(directory.code,forType:.string) } label: { Label("Copiar código",systemImage:"doc.on.doc") }.disabled(directory.code.isEmpty)
                }.padding(18).background(model.color.opacity(0.09),in:RoundedRectangle(cornerRadius:16))
                HStack {
                    TextField("Código de amigo",text:$code).textFieldStyle(.roundedBorder)
                    Button("Añadir amigo") { Task { await add() } }.buttonStyle(.borderedProminent).disabled(loading || code.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                SectionTitle(title:"Tus amigos")
                if directory.friends.isEmpty { EmptyMessage(icon:"person.2",title:"Aún no tienes amigos",detail:"Usa su código de Nøise para añadirlos.") }
                ForEach(directory.friends) { friend in
                    HStack(spacing:12) {
                        Button{model.navigate(.person(friend.id))}label:{Avatar(person:friend)}.buttonStyle(.plain)
                        Button{model.navigate(.person(friend.id))}label:{Text(friend.name).font(.headline).lineLimit(1)}.buttonStyle(.plain)
                        Spacer()
                        IconButton(symbol:"bubble.left.and.bubble.right",label:"Conversar",color:model.color) { model.navigate(.chat(friend.id,friend.name)) }
                        Menu {
                            Button("Quitar amistad",role:.destructive) { selected=friend; confirmRemove=true }
                        } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }.padding(10).background(.secondary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
                }
            } else if !loading { EmptyMessage(icon:"person.2",title:"Nøise Social",detail:"No se pudo cargar el directorio de amistades.") }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
        }.task(id:model.account?.id) { await refresh() }
        .confirmationDialog("Quitar amistad",isPresented:$confirmRemove,titleVisibility:.visible) {
            Button("Eliminar amistad",role:.destructive) { if let friend=selected { Task { await remove(friend) } } }
        } message: { Text("La conversación dejará de estar disponible mientras no sean amigos.") }
    }
    private func refresh() async {
        guard !loading, let client=model.socialClient,let uid=model.account?.id else { return }
        loading=true;defer{loading=false}
        do {
            if directory?.profile.id != uid {
                directory=(try? model.store.read(SocialDirectory.self,name:"friends")).flatMap { $0.profile.id==uid ? $0 : nil }
            }
            let value=try await client.socialDirectory()
            guard model.account?.id == uid,!Task.isCancelled else{return};directory=value;try? model.store.write(value,name:"friends");error=nil
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }
    private func add() async {
        guard !loading,let client=model.socialClient,let uid=model.account?.id else{return}
        loading=true;defer{loading=false}
        do {
            let value=try await client.addFriend(code:code)
            guard model.account?.id==uid else{return};directory=value;try? model.store.write(value,name:"friends");code="";error=nil
        } catch {self.error=error.localizedDescription}
    }
    private func remove(_ friend:SocialPerson) async {
        guard !loading,let client=model.socialClient,let uid=model.account?.id else{return}
        loading=true;defer{loading=false}
        do {
            let value=try await client.removeFriend(peer:friend.id)
            guard model.account?.id==uid else{return};directory=value;try? model.store.write(value,name:"friends");error=nil
        } catch {self.error=error.localizedDescription}
    }
}

@MainActor
final class Conversation: ObservableObject {
    @Published var rows: [ChatMessage] = []
    @Published var text = ""
    @Published var error: String?
    @Published var loading = false
    @Published var sending = false
    @Published var cursor: String?
    @Published var connected=false
    @Published private(set) var blendState: BlendState?
    @Published private(set) var blendLoading=false
    @Published private(set) var blendError:String?
    private var pending: PendingChat?
    private var loaded = false
    let uid: String, peer: String
    let store: OfflineStore
    let client: CloudClient
    private var cacheName: String { "chat-" + OfflineStore.digest(peer) }
    private var pendingName: String { "chat-pending-" + OfflineStore.digest(peer) }
    init(uid:String,peer:String,store:OfflineStore,client:CloudClient) {
        self.uid=uid;self.peer=peer;self.store=store;self.client=client
        rows=(try? store.read([ChatMessage].self,name:cacheName)) ?? []
        rows=rows.filter { ($0.from==uid && $0.to==peer) || ($0.from==peer && $0.to==uid) }
        pending=try? store.read(PendingChat.self,name:pendingName)
        text=pending?.text ?? ""
    }
    func refresh(older:Bool=false) async {
        guard !loading, !older || (cursor != nil && rows.count<240) else{return}
        loading=true;defer{loading=false}
        do {
            var page=try await client.chat(peer:peer,cursor:older ? cursor : nil,expectedUID:uid)
            try Task.checkCancellation()
            var messages=page.messages
            if !older,loaded,!rows.isEmpty {
                let known=Set(rows.map(\.key));var pages=0
                while !messages.contains(where:{known.contains($0.key)}),let following=page.cursor,
                      pages<8,messages.count<240 {
                    let next=try await client.chat(peer:peer,cursor:following,expectedUID:uid)
                    if next.cursor==following{break}
                    page=next;messages.append(contentsOf:page.messages);pages+=1
                    try Task.checkCancellation()
                }
            }
            if older || !loaded || cursor == nil {cursor=page.cursor}
            rows=ChatMessage.merge(rows,messages)
            loaded=true;error=nil
            try store.write(rows,name:cacheName)
            if let pending,rows.contains(where:{$0.from==uid && $0.id==pending.id}) {
                self.pending=nil;try store.write(Optional<PendingChat>.none,name:pendingName)
                if text==pending.text{text=""}
            }
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }
    func refreshBlend() async {
        guard !blendLoading else{return}
        blendLoading=true;defer{blendLoading=false}
        do {
            let state=try await client.blend(peer:peer,action:.status,expectedUID:uid)
            try Task.checkCancellation()
            blendState=state;blendError=nil
        }catch{if !Task.isCancelled{blendError=error.localizedDescription}}
    }
    func changeBlend(_ action:BlendAction,catalog:[Track],favorites:[String]) async {
        guard !blendLoading else{return}
        blendLoading=true;defer{blendLoading=false}
        do{
            var candidates:[String]=[]
            if action == .invite || action == .accept {
                let stats=try await client.personalStats(expectedUID:uid)
                candidates=await Task.detached(priority:.userInitiated){
                    PersonalDNA(catalog:catalog,stats:stats,favorites:favorites).blendCandidates(catalog)
                }.value
                try Task.checkCancellation()
            }
            let result=try await client.blend(peer:peer,action:action,candidates:candidates,invitationID:blendState?.invitationID,expectedUID:uid)
            try Task.checkCancellation()
            blendState=result;blendError=nil
            if action == .invite,result.status == .waiting,result.changed,let id=result.invitationID {
                // The RPC is authoritative even if the ordinary chat marker fails.
                if let pending=try? PendingChat(text:"Invitación de Nøise Blend · "+id),
                   let row=try? await client.sendChat(peer:peer,pending:pending,expectedUID:uid) {
                    rows=ChatMessage.merge(rows,[row]); try? store.write(rows,name:cacheName)
                }
            }
        }catch{if !Task.isCancelled{blendError=error.localizedDescription}}
    }
    func event(_ event: InboxEvent) async {
        switch event {
        case .connected:
            connected=true;Task { [weak self] in await self?.refresh();await self?.refreshBlend() }
        case .message(let body):
            guard let message=ChatMessage(json:body,uid:uid,peer:peer) else{return}
            rows=ChatMessage.merge(rows,[message])
            try? store.write(rows,name:cacheName)
            if let pending, message.from==uid,message.id==pending.id {
                self.pending=nil;try? store.write(Optional<PendingChat>.none,name:pendingName)
                if text==pending.text{text=""}
            }
        case .signal(let name,let body):
            if name=="blend-changed",body["peer"].string==peer {
                Task{[weak self] in await self?.refreshBlend()}
            }
        }
    }
    func realtimeLoop() async {
        var delay=1.5
        while !Task.isCancelled {
            do {
                try await client.listenInbox { [weak self] event in
                    await self?.event(event)
                }
            } catch { }
            if connected {delay=1.5}
            connected=false
            if Task.isCancelled{break}
            try? await Task.sleep(for:.seconds(delay))
            delay=min(60,delay*2)
        }
    }
    func reconciliationLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for:.seconds(connected ? 60 : 12))
            if Task.isCancelled{break};await refresh();await refreshBlend()
        }
    }
    func send() async {
        guard !sending else{return}
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty,value.utf8.count<=600 else{return}
        sending=true;defer{sending=false}
        do {
            let current:PendingChat
            if let pending,pending.text==value {
                if !pending.canRetry() {
                    await refresh()
                    if self.pending == nil { return }
                    error="No se pudo verificar el envío anterior. Borra el intento pendiente antes de enviar uno nuevo."
                    return
                }
                current=pending
            } else {
                guard pending == nil else {
                    error="Confirma o descarta el intento anterior antes de enviar un mensaje distinto."
                    return
                }
                current=try PendingChat(text:value)
            }
            pending=current
            try store.write(current,name:pendingName)
            let message=try await client.sendChat(peer:peer,pending:current,expectedUID:uid)
            try Task.checkCancellation()
            rows=ChatMessage.merge(rows,[message]);try store.write(rows,name:cacheName)
            pending=nil;try store.write(Optional<PendingChat>.none,name:pendingName)
            // Preserve a draft that changed while sending.
            if text.trimmingCharacters(in:.whitespacesAndNewlines)==value{text=""}
            error=nil
        } catch {if !Task.isCancelled {self.error=error.localizedDescription}}
    }
    func discardPending() {
        pending=nil;try? store.write(Optional<PendingChat>.none,name:pendingName);error=nil
    }
}

@MainActor
struct ChatPageView: View {
    @ObservedObject var model: AppModel
    var peer:String
    var name:String
    @State private var conversation:Conversation?
    @State private var showingBlend=false
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Image(systemName:"person.crop.circle.fill").font(.system(size:32)).foregroundStyle(model.color)
                VStack(alignment:.leading,spacing:3) {
                    Text(name).font(.title2.bold()).lineLimit(1)
                    if let conversation {Text(conversation.connected ? "En tiempo real" : "Reconectando · historial disponible").font(.caption).foregroundStyle(.secondary)}
                }
                Spacer()
                if let conversation {
                    BlendHeaderButton(conversation:conversation){showingBlend=true}
                    IconButton(symbol:"arrow.clockwise",label:"Actualizar conversación") {Task{await conversation.refresh()}}
                }
            }.padding(.vertical,9)
            Divider()
            if let conversation {
                ConversationView(conversation:conversation,accent:model.color)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { ProgressView("Abriendo conversación…").frame(maxWidth:.infinity,maxHeight:.infinity) }
        }.sheet(isPresented:$showingBlend) {
            if let conversation { BlendPanel(model:model,conversation:conversation,peerName:name) }
        }.task(id:(model.account?.id ?? "")+peer) {
            guard let client=model.socialClient,let uid=model.account?.id else{return}
            let value=Conversation(uid:uid,peer:peer,store:model.store,client:client)
            conversation=value
            await value.refresh()
            await value.refreshBlend()
            // The private Realtime inbox wakes the visible conversation; REST
            // reconciliation catches missed broadcasts and slow connections.
            async let realtime:Void = value.realtimeLoop()
            async let reconcile:Void = value.reconciliationLoop()
            _ = await (realtime,reconcile)
        }
    }
}

@MainActor
private struct ConversationView:View {
    @ObservedObject var conversation:Conversation
    var accent:Color
    @State private var following=true
    @State private var showDiscard=false
    var body:some View {
        VStack(spacing:10) {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing:10) {
                        if conversation.cursor != nil && conversation.rows.count<240 {
                            Button("Cargar mensajes anteriores") {
                                let first=conversation.rows.first?.key
                                Task { await conversation.refresh(older:true);if let first{reader.scrollTo(first,anchor:.top)} }
                            }.disabled(conversation.loading)
                        }
                        if conversation.rows.isEmpty {
                            Text("Comienza la conversación").font(.callout).foregroundStyle(.secondary).padding(30)
                        }
                        ForEach(conversation.rows,id:\.key) { row in
                            let mine=row.from==conversation.uid
                            HStack {
                                if mine {Spacer(minLength:75)}
                                VStack(alignment:.leading,spacing:5) {
                                    if !row.text.isEmpty{Text(row.text).textSelection(.enabled)}
                                    if !row.ref.isEmpty{Text(row.ref).font(.caption.monospaced()).textSelection(.enabled)}
                                    Text(Date(timeIntervalSince1970:Double(row.ts)/1000),style:.time).font(.caption2).foregroundStyle(mine ? .white.opacity(0.8) : .secondary)
                                }.padding(11).background(mine ? accent : Color.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:16)).foregroundStyle(mine ? .white : .primary)
                                if !mine {Spacer(minLength:75)}
                            }.id(row.key)
                        }
                        Color.clear.frame(height:1).id("bottom").onAppear{following=true}.onDisappear{following=false}
                    }.padding(.vertical,8)
                }.defaultScrollAnchor(.bottom)
                    .onChange(of:conversation.rows.last?.key){_,_ in if following { withAnimation(.easeOut(duration:0.18)){reader.scrollTo("bottom",anchor:.bottom)} }}
                if !following {
                    HStack{Spacer();Button("Ir al final"){withAnimation{reader.scrollTo("bottom",anchor:.bottom)}}}
                }
            }
            if let error=conversation.error {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("Descartar intento"){showDiscard=true}.font(.caption)
                }
            }
            HStack(alignment:.bottom,spacing:9) {
                TextField("Mensaje",text:$conversation.text,axis:.vertical).lineLimit(1...4).textFieldStyle(.plain).padding(11).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:18))
                if conversation.sending{ProgressView().controlSize(.small).frame(width:35,height:35)}
                else {IconButton(symbol:"arrow.up.circle.fill",label:"Enviar",color:accent,size:29){Task{await conversation.send()}}.disabled(conversation.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || conversation.text.utf8.count>600)}
            }
            if conversation.text.utf8.count>600{Text("Máximo 600 bytes.").font(.caption).foregroundStyle(.red)}
        }.confirmationDialog("¿Descartar este intento?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Descartar",role:.destructive){conversation.discardPending()}
        } message:{Text("Si el mensaje ya llegó al servidor, no se eliminará de la conversación.")}
    }
}
