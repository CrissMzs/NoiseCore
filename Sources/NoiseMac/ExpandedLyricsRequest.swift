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

    private static func voiceCount(_ document:LyricsDocument?)->Int{
        document?.lines.reduce(0){count,line in
            let tagged=line.role == .background || line.role == .parallel || line.role == .chorus
            let words=line.words?.filter{$0.role == .background || $0.role == .parallel}.count ?? 0
            return count+(tagged ? 1:0)+(line.backing?.count ?? 0)+words
        } ?? 0
    }
    /// Called only by a detached utility task. Results are streamed as they
    /// arrive. The native view owns a separate deadline and never awaits us.
    func run(deliver:@escaping @Sendable (ExpandedLyricPage)async->Void)async {
        guard !Task.isCancelled else{return}
        let saved=try? store.read(LyricsDocument.self,name:downloadKey)
        let local=saved==nil ? sidecar():nil
        // A local ordinary LRC appears immediately but does not prevent a
        // word-timed provider from upgrading it when online.
        let cached=sessionDocument ?? LyricDiskCache.read(store,trackID:track.id,variant:cacheKey)
        var best=saved ?? local ?? cached
        if let cached,let current=best,cached.rank(preferences:preferences)>current.rank(preferences:preferences){best=cached}
        if best==nil,preferences.effectiveProvider != .karalyr{
            best=try? store.read(LyricsDocument.self,name:"lyrics-"+OfflineStore.digest(track.id))
        }
        if let best,!Task.isCancelled{await deliver(ExpandedLyricPage(best,preferences:preferences,downloaded:saved?.hasText==true))}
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
                let richerVoices=rank==current && rank>0 && Self.voiceCount(candidate)>Self.voiceCount(best)
                if rank>current || richerVoices || (rank==current && rank>0 && candidate.source==prefs.effectiveProvider){
                    best=candidate
                    let page=ExpandedLyricPage(candidate,preferences:prefs,downloaded:saved?.hasText==true)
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
    let document:LyricsDocument
    let downloaded:Bool
    let hasText:Bool
    let rows:[LyricLine]
    let voices:LyricVoiceTimeline
    let plain:[String]
    let instrumental:Bool
    let wordSync:Bool
    init(_ doc:LyricsDocument,preferences:LyricPreferences,downloaded:Bool=false){
        document=doc;self.downloaded=downloaded;hasText=doc.hasText
        let ordered=Self.prepare(doc.lines)
        // Long documents retain explicit secondary voices without a quadratic
        // grouping pass. Ordinary songs use the complete shared vocal grouping.
        let grouped=ordered.count<=400 ? LyricPresentation.grouped(ordered):ordered
        if ordered.count>400{
            let primary=grouped.filter{$0.role != .background && $0.role != .parallel}
            rows=primary.isEmpty ? grouped:primary
        }else{rows=grouped}
        voices=LyricVoiceTimeline(grouped+ordered.filter{!($0.backing ?? []).isEmpty})
        instrumental=doc.instrumental
        wordSync=preferences.wordSync
        plain=rows.isEmpty ? doc.plain.split(separator:"\n",omittingEmptySubsequences:false).prefix(2000).map{String($0.prefix(600))}:[]
    }
    private static func prepare(_ lines:[LyricLine])->[LyricLine]{
        let ordered=Array(lines.prefix(4000)).filter{$0.time.isFinite}.sorted{($0.time,$0.id)<($1.time,$1.id)}
        var nextTimes=[Double?](repeating:nil,count:ordered.count),next:Double?=nil
        for i in ordered.indices.reversed(){
            if i+1<ordered.count,ordered[i+1].time>ordered[i].time+0.001{next=ordered[i+1].time}
            nextTimes[i]=next
        }
        var result:[LyricLine]=[],leadEnd = -Double.infinity
        for (i,raw) in ordered.enumerated(){
            var line=raw
            // Bound the drawing payload, leaving the original document intact for saving.
            line.text=String(raw.text.prefix(1800))
            line.words=raw.words.map{Array($0.prefix(240)).filter{$0.start.isFinite && $0.end.isFinite}}
            line.backing=raw.backing.map{Array($0.prefix(8)).filter{$0.time.isFinite}.map{raw in
                var voice=raw;voice.text=String(raw.text.prefix(1800));voice.words=raw.words.map{Array($0.prefix(240)).filter{$0.start.isFinite && $0.end.isFinite}};voice.backing=nil;return voice
            }}
            // A chorus is a normal sung line unless its real interval is
            // concurrent with an existing lead. Only then is it a second voice.
            if line.role == .chorus,line.time<leadEnd,line.endOf>line.time,line.endOf<=leadEnd{line.role = .parallel}
            let text=line.text.trimmingCharacters(in:.whitespacesAndNewlines)
            if line.role==nil,text.hasPrefix("("),text.hasSuffix(")"){line.role = .background}
            let secondary=line.role == .background || line.role == .parallel
            if secondary,line.endOf<=line.time,let next=nextTimes[i]{line.end=next}
            // The LRC parser merges duplicate timestamps with a newline.
            // Separate simultaneous lines only if no per-word timings exist.
            let parts=line.words?.isEmpty != false ? line.text.split(separator:"\n",omittingEmptySubsequences:true).map(String.init):[]
            if parts.count>1,let end=nextTimes[i],end>line.time,!secondary{
                line.text=parts[0];line.end=max(line.endOf,end);line.role = .lead
                for part in parts.dropFirst().prefix(4){
                    let role:LyricRole=part.trimmingCharacters(in:.whitespaces).hasPrefix("(") ? .background:.parallel
                    result.append(LyricLine(id:result.count,time:line.time,text:part,end:end,role:role))
                }
            }
            // Collect contiguous provider-labelled backing words into one
            // complete voice, instead of showing a separate voice per word.
            if let words=line.words,!words.isEmpty,!secondary{
                var main:[LyricWord]=[],backing=line.backing ?? [],pending:[LyricWord]=[]
                func flush(){
                    guard let first=pending.first,let last=pending.last else{return}
                    let end=pending.map(\.end).max() ?? last.end
                    if end>first.start{
                        backing.append(LyricLine(id:backing.count,time:first.start,text:pending.map(\.text).joined(),end:end,words:pending,role:first.role == .parallel ? .parallel:.background,vocalist:first.vocalist ?? line.vocalist))
                    }else{main+=pending}
                    pending=[]
                }
                for word in words{
                    if word.role == .background || word.role == .parallel{
                        if let prior=pending.last,prior.role != word.role || prior.vocalist != word.vocalist{flush()}
                        pending.append(word)
                    }else{flush();main.append(word)}
                }
                flush()
                if !main.isEmpty,main.count != words.count{
                    line.words=main;line.text=main.map(\.text).joined();line.backing=backing
                }
            }
            if !secondary{leadEnd=max(leadEnd,line.endOf)}
            line.id=result.count;result.append(line)
        }
        return result.sorted{($0.time,$0.id)<($1.time,$1.id)}
    }

}
