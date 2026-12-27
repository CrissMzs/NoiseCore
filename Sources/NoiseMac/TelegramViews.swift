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
    var evidenceSignature:String?
    var evidenceAt:Date?
    var importIDs:Set<String>?
    init(_ link:String) {id=UUID();self.link=link}
}
struct TelegramSearchResult:Identifiable,Equatable {
    let id:String
    let title:String
    let detail:String
    let queryID:String
}
private struct TelegramQueueState:Codable {
    var accountID:Int64?
    var chat:Int64?
    var frontier:Int64?
    var jobs:[TelegramWork]=[]
    var staged:Set<Int64>=[]
    var pressed:Set<String>=[]
    var autoAdvance:Bool?
}

@MainActor
final class TelegramStoreCoordinator:ObservableObject {
    @Published private(set) var configured=false
    @Published private(set) var authorization=""
    @Published private(set) var ready=false
    @Published private(set) var linkedAccount:String?
    @Published private(set) var identityConflict=false
    var canDisconnectLocally:Bool{configured && session==nil && !busy}
    @Published private(set) var busy=false
    @Published private(set) var status=""
    @Published private(set) var audio:[TelegramAudio]=[]
    @Published private(set) var callbacks:[TelegramCallback]=[]
    var prompt:TelegramPromptPresentation{.init(callbacks)}
    @Published private(set) var messages:[String]=[]
    @Published private(set) var links:[String]=[]
    @Published private(set) var active=false
    @Published private(set) var batchActive=false
    private var evidence:TelegramBatchEvidence?
    private var completeHistory=false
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
    private var authorizationMonitor:Task<Void,Never>?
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
        if !state.jobs.isEmpty,state.jobs[0].after != nil {
            state.jobs[0].autoImport=value
        }
        if !value{state.autoAdvance=false}
        save()
        try? disk?.write(value,name:"telegram-auto-prepare")
    }
    func suspend() {
        epoch=UUID();authorizationMonitor?.cancel();authorizationMonitor=nil;connection?.cancel();connection=nil;operation?.cancel();operation=nil;loop?.cancel();loop=nil
        if let key=session {
            let api=self.api,previous=closeTask
            closeTask=Task { _ = await previous?.value;try? await api.close(key) }
        }
        session=nil;chat=nil;botID=nil;ready=false;linkedAccount=nil;identityConflict=false;busy=false;authorization="";progress=nil;fileTitle="";found=[];moreResults=false;queryText="";queryOffset=""
    }
    func reconnectIfNeeded() {if owner,configured,!ready {connect()}}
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
                if generation==epoch,session==key{startAuthorizationMonitor(generation,key)}
            }catch{
                if generation==epoch {status=error.localizedDescription;let key=session;session=nil;if let key{try? await api.close(key)}}
            }
        }
    }
    private func startAuthorizationMonitor(_ generation:UUID,_ key:UUID){
        authorizationMonitor?.cancel()
        authorizationMonitor=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.epoch==generation,self.session==key,self.owner,self.model?.isOffline==false else{return}
                if !self.busy{
                    // Check authorization even when no queue item is active. Do not
                    // wait for a bot message to discover an expired Telegram login.
                    self.busy=true
                    await self.updateAuthorization(generation,key)
                    if self.epoch==generation{self.busy=false}
                }
                do{try await Task.sleep(for:.seconds(self.ready ? 30:3))}catch{return}
            }
        }
    }
    private func updateAuthorization(_ generation:UUID,_ key:UUID)async {
        do {
            let result=try await api.authorization(key)
            guard generation==epoch else{return}
            authorization=result["@type"].string ?? ""
            if authorization != "authorizationStateReady",ready{ready=false;linkedAccount=nil;chat=nil;botID=nil;loop?.cancel();loop=nil}
            switch authorization {
            case "authorizationStateReady":
                if identityConflict{return}
                if linkedAccount==nil{
                    let me=try await api.request(key,"getMe")
                    guard generation==epoch,session==key,let id=TelegramValue.integer(me["id"]),id>0 else{return}
                    if let bound=state.accountID,bound != id{
                        identityConflict=true;ready=false;status="Esta sesión pertenece a otra cuenta de Telegram. Desvincúlala antes de continuar.";return
                    }
                    let previous=state;state.accountID=id
                    guard save()else{state=previous;publishState();return}
                    let name=[me["first_name"].string,me["last_name"].string].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" ")
                    linkedAccount=String(name.prefix(80))
                }
                if chat==nil {try await openChat(generation,key)}
            case "authorizationStateWaitPhoneNumber":status="Introduce el número de tu cuenta de Telegram con código de país."
            case "authorizationStateWaitCode":status="Escribe el código que recibiste en Telegram."
            case "authorizationStateWaitPassword":status="Introduce tu contraseña de verificación en dos pasos."
            case "authorizationStateWaitEmailAddress":status="Telegram requiere una dirección de correo."
            case "authorizationStateWaitEmailCode":status="Introduce el código enviado por correo."
            case "authorizationStateWaitRegistration":status="Necesitas una cuenta de Telegram ya registrada."
            case "authorizationStateWaitOtherDeviceConfirmation":status="Confirma el inicio de sesión desde el otro dispositivo de Telegram."
            case "authorizationStateLoggingOut","authorizationStateClosing":ready=false;status="Cerrando sesión de Telegram…"
            case "authorizationStateClosed":
                session=nil;ready=false;linkedAccount=nil;chat=nil;botID=nil;authorization="";loop?.cancel();loop=nil
                status="Conexión cerrada. Pulsa Conectar para recuperar la sesión."
            default:status="Esperando autorización de Telegram."
            }
        }catch {if generation==epoch {status=error.localizedDescription}}
    }
    func submitAuthorization(_ value:String) {
        guard owner,let key=session,!busy,model?.isOffline==false,!value.isEmpty else{return}
        guard let phase=TelegramAuthorizationPhase(rawValue:authorization),let submission=phase.submission(value)else{return}
        let generation=epoch,method=submission.method,body=submission.body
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
    @discardableResult private func save()->Bool{
        guard let disk else{return false}
        do{try disk.write(state,name:"telegram-queue");publishState();return true}
        catch{status=error.localizedDescription;publishState();return false}
    }
    private func publishState(){links=state.jobs.map(\.link);active=state.jobs.first?.after != nil;staged=state.staged;batchActive=state.autoAdvance==true}
    func startBatch(){
        guard owner,configured,model?.importer.permission==true,!state.jobs.isEmpty else{return}
        let previous=state
        state.autoAdvance=true
        for i in state.jobs.indices{state.jobs[i].autoImport=true}
        if !save(){state=previous;publishState();return}
        if !ready,model?.isOffline==false{connect()}
        else if !active,!busy{sendNext(automatic:true)}
    }
    func stopBatch(){
        state.autoAdvance=false
        for i in state.jobs.indices{state.jobs[i].autoImport=false}
        save();status="Cola automática pausada; las solicitudes se conservan."
    }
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
    func sendNext(automatic:Bool=false) {
        guard owner,ready,!busy,model?.isOffline==false,let key=session,let chat,let job=state.jobs.first,job.after==nil,!automatic || (state.autoAdvance==true && job.autoImport==true && model?.importer.permission==true) else{return}
        let generation=epoch
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                let newest=try await history(key,chat,from:0,limit:1)
                guard generation==epoch,state.jobs.first?.id==job.id else{return}
                let after=newest.compactMap{TelegramValue.integer($0["id"])}.max() ?? 0
                let prior=state
                state.jobs[0].after=after;state.jobs[0].autoImport=automatic || authorizedAutoImport;state.frontier=after
                if job.link.contains("/track/"){state.jobs[0].expected=1}
                state.staged=[];state.pressed=[];audio=[];callbacks=[];messages=[];evidence=nil;completeHistory=false
                guard save()else{state=prior;publishState();return}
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
                let previous=state
                state.jobs.append(job);state.frontier=after;state.staged=[];state.pressed=[]
                audio=[];callbacks=[];messages=[];evidence=nil;completeHistory=false
                guard save()else{state=previous;publishState();return}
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
        let prior=state
        state.jobs.removeFirst();state.frontier=nil;state.staged=[];state.pressed=[]
        if state.jobs.isEmpty{state.autoAdvance=false}
        guard save()else{state=prior;publishState();return}
        audio=[];callbacks=[];messages=[];evidence=nil;completeHistory=false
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
                        if let button=self.callbacks.first(where:{TelegramBatchEvidence.autoButton($0.label)}){self.press(button)}
                        else if self.state.jobs.first?.link.contains("/album/")==true,self.state.jobs.first?.expected==1,self.callbacks.count==1,let button=self.callbacks.first,TelegramBatchEvidence.singleAlbumButton(button.label){self.press(button)}
                        else if self.audio.contains(where:{!self.state.staged.contains($0.id)}){self.prepare(self.audio)}
                        else if self.state.autoAdvance==true,self.canFinalizeAutomatically(){self.finishCurrent()}
                    }
                }else if !self.busy,!self.active,self.state.autoAdvance==true,self.state.jobs.first?.autoImport==true{
                    self.sendNext(automatic:true)
                }
                do{try await Task.sleep(for:.seconds(self.active || self.batchActive ? 5:15))}catch{return}
            }
        }
    }
    private func canFinalizeAutomatically()->Bool {
        guard let job=state.jobs.first,job.sent,job.autoImport==true,completeHistory,
              let evidence,evidence.complete(playlist:job.link.contains("/playlist/")),evidence.received+evidence.missing>0,callbacks.isEmpty,
              let since=job.evidenceAt,Date().timeIntervalSince(since)>=15,
              audio.allSatisfy({state.staged.contains($0.id)}),let model else{return false}
        for id in job.importIDs ?? [] {
            guard let item=model.importer.queue.jobs.first(where:{$0.id==id}) else{status="La subida asociada ya no está en la cola. Confirma la solicitud manualmente.";return false}
            if item.phase == .failed {status="Una subida falló. Reintenta desde la cola de subidas antes de continuar.";return false}
            guard item.phase == .published || item.phase == .review else{status="Esperando a que terminen las subidas de esta solicitud.";return false}
        }
        return true
    }
    func refresh()async {
        guard !busy,ready,let key=session,let chat,let job=state.jobs.first,let floor=job.after,model?.isOffline==false else{return}
        let generation=epoch
        busy=true;defer{if generation==epoch{busy=false}}
        do {
            var rows:[JSONValue]=[],cursor:Int64=0,complete=false
            for _ in 0..<12 {
                let page=try await history(key,chat,from:cursor)
                let ids=page.compactMap{TelegramValue.integer($0["id"])}
                rows+=page.filter{(TelegramValue.integer($0["id"]) ?? 0)>floor}
                if page.isEmpty || (ids.min().map{$0<=floor} ?? false){complete=true;break}
                guard let oldest=ids.min(),oldest != cursor else{break}
                cursor=oldest
            }
            guard generation==epoch,!Task.isCancelled,state.jobs.first?.id==job.id else{return}
            completeHistory=complete
            var seen=Set<Int64>()
            let inline=job.link.hasPrefix("Telegram · ")
            let valid=rows.filter{row in
                guard let id=TelegramValue.integer(row["id"]) else{return false}
                let permitted=row["is_outgoing"].bool != true || (inline && botID != nil && TelegramValue.integer(row["via_bot_user_id"])==botID)
                return permitted && seen.insert(id).inserted
            }
            audio=valid.compactMap{TelegramAudio($0,allowOutgoing:inline)}.sorted{$0.id<$1.id}
            // A click applies to the entire keyboard of that message.
            let answeredMessages=Set(state.pressed.compactMap{Int64($0.split(separator:"|").first ?? "")})
            callbacks=valid.flatMap(TelegramCallback.from).filter{!answeredMessages.contains($0.message) && !state.pressed.contains($0.id)}
            messages=Array(valid.reversed().map{TelegramBatchEvidence.text($0)}.filter{!$0.isEmpty}.map{String($0.prefix(500))}.suffix(12))
            let outcome=TelegramBatchEvidence(rows:valid,audioIDs:Set(audio.map(\.id)),expected:job.expected,finished:job.finished==true)
            evidence=outcome
            let previous=state.jobs[0]
            state.jobs[0].expected=outcome.expected
            if outcome.finished{state.jobs[0].finished=true}
            if previous.evidenceSignature != outcome.signature{state.jobs[0].evidenceSignature=outcome.signature;state.jobs[0].evidenceAt=Date()}
            if state.jobs[0] != previous{save()}
            if !audio.isEmpty || outcome.missing>0 {
                let receipt=TelegramReceiptSummary(fileIDs:audio.map(\.fileID),expected:outcome.expected)
                status=receipt.label+" · \(state.staged.count) preparados"+(outcome.missing>0 ? " · \(outcome.missing) no encontrados":"")
            }
            if !complete{status="Historial incompleto del bot. No se finalizará automáticamente."}
            else if job.link.contains("/album/"),!outcome.complete(playlist:false),let since=state.jobs[0].evidenceAt,Date().timeIntervalSince(since)>180,!audio.isEmpty{status+=" · Sin respuesta reciente. Comprueba los faltantes antes de finalizar."}
        }catch{if generation==epoch{completeHistory=false;status=error.localizedDescription}}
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
                state.pressed.insert(item.id);callbacks.removeAll{$0.message==item.message};save()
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
                    let automatic=state.jobs.first?.autoImport==true
                    model.importer.choose([file],pauseBefore:!automatic)
                    while model.importer.adding {try await Task.sleep(for:.milliseconds(250));guard generation==epoch else{throw NoiseError.changedAccount}}
                    let next=Set(model.importer.queue.jobs.map(\.id))
                    var submitted=next.subtracting(prior)
                    if submitted.isEmpty {
                        // Ingestion can skip an identical audio already staged.
                        // Only recognize an identifiable match, never equate a
                        // generic import error with success.
                        let known=model.importer.queue.jobs.filter{$0.title.folded==item.title.folded && $0.artist.folded==item.artist.folded && item.duration>0 && abs($0.duration-item.duration)<=2}
                        if known.count==1{submitted.insert(known[0].id)}
                    }
                    guard !submitted.isEmpty else{
                        status="No se agregó "+item.title+" · "+model.importer.status
                        if !state.jobs.isEmpty {state.jobs[0].autoImport=false;save()}
                        continue
                    }
                    if !state.jobs.isEmpty{
                        state.jobs[0].importIDs=(state.jobs[0].importIDs ?? []).union(submitted)
                    }
                    state.staged.insert(item.id)
                    guard save() else{state.jobs[0].autoImport=false;return}
                    _ = try? await api.request(key,"deleteFile",["file_id":.number(Double(item.fileID))])
                    if automatic && state.jobs.first?.autoImport==true {model.importer.pause(false)}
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
    func pause(){operation?.cancel();stopBatch();status="Transferencia pausada. Se conservan los archivos y la cola."}
    func unlink(localOnly:Bool=false){
        guard owner,!busy,let vault,let disk,!localOnly || session==nil else{return}
        let generation=epoch,key=session
        busy=true
        operation=Task {
            defer{if generation==epoch{busy=false;operation=nil}}
            do{
                if let key {
                    _ = try await api.request(key,"logOut")
                    try await api.close(key)
                }else if configured && !localOnly {
                    status="Conecta Telegram para cerrar su sesión de forma segura, o elimina el vínculo local.";return
                }
                guard generation==epoch else{return}
                try vault.remove()
                let root=disk.root.appendingPathComponent("telegram")
                if FileManager.default.fileExists(atPath:root.path){try FileManager.default.removeItem(at:root)}
                credentials=nil;configured=false;session=nil;chat=nil;botID=nil;ready=false;linkedAccount=nil;identityConflict=false;authorization="";authorizationMonitor?.cancel();authorizationMonitor=nil;loop?.cancel();loop=nil;found=[];moreResults=false
                state.jobs.removeAll{$0.after != nil};for i in state.jobs.indices{state.jobs[i].autoImport=false};state.autoAdvance=false;state.accountID=nil;state.chat=nil;state.frontier=nil;state.staged=[];state.pressed=[]
                authorizedAutoImport=false;try? disk.write(false,name:"telegram-auto-prepare");audio=[];callbacks=[];messages=[];save();status=localOnly ? "Vínculo local eliminado. Si existe una sesión remota, revócala desde Telegram.":"Telegram desvinculado."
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
                    if service.canDisconnectLocally || service.identityConflict || service.authorization=="authorizationStateReady"{
                        Button(service.canDisconnectLocally ? "Eliminar vínculo local":"Desvincular",role:.destructive){unlink=true}.disabled(service.busy)
                    }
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
                        if service.batchActive{Button("Pausar cola"){service.stopBatch()}}
                        else{Button("Procesar cola"){service.startBatch()}.disabled(!authorized || !service.configured || service.busy || !model.importer.permission)}
                        if service.active {Button("Actualizar"){Task{await service.refresh()}}.disabled(service.busy || model.isOffline);Button("Finalizar solicitud"){finish=true}.disabled(service.busy)}
                        if service.busy,service.progress != nil{Button("Pausar transferencia"){service.pause()}}
                    }
                }
                if let account=service.linkedAccount,!account.isEmpty{Label(account,systemImage:"person.crop.circle").font(.caption).foregroundStyle(.secondary)}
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
         .confirmationDialog("¿Desvincular Telegram?",isPresented:$unlink){Button(service.canDisconnectLocally ? "Eliminar vínculo local":"Cerrar sesión",role:.destructive){service.unlink(localOnly:service.canDisconnectLocally)}}message:{if service.canDisconnectLocally{Text("Se borrarán las credenciales y la sesión local. Si existe una sesión remota, ciérrala desde Telegram.")}else{Text("Se cerrará la sesión de Telegram vinculada a este Mac.")}}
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
