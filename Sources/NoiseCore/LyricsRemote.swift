import Foundation

public enum LyricsRemote {
    private static func request(_ url:URL,timeout:Double)async->JSONValue?{
        do{
            let config=URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCache=nil
            config.timeoutIntervalForRequest=timeout;config.timeoutIntervalForResource=timeout
            let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
            defer{session.invalidateAndCancel()}
            var req=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:timeout)
            req.setValue("application/json",forHTTPHeaderField:"Accept")
            let (bytes,response)=try await session.bytes(for:req)
            guard let http=response as? HTTPURLResponse,http.statusCode==200,response.expectedContentLength<=900000 else{return nil}
            var data=Data()
            for try await byte in bytes{
                if data.count>=900000{return nil};data.append(byte)
                if data.count.isMultiple(of:8192){try Task.checkCancellation()}
            }
            return try JSONDecoder().decode(JSONValue.self,from:data)
        }catch{return nil}
    }
    private static func query(_ base:String,track:Track,artist:String,search:Bool=false)->URL?{
        guard var url=URLComponents(string:base)else{return nil}
        url.queryItems=[URLQueryItem(name:"track_name",value:track.title),.init(name:"artist_name",value:artist)]
        if !search {
            url.queryItems?.append(.init(name:"album_name",value:track.album ?? ""))
            url.queryItems?.append(.init(name:"duration",value:String(Int(max(1,min(7200,track.duration)).rounded()))))
        }
        return url.url
    }
    public static func standard(track:Track,preferences:LyricPreferences,client:CloudClient?)async->LyricsDocument?{
        if let client,let worker=try? await client.lyrics(track,preferences:preferences){return worker}
        var best:LyricsDocument?
        var seen=Set<String>()
        let artists=([track.artist]+(track.artists ?? [])).filter{!$0.isEmpty && seen.insert($0.folded).inserted}
        for search in [false,true]{
            for artist in artists.prefix(search ? 2:3){
                if Task.isCancelled{return best}
                guard let url=query("https://lrclib.net/api/"+(search ? "search":"get-cached"),track:track,artist:artist,search:search),
                      let result=await request(url,timeout:3.5),
                      let doc=LyricsDocument.bestMatch(result.array ?? [result],track:track,preferences:preferences)else{continue}
                if doc.rank(preferences:preferences)>(best?.rank(preferences:preferences) ?? 0){best=doc}
                if doc.instrumental || (!doc.lines.isEmpty && (!preferences.preferKanji || doc.japaneseScore==2)){return best}
            }
        }
        return best
    }
    public static func karaoke(track:Track,preferences:LyricPreferences)async->LyricsDocument?{
        guard preferences.karaoke,let url=query("https://www.karalyr.com/api/get",track:track,artist:track.artist),
              let row=await request(url,timeout:3),let doc=LyricsDocument.bestMatch([row],track:track,preferences:preferences,source:.karalyr),
              doc.hasWords || (preferences.preferKanji && doc.japaneseScore>0)else{return nil}
        return doc
    }
    public static func enrich(track:Track,sourceID:String,preferences:LyricPreferences)async->LyricsDocument?{
        guard preferences.wordSync,preferences.standard,sourceID.range(of:#"^\d{1,20}$"#,options:.regularExpression) != nil,
              let url=URL(string:"https://lrclib.net/api/get/"+sourceID),let row=await request(url,timeout:3.5),
              let doc=LyricsDocument.bestMatch([row],track:track,preferences:preferences),doc.hasWords else{return nil}
        return doc
    }
}
