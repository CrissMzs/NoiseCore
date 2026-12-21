import SwiftUI
import UserNotifications
import NoiseCore

enum MacAlert:String,CaseIterable {
    case messages="Mensajes",likes="Me gusta",downloads="Descargas",system="Sistema",approvals="Aprobaciones"
}

@MainActor
final class MacInbox:NSObject,ObservableObject,UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping (UNNotificationPresentationOptions)->Void) {
        completionHandler([.banner,.sound])
    }
    @Published private(set) var disabled = Set<String>()
    @Published private(set) var enabled = false
    @Published private(set) var status = ""
    private weak var model:AppModel?
    private weak var openChat:Conversation?
    private var socket:Task<Void,Never>?
    private var link=UUID()
    private var live=false
    func configure(_ model:AppModel) {
        stop()
        self.model=model
        disabled=(try? model.store.read(Set<String>.self,name:"alerts-disabled")) ?? []
        enabled=(try? model.store.read(Bool.self,name:"alerts-enabled")) ?? false
        if enabled,Bundle.main.bundleURL.pathExtension=="app" { UNUserNotificationCenter.current().delegate=self }
        model.unreadChats=(try? model.store.read([String:String].self,name:"unread-chats")) ?? [:]
        status=""
    }
    func start() {
        guard socket==nil, let model, let client=model.socialClient, let uid=model.account?.id,!model.isOffline else { return }
        let epoch=link
        socket=Task { [weak self] in
            var delay=1
            while !Task.isCancelled {
                do {
                    try await client.listenInbox { [weak self] event in
                        await self?.receive(event,epoch:epoch,uid:uid)
                    }
                } catch {}
                guard let self,self.link==epoch,!Task.isCancelled else { return }
                if self.live { delay=1 }
                self.live=false
                self.openChat?.connected=false
                do { try await Task.sleep(for:.seconds(delay)) } catch { return }
                delay=min(60,delay*2)
            }
        }
    }
    func stop() {
        link=UUID()
        socket?.cancel();socket=nil
        live=false;openChat?.connected=false;openChat=nil
    }
    func show(_ chat:Conversation) {
        guard let model,chat.uid==model.account?.id else { return }
        openChat=chat
        chat.connected=live
        if model.unreadChats.removeValue(forKey:chat.peer) != nil {
            try? model.store.write(model.unreadChats,name:"unread-chats")
        }
    }
    private func receive(_ event:InboxEvent,epoch:UUID,uid:String) async {
        guard epoch==link,let model,model.account?.id==uid,!model.isOffline else { return }
        if case .connected=event { live=true }
        if case .signal(let name,let data)=event {
            if name=="karaoke" { model.karaokeRelay.wake() } else if name=="catalog-approved" {
                let ids=Array((data["ids"].array ?? []).prefix(100).compactMap(\.string))
                model.receiveCatalogApproval(ids)
            } else if name=="permissions-changed" {
                model.refreshApprovals();model.importer.check()
            }
        }
        if let chat=openChat,case .chat(let peer,_)=model.route,chat.peer==peer,chat.uid==uid {
            await chat.event(event)
            if case .message(let data)=event,data["from"].string==peer { return }
        }
        guard epoch==link,case .message(let data)=event,
              let peer=data["from"].string,peer != uid,UUID(uuidString:peer) != nil,
              let message=ChatMessage(json:data,uid:uid,peer:peer),message.to==uid else { return }
        let name="chat-"+OfflineStore.digest(peer)
        let cache=(try? model.store.read([ChatMessage].self,name:name)) ?? []
        guard !cache.contains(where:{$0.key==message.key}) else { return }
        try? model.store.write(ChatMessage.merge(cache,[message]),name:name)
        guard let friend=model.socialDirectory?.friends.first(where:{$0.id==peer}) else { return }
        model.unreadChats[peer]=friend.name
        try? model.store.write(model.unreadChats,name:"unread-chats")
        notify(.messages,friend.name+" te envió un mensaje.",id:message.key)
    }
    func set(_ value:Bool) async {
        guard let model else { return }
        let disk=model.store
        do {
            var granted=false
            if value {
                guard Bundle.main.bundleURL.pathExtension=="app" else { status="Abre la app empaquetada para activar avisos.";return }
                UNUserNotificationCenter.current().delegate=self
                granted=try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
            }
            guard model.store.root==disk.root else { return }
            try disk.write(granted,name:"alerts-enabled")
            enabled=granted
            status=value && !granted ? "Activa los avisos de Nøise en Ajustes del Sistema." : ""
        } catch { status=error.localizedDescription }
    }
    func change(_ alert:MacAlert,_ value:Bool) {
        if value { disabled.remove(alert.rawValue) } else { disabled.insert(alert.rawValue) }
        try? model?.store.write(disabled,name:"alerts-disabled")
    }
    func notify(_ alert:MacAlert,_ text:String,id:String=UUID().uuidString,test:Bool=false) {
        guard enabled,!disabled.contains(alert.rawValue),Bundle.main.bundleURL.pathExtension=="app" else { return }
        if !test,NSApp.isActive { model?.notification=text;return }
        let content=UNMutableNotificationContent()
        content.title="Nøise · "+alert.rawValue
        content.body=text
        content.sound = .default
        let request=UNNotificationRequest(identifier:OfflineStore.digest(id),content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}

@MainActor
struct MacAlertsView:View {
    @ObservedObject var inbox:MacInbox
    var owner:Bool
    var body:some View {
        DisclosureGroup("Notificaciones de macOS") {
            VStack(alignment:.leading,spacing:9) {
                Toggle("Permitir avisos",isOn:Binding(get:{inbox.enabled},set:{ value in Task { await inbox.set(value) } }))
                if inbox.enabled {
                    ForEach(MacAlert.allCases.filter { $0 != .approvals || owner },id:\.self) { alert in
                        Toggle(alert.rawValue,isOn:Binding(get:{!inbox.disabled.contains(alert.rawValue)},set:{inbox.change(alert,$0)}))
                    }
                    Button("Probar aviso") { inbox.notify(.system,"Los avisos están activados.",test:true) }
                        .disabled(inbox.disabled.contains(MacAlert.system.rawValue))
                }
                if !inbox.status.isEmpty { Text(inbox.status).font(.caption) }
            }.padding(.vertical,8)
        }
    }
}
