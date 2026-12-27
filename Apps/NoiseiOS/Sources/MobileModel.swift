import Foundation
import SwiftUI
import UIKit
import AVFoundation
import Network
import NoiseCore

@MainActor
final class MobileModel:ObservableObject{
    let player=MobilePlayer()
    @Published private(set) var member:Member?
    @Published private(set) var catalog:[Track]=[]
    @Published private(set) var journal=LibraryJournal()
    @Published private(set) var downloaded=Set<String>()
    @Published private(set) var pendingDownloads:[Track]=[]
    @Published private(set) var progress:Double?
    @Published private(set) var downloadActive:String?
    @Published private(set) var lyrics:LyricsDocument?
    @Published private(set) var lyricsLoading=false
    @Published private(set) var lyricsSaved=false
    @Published private(set) var online=true
    @Published var offline=false{didSet{UserDefaults.standard.set(offline,forKey:"ios.offline");if !offline{refresh();pump()}}}
    @Published var lyricPrefs=LyricPreferences(){didSet{try? store.write(lyricPrefs,name:"lyric-preferences");loadLyrics(player.track)}}
    @Published var notice:String?
    @Published private(set) var busy=false
    @Published private(set) var syncStatus="Modo local"
    @Published private(set) var config:Deployment?
    private let root=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("NoiseCore",isDirectory:true)
    private var store:OfflineStore
    private var client:CloudClient?
    private var epoch=UUID()
    private var refreshTask:Task<Void,Never>?
    private var syncTask:Task<Void,Never>?
    private var downloadTask:Task<Void,Never>?
    private var lyricTask:Task<Void,Never>?
    private var lyricToken=UUID()
    private var started=false
    private let monitor=NWPathMonitor()
    private let memory=NSCache<NSString,UIImage>()
    private var images:[String:Task<UIImage?,Never>]=[:]
    private var freshDownloads:[Track]=[]

