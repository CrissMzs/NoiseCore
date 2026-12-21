import SwiftUI
import AppKit
import NoiseCore

private struct TelegramWork:Codable,Identifiable,Equatable {
    let id:UUID
    let link:String
    var after:Int64?
    var sent=false
    var autoImport:Bool?
    var expected:Int?
    var finished:Bool?
    init(_ link:String) {id=UUID();self.link=link}
}
struct TelegramSearchResult:Identifiable,Equatable {
    let id:String
    let title:String
    let detail:String
    let queryID:String
}
private struct TelegramQueueState:Codable {
    var chat:Int64?
    var frontier:Int64?
    var jobs:[TelegramWork]=[]
    var staged:Set<Int64>=[]
    var pressed:Set<String>=[]
}

@MainActor
final class TelegramStoreCoordinator:ObservableObject {
    @Published private(set) var configured=false
    @Published private(set) var authorization=""
    @Published private(set) var ready=false
    @Published private(set) var busy=false
    @Published private(set) var status=""
    @Published private(set) var audio:[TelegramAudio]=[]
    @Published private(set) var callbacks:[TelegramCallback]=[]
    @Published private(set) var messages:[String]=[]
    @Published private(set) var links:[String]=[]
    @Published private(set) var active=false
    @Published private(set) var staged=Set<Int64>()
    @Published private(set) var progress:Double?
    @Published private(set) var fileTitle=""
    @Published private(set) var found:[TelegramSearchResult]=[]
    @Published private(set) var moreResults=false
    @Published var authorizedAutoImport=false
    private var botID:Int64?
    private var queryText=""
    private var queryOffset=""
    private weak var model:AppModel?
    private var disk:OfflineStore?
    private var vault:TelegramVault?
    private var credentials:TelegramCredentials?
    private var state=TelegramQueueState()
    private var epoch=UUID()
    private var session:UUID?
    private var connection:Task<Void,Never>?
    private var operation:Task<Void,Never>?
    private var closeTask:Task<Void,Never>?
    private var loop:Task<Void,Never>?
    private let api=TelegramClient.shared
    private var chat:Int64?
    var owner:Bool {
        guard let model,let id=model.account?.id else{return false}
        return id.lowercased()==model.config?.ownerId.lowercased()
    }
    func configure(_ model:AppModel) {
        suspend()
        self.model=model;disk=model.store
        vault=TelegramVault(scope:model.store.root.lastPathComponent)
        credentials=owner ? (try? vault?.read()) : nil
        configured=credentials != nil
        state=owner ? ((try? model.store.read(TelegramQueueState.self,name:"telegram-queue")) ?? TelegramQueueState()):TelegramQueueState()
        authorizedAutoImport=owner && ((try? model.store.read(Bool.self,name:"telegram-auto-prepare")) ?? false)
        audio=[];messages=[];callbacks=[];status="";publishState()
        if configured, !state.jobs.isEmpty,!model.isOffline {connect()}
    }
    func setAuto(_ value:Bool) {
        authorizedAutoImport=value
        try? disk?.write(value,name:"telegram-auto-prepare")
    }
    func suspend() {
        epoch=UUID();connection?.cancel();connection=nil;operation?.cancel();operation=nil;loop?.cancel();loop=nil
        if let key=session {
            let api=self.api,previous=closeTask
            closeTask=Task { _ = await previous?.value;try? await api.close(key) }
        }
        session=nil;chat=nil;botID=nil;ready=false;busy=false;authorization="";progress=nil;fileTitle="";found=[];moreResults=false;queryText="";queryOffset=""
    }
    func reconnectIfNeeded() {if owner,configured,!state.jobs.isEmpty,!ready {connect()}}
    func setCredentials(id:String,hash:String) {
        guard owner,let vault,let apiID=Int32(id.trimmingCharacters(in:.whitespacesAndNewlines)),!busy else{return}
        do {
            let value=try TelegramCredentials.create(apiID:apiID,apiHash:hash.trimmingCharacters(in:.whitespacesAndNewlines))
            guard credentials==nil else {status="Desvincula la sesión anterior antes de cambiar las credenciales.";return}
            try vault.save(value);credentials=value;configured=true;connect()
        }catch{status=error.localizedDescription}
    }
    func connect() {
        guard configured,owner,model?.isOffline==false,session==nil,connection==nil,let credentials,let disk else{return}
        busy=true;status="Conectando a Telegram…"
        let generation=epoch
        connection=Task { [weak self] in
            guard let self else{return}
            defer{if generation==epoch{connection=nil;busy=false}}
            _ = await closeTask?.value
            guard generation==epoch,!Task.isCancelled else{return}
            do{
                let key=try await api.begin()
                guard generation==epoch,!Task.isCancelled else{try? await api.close(key);return}
                session=key
                let initial=try await api.authorization(key)
                guard generation==epoch else{return}
                if initial["@type"].string=="authorizationStateWaitTdlibParameters" {
                    try await api.initialize(key,credentials:credentials,directory:disk.root.appendingPathComponent("telegram"))
                }
                for _ in 0..<12 {
                    await updateAuthorization(generation,key)
                    guard generation==epoch else{return}
                    if authorization != "authorizationStateWaitTdlibParameters",!authorization.isEmpty {break}
                    try await Task.sleep(for:.milliseconds(250))
                }
            }catch{
                if generation==epoch {status=error.localizedDescription;let key=session;session=nil;if let key{try? await api.close(key)}}
            }
        }
    }
    private func updateAuthorization(_ generation:UUID,_ key:UUID)async {
        do {
            let result=try await api.authorization(key)
            guard generation==epoch else{return}
            authorization=result["@type"].string ?? ""
            switch authorization {
            case "authorizationStateReady":
                if chat==nil {try await openChat(generation,key)}
            case "authorizationStateWaitPhoneNumber":status="Introduce el número de tu cuenta de Telegram con código de país."
            case "authorizationStateWaitCode":status="Escribe el código que recibiste en Telegram."
            case "authorizationStateWaitPassword":status="Introduce tu contraseña de verificación en dos pasos."
            case "authorizationStateWaitEmailAddress":status="Telegram requiere una dirección de correo."
            case "authorizationStateWaitEmailCode":status="Introduce el código enviado por correo."
            case "authorizationStateWaitRegistration":status="Necesitas una cuenta de Telegram ya registrada."
            case "authorizationStateClosed":session=nil;ready=false;status="Conexión cerrada."
            default:status="Esperando autorización de Telegram."
            }
        }catch {if generation==epoch {status=error.localizedDescription}}
    }
    func submitAuthorization(_ value:String) {
        guard owner,let key=session,!busy,model?.isOffline==false,!value.isEmpty else{return}
        let generation=epoch,method:String,body:[String:JSONValue]
        switch authorization {
        case "authorizationStateWaitPhoneNumber":
            method="setAuthenticationPhoneNumber";body=["phone_number":.string(value)]
        case "authorizationStateWaitCode":
            method="checkAuthenticationCode";body=["code":.string(value)]
        case "authorizationStateWaitPassword":
            method="checkAuthenticationPassword";body=["password":.string(value)]
        case "authorizationStateWaitEmailAddress":
            method="setAuthenticationEmailAddress";body=["email_address":.string(value)]
        case "authorizationStateWaitEmailCode":
            method="checkAuthenticationEmailCode";body=["code":.object(["@type":.string("emailAddressAuthenticationCode"),"code":.string(value)])]
        default:return
        }
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do {
                _ = try await api.request(key,method,body)
                guard generation==epoch else{return}
                // State transitions may arrive immediately after the query response.
                for _ in 0..<12 {
                    let former=authorization
                    await updateAuthorization(generation,key)
                    if generation != epoch || authorization != former || ready {break}
                    try await Task.sleep(for:.milliseconds(250))
                }
            }catch {if generation==epoch{status=error.localizedDescription}}
        }
    }
    private func openChat(_ generation:UUID,_ key:UUID)async throws {
        let result=try await api.request(key,"searchPublicChat",["username":.string("DeezLoadApp")])
        guard let id=TelegramValue.integer(result["id"]),result["type"]["@type"].string=="chatTypePrivate",
              let userID=TelegramValue.integer(result["type"]["user_id"]) else{throw NoiseError.invalidResponse}
        let user=try await api.request(key,"getUser",["user_id":.number(Double(userID))])
        guard user["type"]["@type"].string=="userTypeBot",generation==epoch else{throw NoiseError.invalidResponse}
        let newest=try await history(key,id,from:0,limit:1)
        guard generation==epoch else{return}
        let latest=newest.compactMap{TelegramValue.integer($0["id"])}.max() ?? 0
        if state.chat != id || state.frontier==nil {
            state.chat=id;state.frontier=latest
            state.jobs=state.jobs.filter{$0.after==nil}
            state.staged=[];state.pressed=[]
            save()
        }
        chat=id;botID=userID;ready=true;status="Telegram conectado."
        publishState()
        startLoop()
    }
    private func history(_ key:UUID,_ chat:Int64,from:Int64,limit:Int=100)async throws->[JSONValue] {
        let value=try await api.request(key,"getChatHistory",["chat_id":.number(Double(chat)),"from_message_id":.number(Double(from)),"offset":.number(0),"limit":.number(Double(limit)),"only_local":.bool(false)])
        guard let rows=value["messages"].array else{throw NoiseError.invalidResponse}
        return rows
    }
    private func save(){do{try disk?.write(state,name:"telegram-queue")}catch{status=error.localizedDescription};publishState()}
    private func publishState(){links=state.jobs.map(\.link);active=state.jobs.first?.after != nil;staged=state.staged}
    func enqueue(_ raw:String) { _ = enqueueLinks([raw]) }
    @discardableResult func enqueueLinks(_ raw:[String])->Set<String> {
        guard owner else{return []}
        var accepted=Set<String>()
        var known=Set(state.jobs.map(\.link))
        for value in raw {
            guard let link=TelegramValue.link(value) else{continue}
            if known.contains(link){accepted.insert(link);continue}
            guard state.jobs.count<100 else{continue}
            state.jobs.append(TelegramWork(link));known.insert(link);accepted.insert(link)
        }
        if accepted.isEmpty{status="No se agregó ningún enlace. Comprueba la cola y los enlaces."}
        else{save()}
        if !ready,configured,model?.isOffline==false {connect()}
        return accepted
    }
    func removeQueued(_ index:Int) {
        guard state.jobs.indices.contains(index),state.jobs[index].after==nil else{return}
        state.jobs.remove(at:index);save()
    }
    func sendNext() {
        guard owner,ready,!busy,model?.isOffline==false,let key=session,let chat,let job=state.jobs.first,job.after==nil else{return}
        let generation=epoch
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                let newest=try await history(key,chat,from:0,limit:1)
                guard generation==epoch,state.jobs.first?.id==job.id else{return}
                let after=newest.compactMap{TelegramValue.integer($0["id"])}.max() ?? 0
                state.jobs[0].after=after;state.jobs[0].autoImport=authorizedAutoImport;state.frontier=after
                state.staged=[];state.pressed=[];audio=[];callbacks=[];messages=[];save()
                let text:JSONValue = .object(["@type":.string("formattedText"),"text":.string(job.link),"entities":.array([])])
                _ = try await api.request(key,"sendMessage",["chat_id":.number(Double(chat)),"input_message_content":.object(["@type":.string("inputMessageText"),"text":text,"clear_draft":.bool(false)])])
                guard generation==epoch,state.jobs.first?.id==job.id else{return}
                state.jobs[0].sent=true;save();status="Solicitud enviada. Se recuperarán las respuestas."
            }catch{if generation==epoch{status=error.localizedDescription+" No se reenviará automáticamente una solicitud no confirmada."}}
        }
    }
    func search(_ raw:String,more:Bool=false) {
        let term=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard owner,ready,!busy,model?.isOffline==false,let key=session,let chat,let botID,
              !term.isEmpty,term.count<=256,!more || (term==queryText && !queryOffset.isEmpty) else{return}
        let generation=epoch,offset=more ? queryOffset:""
        if !more {found=[];moreResults=false;queryText=term;queryOffset=""}
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do {
                let response=try await api.request(key,"getInlineQueryResults",["chat_id":.number(Double(chat)),"bot_user_id":.number(Double(botID)),"query":.string(term),"offset":.string(offset)])
                guard generation==epoch,!Task.isCancelled else{return}
                guard let queryID=response["inline_query_id"].string ?? TelegramValue.integer(response["inline_query_id"]).map({String($0)}),
                      let rows=response["results"].array else{throw NoiseError.invalidResponse}
                let values=rows.compactMap { row -> TelegramSearchResult? in
                    guard let id=row["id"].string,!id.isEmpty else{return nil}
                    let title=row["title"].string ?? row["audio"]["title"].string ?? row["document"]["file_name"].string ?? ""
                    guard !title.isEmpty else{return nil}
                    let detail=row["description"].string ?? row["audio"]["performer"].string ?? ""
                    return TelegramSearchResult(id:queryID+"|"+id,title:String(title.prefix(200)),detail:String(detail.prefix(250)),queryID:queryID)
                }
                var ids=Set(found.map(\.id))
                found=Array((found+values.filter{ids.insert($0.id).inserted}).prefix(100))
                queryOffset=response["next_offset"].string ?? ""
                moreResults = !queryOffset.isEmpty && queryOffset != offset && found.count<100
                status=found.isEmpty ? "No hay resultados del bot.":"\(found.count) resultados de Telegram."
            }catch{if generation==epoch{status=error.localizedDescription}}
        }
    }
    func selectResult(_ item:TelegramSearchResult) {
        guard owner,ready,!busy,state.jobs.isEmpty,found.contains(item),model?.isOffline==false,let key=session,let chat else{return}
        let generation=epoch
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                let latest=try await history(key,chat,from:0,limit:1)
                guard generation==epoch,state.jobs.isEmpty,!Task.isCancelled else{return}
                let after=latest.compactMap{TelegramValue.integer($0["id"])}.max() ?? 0
                var job=TelegramWork("Telegram · "+item.title);job.after=after;job.expected=1;job.autoImport=authorizedAutoImport
                state.jobs.append(job);state.frontier=after;state.staged=[];state.pressed=[]
                audio=[];callbacks=[];messages=[];save()
                let resultID=String(item.id.dropFirst(item.queryID.count+1))
                _ = try await api.request(key,"sendInlineQueryResultMessage",["chat_id":.number(Double(chat)),"query_id":.string(item.queryID),"result_id":.string(resultID),"hide_via_bot":.bool(false)])
                guard generation==epoch,state.jobs.first?.id==job.id else{return}
                state.jobs[0].sent=true;save();found=[];moreResults=false;status="Resultado enviado. Esperando el audio."
            }catch{if generation==epoch{status=error.localizedDescription+" La solicitud no se reenviará automáticamente."}}
        }
    }
    func finishCurrent() {
        guard !busy,state.jobs.first?.after != nil else{return}
        let ids=Set(audio.map(\.fileID)),key=session
        state.jobs.removeFirst();state.frontier=nil;state.staged=[];state.pressed=[]
        audio=[];callbacks=[];messages=[];save()
        if let key {Task {for id in ids{_ = try? await api.request(key,"deleteFile",["file_id":.number(Double(id))])}}}
    }
    private func startLoop(){
        guard loop==nil else{return}
        let generation=epoch
        loop=Task { [weak self] in
            while !Task.isCancelled {
                guard let self,self.epoch==generation,self.ready,self.model?.isOffline==false else{return}
                if !self.busy,self.active {
                    await self.refresh()
                    if !self.busy,self.state.jobs.first?.autoImport==true,self.model?.importer.permission==true {
                        if let button=self.callbacks.first(where:{$0.label.folded.contains("get all")}){self.press(button)}
                        else if self.audio.contains(where:{!self.state.staged.contains($0.id)}){self.prepare(self.audio)}
                    }
                }
                do{try await Task.sleep(for:.seconds(self.active ? 5:15))}catch{return}
            }
        }
    }
    func refresh()async {
        guard !busy,ready,let key=session,let chat,let floor=state.jobs.first?.after,model?.isOffline==false else{return}
        let generation=epoch
        busy=true;defer{if generation==epoch{busy=false}}
        do {
            var rows:[JSONValue]=[],cursor:Int64=0
            for _ in 0..<12 {
                let page=try await history(key,chat,from:cursor)
                let ids=page.compactMap{TelegramValue.integer($0["id"])}
                rows+=page.filter{(TelegramValue.integer($0["id"]) ?? 0)>floor}
                guard let oldest=ids.min(),oldest>floor,oldest != cursor,!page.isEmpty else{break}
                cursor=oldest
            }
            guard generation==epoch,!Task.isCancelled else{return}
            var seen=Set<Int64>()
            let valid=rows.filter{row in guard let id=TelegramValue.integer(row["id"]),row["is_outgoing"].bool != true else{return false};return seen.insert(id).inserted}
            audio=valid.compactMap(TelegramAudio.init).sorted{$0.id<$1.id}
            callbacks=valid.flatMap(TelegramCallback.from).filter{!state.pressed.contains($0.id)}
            let texts=valid.compactMap{$0["content"]["text"]["text"].string}
            messages=Array(texts.reversed().map{String($0.prefix(500))}.suffix(12))
            if !state.jobs.isEmpty {
                let previous=state.jobs[0]
                for text in texts {
                    if let range=text.range(of:"(?i)total\\s+(?:tracks|songs)\\s*:\\s*[1-9][0-9]{0,5}",options:.regularExpression),
                       let count=Int(text[range].filter(\.isNumber)),count>0 {state.jobs[0].expected=max(state.jobs[0].expected ?? 0,count)}
                    if text.trimmingCharacters(in:.whitespacesAndNewlines).range(of:"(?i)^(finished|completed|done)[.!]?$",options:.regularExpression) != nil{state.jobs[0].finished=true}
                }
                if state.jobs[0] != previous{save()}
            }
            if !audio.isEmpty {
                let expected=state.jobs.first?.expected.map{"/"+String($0)} ?? ""
                status="\(audio.count)\(expected) audios recibidos · \(state.staged.count) preparados"
            }
        }catch{if generation==epoch{status=error.localizedDescription}}
    }
    func press(_ item:TelegramCallback){
        guard owner,!busy,ready,model?.isOffline==false,let key=session,let chat,callbacks.contains(item) else{return}
        let generation=epoch
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                _ = try await api.request(key,"getCallbackQueryAnswer",["chat_id":.number(Double(chat)),"message_id":.number(Double(item.message)),"payload":.object(["@type":.string("callbackQueryPayloadData"),"data":.string(item.data)])])
                guard generation==epoch else{return}
                state.pressed.insert(item.id);callbacks.removeAll{$0.id==item.id};save()
            }catch{if generation==epoch{status=error.localizedDescription}}
        }
    }
    func prepare(_ values:[TelegramAudio]) {
        guard owner,ready,!busy,let key=session,let model,!model.isOffline,model.importer.permission,let disk else{return}
        let generation=epoch,items=values.filter{!state.staged.contains($0.id)}
        guard !items.isEmpty else{return}
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil;progress=nil;fileTitle=""}}
            for item in items {
                guard generation==epoch,!Task.isCancelled else{return}
                do{
                    if !item.artist.isEmpty,item.duration>0 {
                        let existing=model.catalog.filter{$0.title.folded==item.title.folded &&
                            ($0.artist.folded==item.artist.folded || ($0.artists ?? []).contains(where:{$0.folded==item.artist.folded})) &&
                            abs($0.duration-item.duration)<=2}
                        if existing.count==1 {state.staged.insert(item.id);save();continue}
                    }
                    fileTitle=item.title;progress=0
                    _ = try await api.request(key,"downloadFile",["file_id":.number(Double(item.fileID)),"priority":.number(16),"offset":.number(0),"limit":.number(0),"synchronous":.bool(false)])
                    var path:String?
                    let deadline=Date().addingTimeInterval(900)
                    while Date()<deadline {
                        try Task.checkCancellation()
                        guard generation==epoch,!model.isOffline else{throw NoiseError.changedAccount}
                        let file=try await api.request(key,"getFile",["file_id":.number(Double(item.fileID))])
                        let local=file["local"]
                        let downloaded=local["downloaded_size"].number ?? 0
                        progress=min(1,max(0,downloaded/Double(item.size)))
                        if local["is_downloading_completed"].bool==true {path=local["path"].string;break}
                        try await Task.sleep(for:.milliseconds(550))
                    }
                    guard let path else{throw TelegramFailure(code:408)}
                    let file=URL(fileURLWithPath:path).resolvingSymlinksInPath()
                    let root=disk.root.appendingPathComponent("telegram/files").resolvingSymlinksInPath()
                    guard file.path.hasPrefix(root.path+"/"),generation==epoch else{throw NoiseError.invalidFile}
                    while model.importer.adding {try await Task.sleep(for:.milliseconds(250));guard generation==epoch else{throw NoiseError.changedAccount}}
                    let prior=Set(model.importer.queue.jobs.map(\.id))
                    model.importer.choose([file],pauseBefore:!authorizedAutoImport)
                    while model.importer.adding {try await Task.sleep(for:.milliseconds(250));guard generation==epoch else{throw NoiseError.changedAccount}}
                    let next=Set(model.importer.queue.jobs.map(\.id))
                    guard next != prior else{
                        status="No se agregó "+item.title+" · "+model.importer.status
                        // Do not repeatedly download the same ambiguous duplicate.
                        if !state.jobs.isEmpty {state.jobs[0].autoImport=false;save()}
                        continue
                    }
                    state.staged.insert(item.id);save()
                    _ = try? await api.request(key,"deleteFile",["file_id":.number(Double(item.fileID))])
                    if state.jobs.first?.autoImport==true || authorizedAutoImport {model.importer.pause(false)}
                }catch{
                    if generation==epoch {
                        status=error.localizedDescription
                        if !state.jobs.isEmpty {state.jobs[0].autoImport=false;save()}
                        _ = try? await api.request(key,"cancelDownloadFile",["file_id":.number(Double(item.fileID)),"only_if_pending":.bool(false)])
                    }
                    if Task.isCancelled{return}
                }
            }
        }
    }
    func pause(){operation?.cancel();if !state.jobs.isEmpty{state.jobs[0].autoImport=false;save()};status="Transferencia pausada. Se conservan los archivos y la cola."}
    func unlink(){
        guard !busy,let vault,let disk else{return}
        let generation=epoch,key=session
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                if let key {
                    _ = try await api.request(key,"logOut")
                    try await api.close(key)
                }else if configured {
                    status="Conecta Telegram para cerrar su sesión de forma segura.";return
                }
                guard generation==epoch else{return}
                try vault.remove()
                let root=disk.root.appendingPathComponent("telegram")
                if FileManager.default.fileExists(atPath:root.path){try FileManager.default.removeItem(at:root)}
                credentials=nil;configured=false;session=nil;chat=nil;botID=nil;ready=false;authorization="";loop?.cancel();loop=nil;found=[];moreResults=false
                state.jobs.removeAll{$0.after != nil};state.chat=nil;state.frontier=nil;state.staged=[];state.pressed=[]
                audio=[];callbacks=[];messages=[];save();status="Telegram desvinculado."
            }catch{if generation==epoch{status=error.localizedDescription}}
        }
    }
}

