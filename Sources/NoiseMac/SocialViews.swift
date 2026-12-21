import SwiftUI
import AppKit
import NoiseCore

@MainActor
struct Avatar: View {
    let model:AppModel
    var person:SocialPerson
    var size:CGFloat=43
    var body:some View{
        ShareAvatar(model:model,name:person.name,reference:person.avatar,size:size)
    }
}
@MainActor
struct FriendsPage:View{
    @ObservedObject var model:AppModel
    @State private var code=""
    @State private var selected:SocialPerson?
    @State private var confirmRemove=false
    @State private var confirmRotate=false
    @State private var editing=false
    @State private var error:String?
    var body:some View{
        VStack(alignment:.leading,spacing:20){
            HStack{
                Text("Amigos").font(.system(size:31,weight:.bold))
                Spacer()
                if model.socialBusy{ProgressView().controlSize(.small)}
                IconButton(symbol:"arrow.clockwise",label:"Actualizar"){Task{await model.refreshSocialDirectory(force:true)}}.disabled(model.socialBusy || model.offlinePrefs.offlineOnly)
            }
            if let directory=model.socialDirectory{
                HStack(alignment:.center,spacing:14){
                    Button{model.navigate(.person(directory.profile.id))}label:{Avatar(model:model,person:directory.profile,size:58)}.buttonStyle(.plain)
                    VStack(alignment:.leading,spacing:5){
                        Button{model.navigate(.person(directory.profile.id))}label:{Text(directory.profile.name).font(.title2.bold())}.buttonStyle(.plain)
                        Text(directory.code).font(.system(.callout,design:.monospaced)).textSelection(.enabled).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button{NSPasteboard.general.clearContents();NSPasteboard.general.setString(directory.code,forType:.string)}label:{Label("Copiar código",systemImage:"doc.on.doc")}.disabled(directory.code.isEmpty)
                    Menu{
                        Button("Editar perfil"){editing=true}
                        Button("Generar nuevo código",role:.destructive){confirmRotate=true}
                    }label:{Image(systemName:"ellipsis.circle").font(.title2)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .disabled(model.offlinePrefs.offlineOnly || model.socialBusy)
                }.padding(18).background(model.color.opacity(0.09),in:RoundedRectangle(cornerRadius:16))
                HStack{
                    TextField("Código de amigo",text:$code).textFieldStyle(.roundedBorder)
                    Button("Añadir amigo"){Task{do{try await model.addSocialFriend(code);code="";error=nil}catch{self.error=error.localizedDescription}}}.buttonStyle(.borderedProminent)
                        .disabled(model.socialBusy || model.offlinePrefs.offlineOnly || FriendCode.normalize(code)==nil)
                }
                SectionTitle(title:"Tus amigos")
                if directory.friends.isEmpty{EmptyMessage(icon:"person.2",title:"Aún no tienes amigos",detail:"Usa su código de Nøise para añadirlos.")}
                ForEach(directory.friends){friend in
                    HStack(spacing:12){
                        Button{model.navigate(.person(friend.id))}label:{Avatar(model:model,person:friend)}.buttonStyle(.plain)
                        Button{model.navigate(.person(friend.id))}label:{Text(friend.name).font(.headline).lineLimit(1)}.buttonStyle(.plain)
                        Spacer()
                        IconButton(symbol:"bubble.left.and.bubble.right",label:"Conversar",color:model.color){model.navigate(.chat(friend.id,friend.name))}
                        Menu{Button("Quitar amistad",role:.destructive){selected=friend;confirmRemove=true}}label:{Image(systemName:"ellipsis")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .disabled(model.socialBusy || model.offlinePrefs.offlineOnly)
                    }.padding(10).background(.secondary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
                }
            }else if !model.socialBusy{EmptyMessage(icon:"person.2",title:"Nøise Social",detail:"No se pudo cargar el directorio de amistades.")}
            if let error=error ?? model.socialError{Text(error).font(.callout).foregroundStyle(.red)}
        }.task(id:model.account?.id){await model.refreshSocialDirectory()}
        .sheet(isPresented:$editing){if let person=model.socialDirectory?.profile{SocialProfileEditor(model:model,person:person)}}
        .confirmationDialog("Quitar amistad",isPresented:$confirmRemove,titleVisibility:.visible){
            Button("Eliminar amistad",role:.destructive){
                if let friend=selected{Task{do{try await model.removeSocialFriend(friend.id);error=nil}catch{self.error=error.localizedDescription}}}
            }
        }message:{Text("Se eliminará la amistad para ambos usuarios.")}
        .confirmationDialog("¿Generar un código de amigo nuevo?",isPresented:$confirmRotate,titleVisibility:.visible){
            Button("Generar código",role:.destructive){Task{do{try await model.rotateSocialCode();error=nil}catch{self.error=error.localizedDescription}}}
        }message:{Text("El código anterior dejará de funcionar.")}
    }
}

@MainActor
final class Conversation: ObservableObject {
    @Published var rows: [ChatMessage] = []
    @Published var text = ""
    @Published var attachment=""
    @Published var offline=false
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
        text=pending?.text ?? "";attachment=pending?.ref ?? ""
    }
    func refresh(older:Bool=false) async {
        guard !offline,!loading, !older || (cursor != nil && rows.count<240) else{return}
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
                if text==pending.text{text=""};if attachment==pending.ref{attachment=""}
            }
        } catch { if !Task.isCancelled { self.error=error.localizedDescription } }
    }
    func refreshBlend() async {
        guard !offline,!blendLoading else{return}
        blendLoading=true;defer{blendLoading=false}
        do {
            let state=try await client.blend(peer:peer,action:.status,expectedUID:uid)
            try Task.checkCancellation()
            blendState=state;blendError=nil
        }catch{if !Task.isCancelled{blendError=error.localizedDescription}}
    }
    func changeBlend(_ action:BlendAction,catalog:[Track],favorites:[String]) async {
        guard !offline,!blendLoading else{return}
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
                if text==pending.text{text=""};if attachment==pending.ref{attachment=""}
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
        guard !offline,!sending else{return}
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        let ref=attachment
        guard !value.isEmpty || !ref.isEmpty,value.utf8.count<=600,ref.isEmpty || ChatReference(ref) != nil else{return}
        sending=true;defer{sending=false}
        do {
            let current:PendingChat
            if let pending,pending.text==value,pending.ref==ref {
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
                current=try PendingChat(text:value,ref:ref)
            }
            pending=current
            try store.write(current,name:pendingName)
            let message=try await client.sendChat(peer:peer,pending:current,expectedUID:uid)
            try Task.checkCancellation()
            rows=ChatMessage.merge(rows,[message]);try store.write(rows,name:cacheName)
            pending=nil;try store.write(Optional<PendingChat>.none,name:pendingName)
            // Preserve a draft that changed while sending.
            if text.trimmingCharacters(in:.whitespacesAndNewlines)==value{text=""};if attachment==ref{attachment=""}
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
                    if let conversation {Text(model.offlinePrefs.offlineOnly ? "Sin conexión · historial local":conversation.connected ? "En tiempo real" : "Reconectando · historial disponible").font(.caption).foregroundStyle(.secondary)}
                }
                Spacer()
                if let conversation {
                    BlendHeaderButton(conversation:conversation){showingBlend=true}.disabled(model.offlinePrefs.offlineOnly)
                    IconButton(symbol:"arrow.clockwise",label:"Actualizar conversación") {Task{await conversation.refresh()}}.disabled(model.offlinePrefs.offlineOnly)
                }
            }.padding(.vertical,9)
            Divider()
            if let conversation {
                ConversationView(model:model,conversation:conversation,accent:model.color,openBlend:{showingBlend=true})
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { ProgressView("Abriendo conversación…").frame(maxWidth:.infinity,maxHeight:.infinity) }
        }.sheet(isPresented:$showingBlend) {
            if let conversation { BlendPanel(model:model,conversation:conversation,peerName:name) }
        }.task(id:(model.account?.id ?? "")+peer+String(model.offlinePrefs.offlineOnly)) {
            guard let client=model.socialClient,let uid=model.account?.id else{return}
            let value:Conversation
            if let current=conversation,current.peer==peer,current.uid==uid{value=current}
            else{value=Conversation(uid:uid,peer:peer,store:model.store,client:client)}
            value.offline=model.offlinePrefs.offlineOnly
            conversation=value
            if value.offline{value.connected=false;showingBlend=false;return}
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
    @ObservedObject var model:AppModel
    @State private var picking=false
    @ObservedObject var conversation:Conversation
    var accent:Color
    let openBlend:()->Void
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
                                    if row.text.hasPrefix("Invitación de Nøise Blend · "),UUID(uuidString:String(row.text.suffix(36))) != nil{
                                        Button(action:openBlend){Label("Ver invitación de Blend",systemImage:"circle.grid.2x1")}.buttonStyle(.plain).disabled(conversation.offline)
                                    }else if !row.text.isEmpty{Text(row.text).textSelection(.enabled)}
                                    if let ref=ChatReference(row.ref){ChatAttachment(model:model,reference:ref)}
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
            if let ref=ChatReference(conversation.attachment){
                HStack{ChatAttachment(model:model,reference:ref);Spacer();Button("Quitar"){conversation.attachment=""}}
            }
            HStack(alignment:.bottom,spacing:9) {
                IconButton(symbol:"paperclip",label:"Adjuntar música o perfil"){picking=true}.disabled(conversation.offline || conversation.sending)
                TextField("Mensaje",text:$conversation.text,axis:.vertical).lineLimit(1...4).textFieldStyle(.plain).padding(11).background(.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:18))
                if conversation.sending{ProgressView().controlSize(.small).frame(width:35,height:35)}
                else {IconButton(symbol:"arrow.up.circle.fill",label:"Enviar",color:accent,size:29){Task{await conversation.send()}}.disabled(conversation.offline || (conversation.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && conversation.attachment.isEmpty) || conversation.text.utf8.count>600)}
            }
            if conversation.text.utf8.count>600{Text("Máximo 600 bytes.").font(.caption).foregroundStyle(.red)}
        }.sheet(isPresented:$picking){ChatAttachmentPicker(model:model,conversation:conversation)}.confirmationDialog("¿Descartar este intento?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Descartar",role:.destructive){conversation.discardPending()}
        } message:{Text("Si el mensaje ya llegó al servidor, no se eliminará de la conversación.")}
    }
}