    init(){
        store=OfflineStore(root:root.appendingPathComponent("guest"))
        offline=UserDefaults.standard.bool(forKey:"ios.offline")
        memory.countLimit=100;memory.totalCostLimit=48*1024*1024
        player.localURL={[weak self] track in self?.localURL(track)}
        player.remoteURL={[weak self] track in
            guard let self else{throw NoiseError.changedAccount}
            if let file=self.localURL(track){return file}
            guard !self.offline,self.online,let client=self.client,let source=track.source else{throw NoiseError.missingAudio}
            let url=try await client.sign(source)
            if let file=self.localURL(track){return file}
            return url
        }
        player.canPlay={[weak self] track in self?.playable(track) ?? false}
        player.didChange={[weak self] track in self?.loadLyrics(track)}
        player.save={[weak self] snapshot in if let self{try? self.store.write(snapshot,name:"playback")}}
        monitor.pathUpdateHandler={[weak self] path in
            let connected=path.status == .satisfied
            Task{@MainActor in
                guard let self else{return};self.online=connected
                if connected{self.refresh();self.pump()}
            }
        }
        monitor.start(queue:DispatchQueue(label:"noise.ios.network"))
    }
    var library:LibrarySnapshot{journal.view}
    var playlists:[Playlist]{library.playlists.sorted{a,b in a.pinned != b.pinned ? a.pinned:a.lastPlayed>b.lastPlayed}}
    var favorites:[Track]{rows(library.favorites)}
    var visible:[Track]{offline || !online ? catalog.filter{playable($0)}:catalog}
    var localTracks:[Track]{catalog.filter{localURL($0) != nil}}
    func rows(_ ids:[String])->[Track]{
        let map=Dictionary(catalog.map{($0.id,$0)},uniquingKeysWith:{a,_ in a})
        return ids.compactMap{map[$0]}
    }
    func localURL(_ track:Track)->URL?{
        if let path=track.localPath,FileManager.default.fileExists(atPath:path){return URL(fileURLWithPath:path)}
        return store.audio(track)
    }
    func playable(_ track:Track)->Bool{localURL(track) != nil || (!offline && online && track.source != nil && member != nil)}
    func startup()async{
        guard !started else{return};started=true
        if let saved=try? OfflineStore(root:root).read(Deployment.self,name:"deployment"),let c=try? CloudClient(config:saved,vault:KeychainVault(config:saved)){
            config=saved;client=c
            if let user=try? await c.restore(){activate(user,config:saved)}
            else{activateGuest()}
        }else{activateGuest()}
        refresh();pump()
    }
    private func invalidate(){
        epoch=UUID();refreshTask?.cancel();refreshTask=nil;syncTask?.cancel();syncTask=nil;downloadTask?.cancel();downloadTask=nil;lyricTask?.cancel()
        images.values.forEach{$0.cancel()};images=[:];memory.removeAllObjects();player.persist();player.stop()
        busy=false;downloadActive=nil;progress=nil;lyrics=nil;lyricsSaved=false
    }
    private func activateGuest(){
        invalidate();member=nil;store=OfflineStore(root:root.appendingPathComponent("guest"));readDisk()
        syncStatus="Modo local"
    }
    private func activate(_ user:Member,config:Deployment){
        invalidate();member=user;store=OfflineStore.scoped(root:root,deployment:config,userID:user.id);readDisk()
        syncStatus="Biblioteca local"
    }
    private func readDisk(){
        let stored=(try? store.read([Track].self,name:"catalog")) ?? []
        freshDownloads=(try? store.read([Track].self,name:"download-manifest")) ?? []
        let guest:[Track]=member==nil ? ((try? store.read([Track].self,name:"local-imports")) ?? []).map{row in
            var track=row
            if let path=row.localPath{
                track.localPath=store.root.appendingPathComponent("imports").appendingPathComponent(URL(fileURLWithPath:path).lastPathComponent).path
            }
            return track
        }:[]
        catalog=merge(guest+stored+freshDownloads)
        journal=(try? store.read(LibraryJournal.self,name:"library")) ?? LibraryJournal()
        pendingDownloads=(try? store.read([Track].self,name:"pending-downloads")) ?? []
        downloaded=store.downloadedIDs(catalog)
        lyricPrefs=(try? store.read(LyricPreferences.self,name:"lyric-preferences")) ?? LyricPreferences()
        if let snapshot=try? store.read(PlaybackSnapshot.self,name:"playback"){player.restore(snapshot,rows:catalog)}
    }
    private func merge(_ tracks:[Track])->[Track]{var seen=Set<String>();return tracks.filter{seen.insert($0.id).inserted}}
    func signIn(_ deployment:Deployment,email:String,password:String)async throws{
        let valid=try deployment.validated(),c=try CloudClient(config:valid,vault:KeychainVault(config:valid))
        let user=try await c.signIn(email:email,password:password)
        try OfflineStore(root:root).write(valid,name:"deployment")
        config=valid;client=c;activate(user,config:valid);refresh();pump()
    }
    func signOut()async{
        do{try await client?.signOut();client=nil;activateGuest()}
        catch{notice=error.localizedDescription}
    }
    func refresh(){
        guard !offline,online,member != nil,let client,refreshTask==nil else{return}
        let token=epoch;busy=true;syncStatus="Sincronizando…"
        refreshTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token{self.refreshTask=nil;self.busy=false}}
            do{
                let rows=try await client.catalog()
                guard self.epoch==token,!Task.isCancelled else{return}
                try self.store.write(rows.map{$0.withoutEphemeralCover()},name:"catalog")
                self.catalog=self.merge(rows+self.freshDownloads);self.downloaded=self.store.downloadedIDs(self.catalog)
                self.flush()
            }catch{if self.epoch==token{self.syncStatus="Biblioteca local";self.notice=error.localizedDescription}}
        }
        flush()
    }
    func edit(_ operation:LibraryOperation){
        var next=journal
        if member==nil{next.base.apply(operation)}else{next.pending.append(operation)}
        do{try store.write(next,name:"library");journal=next;flush()}
        catch{notice=error.localizedDescription}
    }
    private func flush(){
        guard !offline,online,let client,member != nil,syncTask==nil else{return}
        let token=epoch
        syncTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==token{self.syncTask=nil}}
            do{
                repeat{
                    let pending=self.journal.pending
                    let remote=try await client.flush(pending)
                    guard self.epoch==token,!Task.isCancelled else{return}
                    var next=self.journal;next.acknowledge(Set(pending.map(\.id)),remote:remote)
                    try self.store.write(next,name:"library");self.journal=next
                }while !self.journal.pending.isEmpty
                self.syncStatus="En línea"
            }catch{if self.epoch==token{self.syncStatus="Cambios pendientes";self.notice=error.localizedDescription}}
        }
    }
    func play(_ track:Track,in tracks:[Track]){
        let rows=tracks.filter{playable($0)}
        guard rows.contains(where:{$0.id==track.id})else{notice="Esta canción aún no está disponible sin conexión.";return}
        player.start(rows,at:track.id)
    }
    func favorite(_ track:Track){edit(.init(.favorite,target:track.id,flag:!library.favorites.contains(track.id)))}
    func createPlaylist(_ name:String){
        let title=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !title.isEmpty else{return}
        edit(.init(.createPlaylist,target:UUID().uuidString.lowercased(),text:String(title.prefix(120))))
    }
    func enqueue(_ tracks:[Track],playlist:Playlist?=nil){
        guard member != nil else{return}
        let rows=tracks.filter{localURL($0)==nil && $0.source != nil}
        let next=merge(pendingDownloads+rows)
        do{try store.write(next,name:"pending-downloads");pendingDownloads=next;pump()}
        catch{notice=error.localizedDescription}
        if let playlist{Task{_ = await playlistArt(playlist)}}
    }
    func pump(){
        guard !offline,online,member != nil,let client,downloadTask==nil,let track=pendingDownloads.first,let source=track.source else{return}
        let token=epoch,disk=store
        downloadActive=track.id;progress=nil
        downloadTask=Task{[weak self] in
            guard let self else{return}
            var completed=false
            defer{
                if self.epoch==token{self.downloadTask=nil;self.downloadActive=nil;self.progress=nil;if completed{self.pump()}}
            }
            do{
                if disk.audio(track)==nil{
                    let url=try await client.sign(source)
                    _=try await disk.resumeDownload(track,url:url,source:source){[weak self] value in
                        Task{@MainActor in if self?.epoch==token{self?.progress=value}}
                    }
                }
                guard self.epoch==token,!Task.isCancelled else{return}
                let manifest=self.merge([track]+self.freshDownloads),next=self.pendingDownloads.filter{$0.id != track.id}
                try disk.write(manifest,name:"download-manifest");try disk.write(next,name:"pending-downloads")
                self.freshDownloads=manifest;self.downloaded.insert(track.id);self.pendingDownloads=next;completed=true
                Task{_ = await self.artwork(track)}
            }catch{if self.epoch==token,!Task.isCancelled{self.notice="Descarga pendiente: "+error.localizedDescription}}
        }
    }
    func importFiles(_ files:[URL])async{
        guard member==nil else{return}
        let token=epoch,disk=store
        var rows=catalog
        for url in files{
            let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
            do{
                let id="local-"+UUID().uuidString,ext=url.pathExtension.lowercased()
                guard ["mp3","m4a","wav","flac","aiff","aac","caf"].contains(ext)else{continue}
                let folder=disk.root.appendingPathComponent("imports",isDirectory:true)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let destination=folder.appendingPathComponent(id).appendingPathExtension(ext)
                try FileManager.default.copyItem(at:url,to:destination)
                let duration=(try await AVURLAsset(url:destination).load(.duration)).seconds
                guard duration.isFinite,duration>0 else{try? FileManager.default.removeItem(at:destination);throw NoiseError.invalidFile}
                guard epoch==token else{return}
                rows.append(Track(id:id,title:url.deletingPathExtension().lastPathComponent,artist:"Archivo local",duration:duration,localPath:destination.path))
                try disk.write(rows,name:"local-imports");catalog=rows
            }catch{notice=error.localizedDescription}
        }
    }
    func artwork(_ track:Track)async->UIImage?{
        if let cover=track.cover,cover.hasPrefix("data:"),let comma=cover.firstIndex(of:","),let bytes=Data(base64Encoded:String(cover[cover.index(after:comma)...])){return UIImage(data:bytes)}
        guard let key=track.coverKey else{return nil}
        return await image(key:key){[client] in guard let client else{return nil};return try? await client.artwork(key)}
    }
    func playlistArt(_ playlist:Playlist)async->UIImage?{
        if let cover=playlist.cover{
            if let bytes=PersonalCover.bytes(cover){return UIImage(data:bytes)}
            if let image=await image(key:"personal:"+cover,fetch:{[client,member] in guard let client,let member else{return nil};return try? await client.personalCover(cover,expectedUID:member.id)}){return image}
        }
        if let first=rows(playlist.trackIDs).first{return await artwork(first)}
        return nil
    }
    private func image(key:String,fetch:@escaping ()async->Data?)async->UIImage?{
        if let cached=memory.object(forKey:key as NSString){return cached}
        if let active=images[key]{return await active.value}
        let token=epoch,disk=store
        let work=Task<UIImage?,Never>{[weak self] in
            guard let self else{return nil}
            var bytes=disk.artwork(key).flatMap{try? Data(contentsOf:$0)}
            if bytes==nil,!self.offline,self.online{bytes=await fetch()}
            guard self.epoch==token,!Task.isCancelled,let bytes,let result=UIImage(data:bytes)else{return nil}
            if disk.artwork(key)==nil{_ = try? disk.cacheArtwork(bytes,key:key)}
            self.memory.setObject(result,forKey:key as NSString,cost:Int(min(8_000_000,max(1,result.size.width*result.size.height*4))))
            return result
        }
        images[key]=work;let result=await work.value
        if epoch==token{images[key]=nil}
        return epoch==token ? result:nil
    }
    private func loadLyrics(_ track:Track?){
        lyricTask?.cancel();lyricToken=UUID();lyrics=nil;lyricsLoading=false;lyricsSaved=false
        guard let track else{return}
        let token=lyricToken,disk=store,prefs=lyricPrefs,key="lyric-download-"+OfflineStore.digest(track.id),variant=prefs.effectiveProvider.rawValue+"|"+String(prefs.wordSync)+"|"+String(prefs.preferKanji)
        let saved=try? disk.read(LyricsDocument.self,name:key)
        lyricsSaved=saved?.hasText==true
        lyrics=saved ?? LyricDiskCache.read(disk,trackID:track.id,variant:variant)
        if let file=localURL(track),let local=LocalLyrics.read(beside:file){lyrics=local}
        guard !offline,online,lyrics?.hasWords != true,lyrics?.instrumental != true else{return}
        lyricsLoading=lyrics==nil
        let cloud=client
        lyricTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.lyricToken==token{self.lyricsLoading=false}}
            await withTaskGroup(of:LyricsDocument?.self){group in
                if prefs.standard{group.addTask{await LyricsRemote.standard(track:track,preferences:prefs,client:cloud)}}
                if prefs.karaoke{group.addTask{await LyricsRemote.karaoke(track:track,preferences:prefs)}}
                var enriched=Set<String>()
                while let next=await group.next(){
                    guard self.lyricToken==token,!Task.isCancelled else{group.cancelAll();return}
                    guard let next else{continue}
                    if next.rank(preferences:prefs)>(self.lyrics?.rank(preferences:prefs) ?? 0){
                        self.lyrics=next;self.lyricsLoading=false
                        try? await LyricDiskCache.shared.write(next,disk:disk,trackID:track.id,variant:variant)
                        if self.lyricToken==token,self.lyricsSaved{try? disk.write(next,name:key)}
                    }
                    if prefs.wordSync,!next.hasWords,let id=next.sourceID,next.source == .lrclib,enriched.insert(id).inserted{group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}}
                }
            }
        }
    }
    func saveLyrics(){
        guard let track=player.track else{return}
        let key="lyric-download-"+OfflineStore.digest(track.id)
        do{if lyricsSaved{try store.removeState(name:key);lyricsSaved=false}else if let lyrics,lyrics.hasText{try store.write(lyrics,name:key);lyricsSaved=true}}
        catch{notice=error.localizedDescription}
    }
}
