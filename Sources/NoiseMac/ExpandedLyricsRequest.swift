import Foundation
import NoiseCore

/// Immutable account-scoped snapshot. The expanded player does not write to
/// AppModel's published lyrics fields or use its SwiftUI sidebar loader.
struct ExpandedLyricsRequest:Sendable {
    let track:Track
    let accountID:String?
    let preferences:LyricPreferences
    let store:OfflineStore
    let retainedStore:OfflineStore
    let stagedStore:OfflineStore
    let manifest:Track?
    let quality:AudioQuality
    let activeKaraoke:URL?
    let sessionDocument:LyricsDocument?
    let offline:Bool
    let cloud:CloudClient?
    var downloadKey:String{"lyric-download-"+OfflineStore.digest(track.id)}
    var cacheKey:String{PlaylistMix.key(track.id,preferences.effectiveProvider.rawValue)+"|\(preferences.wordSync)|\(preferences.preferKanji)"}

    private func sidecar()->LyricsDocument? {
        let url:URL?
        if let path=track.localPath,FileManager.default.fileExists(atPath:path){url=URL(fileURLWithPath:path)}
        else{
            let permanent=store.audio(track) ?? manifest.flatMap{store.audio($0)}
            let retained=retainedStore.audio(track)
            if let activeKaraoke,activeKaraoke==retained || activeKaraoke==permanent{url=activeKaraoke}
            else{url=permanent ?? retained ?? quality.source(for:track).flatMap{stagedStore.audio(track,source:$0) ?? stagedStore.audio(track)}}
        }
        return url.flatMap{LocalLyrics.read(beside:$0)}
    }

    /// Called only by a detached utility task. Results are streamed as they
    /// arrive. The native view owns a separate deadline and never awaits us.
    func run(deliver:@escaping @Sendable (ExpandedLyricPage)async->Void)async {
        guard !Task.isCancelled else{return}
        let saved=try? store.read(LyricsDocument.self,name:downloadKey)
        if saved==nil,let local=sidecar(),!Task.isCancelled{
            await deliver(ExpandedLyricPage(local,preferences:preferences));return
        }
        var best=saved ?? sessionDocument ?? LyricDiskCache.read(store,trackID:track.id,variant:cacheKey)
        if best==nil,preferences.effectiveProvider != .karalyr{
            best=try? store.read(LyricsDocument.self,name:"lyrics-"+OfflineStore.digest(track.id))
        }
        if let best,!Task.isCancelled{await deliver(ExpandedLyricPage(best,preferences:preferences))}
        guard !offline,!Task.isCancelled else{return}
        if let best,(best.instrumental || !preferences.wordSync || best.hasWords),
           (!preferences.preferKanji || best.japaneseScore != 1),
           preferences.effectiveProvider == .auto || best.source==preferences.effectiveProvider{return}
        let prefs=preferences,track=self.track,cloud=self.cloud
        await withTaskGroup(of:LyricsDocument?.self){group in
            if prefs.standard{group.addTask{await LyricsRemote.standard(track:track,preferences:prefs,client:cloud)}}
            if prefs.karaoke{group.addTask{await LyricsRemote.karaoke(track:track,preferences:prefs)}}
            var enriched=Set<String>()
            if prefs.wordSync,prefs.standard,let best,best.source == .lrclib,!best.hasWords,let id=best.sourceID{
                enriched.insert(id);group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}
            }
            while let candidate=await group.next(){
                guard !Task.isCancelled else{group.cancelAll();return}
                guard let candidate else{continue}
                let rank=candidate.rank(preferences:prefs),current=best?.rank(preferences:prefs) ?? 0
                if rank>current || (rank==current && rank>0 && candidate.source==prefs.effectiveProvider){
                    best=candidate
                    let page=ExpandedLyricPage(candidate,preferences:prefs)
                    guard !Task.isCancelled else{group.cancelAll();return}
                    await deliver(page)
                }
                if prefs.wordSync,prefs.standard,candidate.source == .lrclib,!candidate.hasWords,
                   let id=candidate.sourceID,enriched.insert(id).inserted,best?.hasWords != true{
                    group.addTask{await LyricsRemote.enrich(track:track,sourceID:id,preferences:prefs)}
                }
            }
        }
        guard !Task.isCancelled,let best,best.rank(preferences:prefs)>0 else{return}
        // Do not overwrite explicit downloads: the opportunistic cache is separate.
        try? await LyricDiskCache.shared.write(best,disk:store,trackID:track.id,variant:cacheKey)
    }
}

/// Bound the renderable page and avoid quadratic vocal grouping on unusually
/// long documents. Timings remain provider timings, never synthesized.
struct ExpandedLyricPage:Sendable {
    let rows:[LyricLine]
    let voices:LyricVoiceTimeline
    let plain:[String]
    let instrumental:Bool
    let wordSync:Bool
    init(_ doc:LyricsDocument,preferences:LyricPreferences){
        let ordered=Array(doc.lines.prefix(4000)).sorted{($0.time,$0.id)<($1.time,$1.id)}
        rows=ordered.count<=400 ? LyricPresentation.grouped(ordered):ordered
        voices=LyricVoiceTimeline(rows)
        instrumental=doc.instrumental
        wordSync=preferences.wordSync
        plain=rows.isEmpty ? doc.plain.split(separator:"\n",omittingEmptySubsequences:false).prefix(2000).map{String($0.prefix(600))}:[]
    }
}