@MainActor
struct TelegramStoreView:View {
    @ObservedObject var model:AppModel
    @ObservedObject var service:TelegramStoreCoordinator
    @State private var apiID=""
    @State private var apiHash=""
    @State private var secret=""
    @State private var link=""
    @State private var query=""
    @State private var authorized=false
    @State private var finish=false
    @State private var unlink=false
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("Telegram").font(.largeTitle.bold())
            if !service.owner {
                EmptyMessage(icon:"lock.shield",title:"Solo el propietario",detail:"La sesión de Telegram es privada de la cuenta administrativa.")
            }else{
                if model.isOffline {Label("Sin conexión · Cola conservada",systemImage:"wifi.slash").foregroundStyle(.secondary)}
                if !service.configured {
                    TextField("API ID",text:$apiID).textFieldStyle(.roundedBorder)
                    SecureField("API hash",text:$apiHash).textFieldStyle(.roundedBorder)
                    Button("Vincular Telegram"){service.setCredentials(id:apiID,hash:apiHash);apiHash=""}.buttonStyle(.borderedProminent).disabled(service.busy || model.isOffline || apiID.isEmpty || apiHash.isEmpty)
                    Text("Puedes utilizar el mismo API ID y API hash de Nøise. Inicia sesión una vez en este Mac.").font(.caption).foregroundStyle(.secondary)
                }else if !service.ready {
                    if service.authorization.isEmpty {Button("Conectar"){service.connect()}.buttonStyle(.borderedProminent).disabled(service.busy || model.isOffline)}
                    if ["authorizationStateWaitPhoneNumber","authorizationStateWaitCode","authorizationStateWaitPassword","authorizationStateWaitEmailAddress","authorizationStateWaitEmailCode"].contains(service.authorization) {
                        SecureField(service.authorization=="authorizationStateWaitPhoneNumber" ? "Número de teléfono":service.authorization=="authorizationStateWaitPassword" ? "Contraseña" : service.authorization=="authorizationStateWaitEmailAddress" ? "Correo":"Código",text:$secret).textFieldStyle(.roundedBorder)
                        Button("Continuar"){service.submitAuthorization(secret);secret=""}.buttonStyle(.borderedProminent).disabled(service.busy || secret.isEmpty || model.isOffline)
                    }
                }else{
                    HStack {
                        Label("DeezLoadApp conectado",systemImage:"checkmark.circle.fill").foregroundStyle(model.color)
                        Spacer()
                        Button("Desvincular",role:.destructive){unlink=true}.disabled(service.busy || model.isOffline)
                    }
                }
                HStack {
                    TextField("Enlace de canción, álbum o playlist",text:$link).textFieldStyle(.roundedBorder).onSubmit{enqueue()}
                    Button("Añadir a cola"){enqueue()}.disabled(TelegramValue.link(link)==nil)
                }
                Toggle("Confirmo que tengo autorización para importar estos audios",isOn:$authorized)
                Toggle("Procesar y subir automáticamente esta solicitud",isOn:Binding(get:{service.authorizedAutoImport},set:{service.setAuto($0)})).disabled(!authorized)
                if service.ready { searchSection }
                if !service.links.isEmpty {
                    SectionTitle(title:"Cola de solicitudes")
                    ForEach(Array(service.links.enumerated()),id:\.offset){i,value in
                        HStack {
                            Text(value).font(.caption).lineLimit(1);Spacer()
                            if i==0,service.active {Text("En curso").font(.caption).foregroundStyle(model.color)}
                            else{IconButton(symbol:"xmark",label:"Quitar"){service.removeQueued(i)}}
                        }
                    }
                    HStack {
                        Button("Enviar siguiente"){service.sendNext()}.buttonStyle(.borderedProminent).disabled(service.active || !service.ready || service.busy || !authorized || model.isOffline)
                        if service.active {Button("Actualizar"){Task{await service.refresh()}}.disabled(service.busy || model.isOffline);Button("Finalizar solicitud"){finish=true}.disabled(service.busy)}
                        if service.busy,service.progress != nil{Button("Pausar transferencia"){service.pause()}}
                    }
                }
                if !service.status.isEmpty {Text(service.status).font(.callout).foregroundStyle(.secondary)}
                if let progress=service.progress {Text(service.fileTitle).lineLimit(1);ProgressView(value:progress).tint(model.color)}
                else if service.busy {ProgressView().controlSize(.small)}
                if !service.messages.isEmpty {DisclosureGroup("Respuestas del bot"){ForEach(Array(service.messages.enumerated()),id:\.offset){_,row in Text(row).font(.callout).textSelection(.enabled).padding(.vertical,3)}}}
                if !service.callbacks.isEmpty{
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:130))]){ForEach(service.callbacks){entry in Button(entry.label){service.press(entry)}.disabled(service.busy || !authorized || model.isOffline)}}
                }
                if !service.audio.isEmpty {
                    HStack {SectionTitle(title:"Audios recibidos");Spacer();Button("Preparar todos"){service.prepare(service.audio)}.buttonStyle(.borderedProminent).disabled(service.busy || !authorized || model.isOffline || !model.importer.permission)}
                    LazyVStack(spacing:6){ForEach(service.audio){item in
                        HStack {
                            Image(systemName:"music.note").foregroundStyle(model.color)
                            VStack(alignment:.leading){Text(item.title).lineLimit(1);Text(item.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount:item.size,countStyle:.file)).font(.caption).foregroundStyle(.secondary)
                            if service.staged.contains(item.id){Image(systemName:"checkmark.circle.fill").foregroundStyle(model.color)}
                            else {Button("Preparar"){service.prepare([item])}.disabled(service.busy || !authorized || model.isOffline || !model.importer.permission)}
                        }.padding(8).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
                    }}
                    Button("Abrir cola de subidas"){model.navigate(.imports)}
                }
            }
        }.confirmationDialog("¿Finalizar esta solicitud?",isPresented:$finish){Button("Finalizar",role:.destructive){service.finishCurrent()}}message:{Text("Confirma que el bot dejó de responder antes de enviar la siguiente solicitud.")}
         .confirmationDialog("¿Desvincular Telegram?",isPresented:$unlink){Button("Cerrar sesión",role:.destructive){service.unlink()}}
    }
    private var searchSection:some View {
        VStack(alignment:.leading,spacing:8) {
                    HStack {
                        TextField("Buscar música en Telegram",text:$query).textFieldStyle(.roundedBorder).onSubmit{service.search(query)}
                        Button("Buscar"){service.search(query)}.disabled(service.busy || model.isOffline || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                    if !service.found.isEmpty {
                        ScrollView {LazyVStack(alignment:.leading,spacing:6) {
                            ForEach(service.found){result in
                                HStack {
                                    VStack(alignment:.leading){Text(result.title).lineLimit(1);Text(result.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                                    Spacer()
                                    Button("Solicitar"){service.selectResult(result)}.disabled(service.busy || !authorized || model.isOffline || !service.links.isEmpty)
                                }.padding(7)
                            }
                        }}.frame(maxHeight:280)
                        if service.moreResults {Button("Más resultados"){service.search(query,more:true)}.disabled(service.busy || model.isOffline)}
                    }
                }
    }
    private func enqueue(){service.enqueue(link);link=""}
}
