import Foundation

public enum ArtistPhotoResponse:Sendable {
    case missing,unchanged(String), photo(Data,String)
    public static func decode(status:Int,mime:String?,cached:Bool,etag:String?,data:Data,previousVersion:String?)throws->Self{
        if status==404,String(data:data,encoding:.utf8)=="artist-photo:not-found"{return .missing}
        if status==204,let previousVersion,!previousVersion.isEmpty{return .unchanged(previousVersion)}
        guard status==200 else{throw NoiseError.remote(status)}
        guard cached,mime?.hasPrefix("image/")==true,!data.isEmpty,data.count<=2*1024*1024 else{throw NoiseError.invalidFile}
        return .photo(data,etag?.replacingOccurrences(of:"\"",with:"") ?? "")
    }
}
public struct ArtistPhotoState:Codable,Equatable,Sendable{
    public var version:String=""
    public var checkedAt:Date?
    public var readAt:Date?
    public init(){}
    public func requiresProviderCheck(now:Date=Date())->Bool{checkedAt.map{now.timeIntervalSince($0)>=86400} ?? true}
    public func requiresSharedRead(now:Date=Date())->Bool{readAt.map{now.timeIntervalSince($0)>=600} ?? true}
}
/// Scoped to the current account. Passive appearances only read existing R2
/// portraits; the profile entry is the sole caller allowed to request Deezer.
public actor ArtistPhotoService {
    private let store:OfflineStore
    private var active:Set<String>=[]
    private var versions:[String:UUID]=[:]
    public init(store:OfflineStore){self.store=store}
    public static func key(_ name:String)->String{"artist-photo|"+name.folded}
    public static func eligible(_ name:String)->Bool{
        !name.folded.isEmpty && name.count<=200 && !["desconocido","various artists","varios artistas","unknown"].contains(name.folded)
    }
    public func cached(_ name:String)->Data?{
        guard Self.eligible(name),let url=store.artwork(Self.key(name)),let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size>0,size<=2*1024*1024 else{return nil}
        return try? Data(contentsOf:url)
    }
    public func replaceCached(_ name:String,data:Data){
        guard Self.eligible(name),!data.isEmpty,data.count<=2*1024*1024 else{return}
        let key=Self.key(name);versions[key]=UUID()
        var state=ArtistPhotoState();state.readAt=Date();state.checkedAt=Date()
        _=try? store.cacheArtwork(data,key:key)
        try? store.write(state,name:OfflineStore.digest(key))
    }
    public func refresh(_ name:String,client:CloudClient,profile:Bool)async->Data?{
        guard Self.eligible(name) else{return nil}
        let key=Self.key(name),stateName=OfflineStore.digest(key)
        // Three bounded reads at a time; coalesce by artist. Cancel while queued
        // when a view disappears instead of flooding the worker from Universe.
        while active.count>=3 || active.contains(key){
            do{try await Task.sleep(for:.milliseconds(200))}catch{return cached(name)}
        }
        guard !Task.isCancelled else{return cached(name)}
        active.insert(key);defer{active.remove(key)}
        let versionToken=versions[key]
        var state=(try? store.read(ArtistPhotoState.self,name:stateName)) ?? ArtistPhotoState()
        let old=cached(name)
        let automatic=profile && state.requiresProviderCheck()
        guard automatic || state.requiresSharedRead() else{return old}
        if automatic{state.checkedAt=Date()}
        state.readAt=Date()
        // Persist the daily check before requesting, so repeated navigation
        // cannot trigger a provider stampede even with intermittent network.
        do{try store.write(state,name:stateName)}catch{return old}
        do{
            let answer=try await client.artistPhoto(name:name,automatic:automatic,version:automatic && old != nil ? state.version:nil)
            try Task.checkCancellation()
            guard versions[key]==versionToken else{return cached(name)}
            switch answer{
            case .missing,.unchanged:return old
            case .photo(let data,let version):
                _=try store.cacheArtwork(data,key:key)
                state.version=version;try store.write(state,name:stateName)
                return data
            }
        }catch{return old}
    }
}
