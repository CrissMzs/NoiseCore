import SwiftUI
import Combine
import NoiseCore

@MainActor
final class KaraokeRelayCoordinator:ObservableObject {
    @Published private(set) var enabled=false
    @Published private(set) var receiving=false
    @Published private(set) var delivering=false
    @Published private(set) var status=""
    @Published private(set) var preparedCount=0
    private weak var model:AppModel?
    private var disk:OfflineStore?
    private var device=""
    private var published=false
    private var manifestKey:String?
    private var pending:[KaraokeTicket]=[]
    private var loop:Task<Void,Never>?
    private var work:Task<Void,Never>?
    private var receiveTask:Task<Void,Never>?
    private var epoch=UUID()
    private var outgoing:Task<Void,Never>?
    private var retryAfter=Date.distantPast
    func configure(_ model:AppModel){
        stop()
        self.model=model;disk=model.store
        enabled=model.account != nil && ((try? model.store.read(Bool.self,name:"karaoke-sharing")) ?? false)
        published=(try? model.store.read(Bool.self,name:"karaoke-published")) ?? false
        pending=(try? model.store.read([KaraokeTicket].self,name:"karaoke-acks")) ?? []
        let saved=(try? model.store.read(String.self,name:"karaoke-relay-device")) ?? ""
        device=UUID(uuidString:saved) != nil ? saved:UUID().uuidString.lowercased()
        try? model.store.write(device,name:"karaoke-relay-device")
        status="";preparedCount=0
    }
    func stop(){
        epoch=UUID()
        loop?.cancel();loop=nil;work?.cancel();work=nil;receiveTask?.cancel();receiveTask=nil;outgoing?.cancel();outgoing=nil
        receiving=false;delivering=false;manifestKey=nil;retryAfter = .distantPast
    }
    func start(){
        guard loop==nil,model?.account != nil,model?.isOffline==false else{return}
        let generation=epoch
        loop=Task { [weak self] in
            while !Task.isCancelled {
                guard let self,self.epoch==generation,self.model?.isOffline==false else{return}
                self.wake()
                do{try await Task.sleep(for:.seconds(30))}catch{return}
            }
        }
    }
    func setEnabled(_ value:Bool){
        guard model?.account != nil,let disk else{return}
        do{try disk.write(value,name:"karaoke-sharing");enabled=value}
        catch{status=error.localizedDescription;return}
        manifestKey=nil
        if !value {outgoing?.cancel()}
        start();wake()
    }
    func changed(){manifestKey=nil;wake()}
    private func sources()->[String:URL] {
        guard enabled,let model else{return [:]}
        var result:[String:URL]=[:]
        for song in model.downloaded where UUID(uuidString:song.id) != nil && !song.isLocal {
            if let source=model.karaokeSource(song),let prepared=model.karaoke.preparedURL(source){result[song.id]=prepared}
        }
        return result
    }
    func wake(){
        guard work==nil,Date()>=retryAfter,let model,model.account != nil,!model.isOffline,let client=model.socialClient,
              enabled || published || !pending.isEmpty else{return}
        let generation=epoch,device=self.device
        work=Task { [weak self] in
            guard let self else{return}
            defer{if generation==self.epoch{self.work=nil}}
            do{
                var files=self.sources()
                let ids=files.keys.sorted()
                self.preparedCount=ids.count
                let key=String(self.enabled)+"|"+ids.joined(separator:",")
                if self.manifestKey != key {
                    let share=self.enabled
                    try await client.karaokeManifest(device:device,enabled:share,tracks:ids)
                    guard generation==self.epoch,!Task.isCancelled else{return}
                    self.published=share;try? self.disk?.write(share,name:"karaoke-published")
                    if self.enabled==share{self.manifestKey=key}
                    else{self.manifestKey=nil;return}
                }
                for ticket in self.pending.prefix(8) {
                    do{
                        try await client.karaokeAck(device:device,ticket:ticket)
                        guard generation==self.epoch else{return}
                        self.pending.removeAll{$0.id==ticket.id};try? self.disk?.write(self.pending,name:"karaoke-acks")
                    }catch NoiseError.remote(404){
                        guard generation==self.epoch else{return}
                        self.pending.removeAll{$0.id==ticket.id};try? self.disk?.write(self.pending,name:"karaoke-acks")
                    }catch{}
                }
                guard self.enabled,self.outgoing==nil,!ids.isEmpty,generation==self.epoch else{return}
                let requests=try await client.karaokeInbox(device:device)
                guard generation==self.epoch,self.enabled,!Task.isCancelled else{return}
                files=self.sources()
                if let row=requests.first(where:{$0.expires>Date() && files[$0.track] != nil}),let file=files[row.track]{
                    self.deliver(row,source:file)
                }
            }catch {if generation==self.epoch {self.status=error.localizedDescription;self.retryAfter=Date().addingTimeInterval(30)}}
        }
    }
    private func deliver(_ row:KaraokeRequest,source:URL){
        guard outgoing==nil,enabled,let model,let client=model.socialClient,let uid=model.account?.id,
              !model.isOffline,let disk else{return}
        let generation=epoch,device=self.device
        delivering=true;status="Preparando copia temporal para "+row.requesterName
        outgoing=Task { [weak self] in
            guard let self else{return}
            defer{if generation==self.epoch{self.outgoing=nil;self.delivering=false}}
            let target=disk.root.appendingPathComponent("karaoke-relay",isDirectory:true).appendingPathComponent(row.id+".mp3")
            defer{try? FileManager.default.removeItem(at:target)}
            do {
                try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                try? FileManager.default.removeItem(at:target)
                try await NativeMP3.encode(source,to:target,bitrate:96){_ in}
                guard generation==self.epoch,self.enabled,!Task.isCancelled,row.expires>Date(),self.model?.isOffline==false else{return}
                try await client.karaokeUpload(device:device,id:row.id,file:target,expectedUID:uid)
                guard generation==self.epoch else{return}
                self.status="Copia temporal enviada; el servidor la elimina al confirmarse la recepción."
            }catch{if generation==self.epoch{self.status=error.localizedDescription}}
        }
    }
    func receive(_ song:Track){
        guard receiveTask==nil,!song.isLocal,let model,let uid=model.account?.id,!model.isOffline,let client=model.socialClient,
              let source=model.karaokeSource(song),let disk,!model.karaoke.ready(source) else{return}
        let generation=epoch,device=self.device
        receiving=true;status="Buscando copias compartidas…"
        receiveTask=Task { [weak self] in
            guard let self else{return}
            defer{if generation==self.epoch{self.receiveTask=nil;self.receiving=false}}
            do {
                let providers=try await client.karaokeProviders(device:device,track:song.id)
                if providers.isEmpty {if generation==self.epoch{self.status="No hay copias compartidas. Puedes preparar el instrumental en este Mac."};return}
                for provider in providers {
                    try Task.checkCancellation()
                    guard generation==self.epoch,!model.isOffline else{return}
                    let ticket=KaraokeTicket(provider:provider,track:song.id)
                    let folder=disk.root.appendingPathComponent("karaoke-relay",isDirectory:true)
                    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                    let temporary=folder.appendingPathComponent(ticket.id+".mp3")
                    defer{try? FileManager.default.removeItem(at:temporary)}
                    do{
                        try await client.karaokeRequest(device:device,ticket:ticket)
                        let deadline=Date().addingTimeInterval(45)
                        self.status="Esperando copia temporal…"
                        var ready=false
                        while Date()<deadline {
                            try Task.checkCancellation()
                            guard generation==self.epoch,!model.isOffline else{return}
                            if try await client.karaokeReady(device:device,ticket:ticket){ready=true;break}
                            try await Task.sleep(for:.seconds(2))
                        }
                        guard ready else{continue}
                        try await client.karaokeDownload(device:device,ticket:ticket,expectedUID:uid,to:temporary)
                        let original=try PCMFileReader(url:source),incoming=try PCMFileReader(url:temporary)
                        guard abs(original.duration-incoming.duration)<1.1,original.duration<=361,generation==self.epoch,
                              model.karaokeSource(song)==source,!Task.isCancelled else{throw NoiseError.invalidFile}
                        try model.karaoke.saveReceived(temporary,source:source)
                        self.pending.append(ticket);try? disk.write(self.pending,name:"karaoke-acks")
                        self.status="Instrumental disponible sin conexión."
                        do{
                            try await client.karaokeAck(device:device,ticket:ticket)
                            guard generation==self.epoch else{return}
                            self.pending.removeAll{$0.id==ticket.id};try? disk.write(self.pending,name:"karaoke-acks")
                        }catch{}
                        self.changed()
                        return
                    }catch{
                        if Task.isCancelled{return}
                        guard generation==self.epoch else{return}
                        self.status=error.localizedDescription
                        // The server limits a requesting device to one request per 15 s.
                        try await Task.sleep(for:.seconds(15))
                    }
                }
                if generation==self.epoch{self.status="No se obtuvo una copia. Puedes preparar el instrumental localmente."}
            }catch{if generation==self.epoch,!Task.isCancelled{self.status=error.localizedDescription}}
        }
    }
    func cancelReceive(){receiveTask?.cancel();status="Solicitud cancelada."}
}
@MainActor
struct KaraokeRelaySettings:View {
    let model:AppModel
    @ObservedObject var relay:KaraokeRelayCoordinator
    @State private var signedIn=false
    var body:some View {
        Group{if signedIn {
            Toggle("Compartir copias temporales de Nøise K",isOn:Binding(get:{relay.enabled},set:{relay.setEnabled($0)}))
            Text("Solo instrumentales ya preparados de canciones descargadas. Las copias se envían al solicitante y se eliminan al confirmar la recepción.").font(.caption).foregroundStyle(.secondary)
            if relay.enabled{Text("\(relay.preparedCount) pistas disponibles").font(.caption).foregroundStyle(.secondary)}
            if relay.delivering{ProgressView("Enviando instrumental…").controlSize(.small)}
            if !relay.status.isEmpty{Text(relay.status).font(.caption).foregroundStyle(.secondary)}
        }}.onReceive(model.$account){signedIn=$0 != nil}
    }
}
@MainActor
struct KaraokeReceiveButton:View {
    let model:AppModel
    @ObservedObject var relay:KaraokeRelayCoordinator
    let song:Track
    @State private var signedIn=false
    @State private var offline=false
    var body:some View {
        Group{if signedIn,!song.isLocal {
            if relay.receiving {ProgressView("Buscando copia…").controlSize(.small);Button("Cancelar solicitud"){relay.cancelReceive()}}
            else {Button("Buscar copia compartida"){relay.receive(song)}.disabled(offline)}
            if !relay.status.isEmpty {Text(relay.status).font(.caption).foregroundStyle(.secondary)}
        }}.onReceive(model.$account){signedIn=$0 != nil}
            .onAppear{offline=model.isOffline}
            .onReceive(model.objectWillChange.throttle(for:.seconds(1),scheduler:RunLoop.main,latest:true).receive(on:RunLoop.main)){_ in
                if offline != model.isOffline{offline=model.isOffline}
            }
    }
}
