import Foundation
import Combine

public struct GenreGroup:Codable,Identifiable,Sendable,Equatable{
    public let id:String
    public let album:String
    public let artist:String
    public let single:Bool
    public let tracks:[Track]
    public init(id:String,album:String,artist:String,single:Bool,tracks:[Track]){
        self.id=id;self.album=album;self.artist=artist;self.single=single;self.tracks=tracks
    }
    public static func groups(_ rows:[Track])->[GenreGroup]{
        let groups=Dictionary(grouping:rows.filter{!$0.isLocal && UUID(uuidString:$0.id) != nil}){t in
            (t.album==nil || ["","sencillo","sencillos","single","singles","unknown","desconocido","varios","sin album"].contains(ImportJob.nameKey(t.albumLabel))) ? "single:"+t.id:t.albumKey
        }
        return groups.keys.sorted().compactMap{key in
            guard let tracks=groups[key],let first=tracks.first else{return nil}
            let single=key.hasPrefix("single:")
            return GenreGroup(id:key,album:single ? first.title:first.albumLabel,artist:single ? first.artists?.first ?? first.artist:first.albumArtist ?? first.artists?.first ?? first.artist,single:single,tracks:tracks)
        }
    }
}
public enum GenreMatch{
    public static func clean(_ values:[String])->[String]{
        var seen=Set<String>()
        return Array(values.map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{
            !$0.isEmpty && $0.utf16.count<=100 && !["music","musica","unknown","desconocido"].contains($0.folded) && seen.insert($0.folded).inserted
        }.prefix(8))
    }
    public static func spotifyID(_ raw:String)->Bool{raw.range(of:"^[A-Za-z0-9]{22}$",options:.regularExpression) != nil}
    public static func deezerID(_ raw:String)->Bool{raw.range(of:"^[0-9]{1,20}$",options:.regularExpression) != nil}
    public static func title(_ raw:String)->String{
        raw.folded.replacingOccurrences(of:"[’‘]",with:"'",options:.regularExpression)
            .replacingOccurrences(of:"[–—]",with:"-",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public static func deezer(_ group:GenreGroup,album:JSONValue)->[String:JSONValue]{
        guard let id=album["id"].string,deezerID(id),let entries=album["tracks"].array else{return [:]}
        if !group.single{
            guard title(album["title"].string ?? "")==title(group.album),album["artists"].array?.contains(where:{$0.string?.folded==group.artist.folded})==true else{return [:]}
        }
        let genres=clean(album["genres"].array?.compactMap(\.string) ?? [])
        var matches:[String:JSONValue]=[:]
        for t in group.tracks{
            let primary=(t.artists?.first ?? t.artist).folded
            let candidates=entries.filter{raw in
                guard let id=raw["id"].string,deezerID(id),title(raw["title"].string ?? "")==title(t.title),raw["artist"].string?.folded==primary,
                      let duration=raw["duration"].number,duration.isFinite,duration>0,t.duration>0 else{return false}
                return abs(duration-t.duration)<=max(5,t.duration*0.025)
            }
            let ordered=candidates.sorted{abs(($0["duration"].number ?? 0)-t.duration)<abs(($1["duration"].number ?? 0)-t.duration)}
            guard let raw=ordered.first,let tid=raw["id"].string else{continue}
            if ordered.count>1,abs((ordered[0]["duration"].number ?? 0)-t.duration)==abs((ordered[1]["duration"].number ?? 0)-t.duration){continue}
            var metadata=album["metadata"].object ?? [:]
            metadata.merge(raw["metadata"].object ?? [:]){_,new in new}
            matches[t.id] = .object(["genres":.array(genres.map(JSONValue.string)),"read":.number(1),"source":.string("deezer-album"),"deezerAlbumId":.string(id),"deezerTrackId":.string(tid),"metadata":.object(metadata)])
        }
        return matches
    }
    public static func valid(_ id:String,_ row:JSONValue)->Bool{
        guard UUID(uuidString:id) != nil,let genres=row["genres"].array,genres.count<=8,
              genres.allSatisfy({$0.string.map{!$0.isEmpty && $0.utf16.count<=100}==true}),
              !genres.isEmpty || row["read"].number==1 else{return false}
        if row["source"].string=="deezer-album"{
            return deezerID(row["deezerAlbumId"].string ?? "") && deezerID(row["deezerTrackId"].string ?? "")
        }
        return ["spotify-track","spotify-artist","spotify-search"].contains(row["source"].string ?? "") && spotifyID(row["spotifyId"].string ?? "")
    }
}
public struct GenreSyncJob:Codable,Sendable{
    public var groups:[GenreGroup]
    public var cursor=0
    public var rows:[String:JSONValue]=[:]
    public var missing=0
    public var failures:[String]=[]
    public var finished:Bool{cursor>=groups.count}
    public init(groups:[GenreGroup]){self.groups=groups}
}
public struct ImportGenreJob:Codable,Sendable,Identifiable{
    public var id:String{track.id}
    public let track:Track
    public var failedAttempts=0
    public var retryAt:Date?
    public init(track:Track){self.track=track}
}

/// Local, per-account queue. A failed genre lookup cannot block publication of
/// the audio and never overwrites an existing shared index record.
@MainActor
public final class ImportGenreIndexer:ObservableObject{
    @Published public private(set) var jobs:[ImportGenreJob]=[]
    @Published public private(set) var active=false
    private var context:(()->(CloudClient,String)?)?
    private var onIndexed:((String)->Void)?
    private var disk:OfflineStore?
    private var epoch=UUID()
    private var task:Task<Void,Never>?
    private var cache:[String:JSONValue]=[:]
    public init(){}
    public func configure(disk:OfflineStore,context:@escaping ()->(CloudClient,String)?,onIndexed:@escaping (String)->Void){
        stop();self.disk=disk;self.context=context;self.onIndexed=onIndexed
        jobs=(try? disk.read([ImportGenreJob].self,name:"import-genres")) ?? []
        pump()
    }
    public func stop(){suspend();cache=[:];jobs=[];disk=nil;context=nil;onIndexed=nil}
    public func suspend(){epoch=UUID();task?.cancel();task=nil;active=false}
    private func save(_ next:[ImportGenreJob])->Bool{
        guard let disk else{return false}
        do{try disk.write(next,name:"import-genres");jobs=next;return true}catch{return false}
    }
    @discardableResult public func add(_ job:ImportJob)->Bool{
        guard !jobs.contains(where:{$0.id==job.id}) else{return true}
        guard save(jobs+[ImportGenreJob(track:job.track)]) else{return false}
        pump();return true
    }
    public func retry(){
        var copy=jobs
        for i in copy.indices{copy[i].failedAttempts=0;copy[i].retryAt=nil}
        if save(copy){pump()}
    }
    public func pump(){
        guard task==nil,let (client,uid)=context?(),
              jobs.contains(where:{$0.failedAttempts<4}) else{return}
        let key=epoch
        task=Task{[weak self] in
            guard let self else{return}
            defer{if epoch==key{active=false;task=nil}}
            while epoch==key,!Task.isCancelled,context?() != nil{
                guard let index=jobs.firstIndex(where:{$0.failedAttempts<4 && ($0.retryAt ?? .distantPast)<=Date()})else{
                    active=false
                    if let next=jobs.filter({$0.failedAttempts<4}).compactMap(\.retryAt).min(){
                        do{try await Task.sleep(for:.seconds(max(1,next.timeIntervalSinceNow)))}catch{return}
                        continue
                    }
                    return
                }
                let job=jobs[index]
                active=true
                do{
                    if let group=GenreGroup.groups([job.track]).first{
                        let album:JSONValue
                        if let cached=cache[group.id]{album=cached}
                        else{
                            album=try await client.deezerGenreAlbum(group,expectedUID:uid)
                            guard epoch==key,!Task.isCancelled else{return}
                            if cache.count>=32,let first=cache.keys.first{cache.removeValue(forKey:first)}
                            cache[group.id]=album
                        }
                        let rows=GenreMatch.deezer(group,album:album)
                        if !rows.isEmpty{_=try await client.publishGenreRows(rows,upload:true,expectedUID:uid)}
                    }
                    guard epoch==key,!Task.isCancelled else{return}
                    if !save(jobs.filter{$0.id != job.id}){return}
                    onIndexed?(job.id)
                }catch{
                    guard epoch==key,!Task.isCancelled else{return}
                    var copy=jobs
                    guard let i=copy.firstIndex(where:{$0.id==job.id})else{continue}
                    copy[i].failedAttempts+=1
                    copy[i].retryAt=Date().addingTimeInterval(Double([60,180,600,3600][min(3,copy[i].failedAttempts-1)]))
                    if !save(copy){return}
                }
                active=false
                do{try await Task.sleep(for:.milliseconds(1250))}catch{return}
            }
        }
    }
}

