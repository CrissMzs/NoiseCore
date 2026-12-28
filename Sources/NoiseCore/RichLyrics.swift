import Foundation

public enum LyricProvider:String,Codable,CaseIterable,Identifiable,Sendable{
    case auto,lrclib,karalyr
    public var id:String{rawValue}
    public var label:String{switch self{case .auto:return "Automático";case .lrclib:return "LRCLIB";case .karalyr:return "Karalyr"}}
}
public struct LyricPreferences:Codable,Equatable,Sendable {
    public var wordSync=true,preferKanji=true
    public var provider:LyricProvider = .auto
    public init(){}
    public var effectiveProvider:LyricProvider{wordSync ? provider:.lrclib}
    public var standard:Bool{effectiveProvider != .karalyr}
    public var karaoke:Bool{wordSync && effectiveProvider != .lrclib}
}
public enum LyricRole:String,Codable,Sendable{
    case lead,parallel,background,chorus
    init?(raw:JSONValue){
        if raw["isBackground"].bool==true,raw["role"].string==nil{self = .background;return}
        switch (raw["role"].string ?? "").lowercased().trimmingCharacters(in:.whitespacesAndNewlines){
        case "lead","main","primary":self = .lead
        case "duet","parallel","secondary":self = .parallel
        case "background","backing","bg","x-bg","ad-lib","ad_lib","ad lib","adlib":self = .background
        case "chorus","refrain":self = .chorus
        default:return nil
        }
    }
}
public struct LyricWord:Codable,Equatable,Sendable{
    public var text:String,start:Double,end:Double,role:LyricRole?
    public var vocalist:String?
    public func progress(at time:Double)->Double{
        if time<start{return 0}
        if end<=start{return 1}
        return MixPlan.clamp((time-start)/(end-start),0,1)
    }
}
public enum RichLyrics {
    private static func time(_ v:JSONValue)->Double?{
        guard case .number(let n)=v,n.isFinite,(0...7_200_000).contains(n) else{return nil};return n/1000
    }
    private static func vocalist(_ v:JSONValue)->String?{
        let name=v["vocalist"].string ?? v["vocalist"].array?.first?.string
        return name.flatMap{$0.count<=100 ? $0:nil}
    }
    public static func normalize(_ raw:[JSONValue])->[LyricLine]{
        guard raw.count<=4000 else{return []}
        var lines:[LyricLine]=[],chars=0,wordCount=0
        for row in raw{
            guard let start=time(row["start_ms"]),let text=row["text"].string,text.count<=2000 else{return []}
            chars+=text.count;guard chars<=65000 else{return []}
            let end=time(row["end_ms"]).flatMap{$0>=start ? $0:nil}
            var line=LyricLine(id:lines.count,time:start,text:text.replacingOccurrences(of:"\r",with:""),end:end,role:LyricRole(raw:row),vocalist:vocalist(row))
            if let words=row["words"].array,!words.isEmpty,words.count<=200{
                var valid=true,last=start-0.25,parts:[LyricWord]=[]
                for (i,word) in words.enumerated(){
                    wordCount+=1
                    guard wordCount<=30000,let s=time(word["start_ms"]),let t=word["text"].string,!t.isEmpty,t.count<=500,s>=last,
                          end.map({s<=$0+0.25}) != false else{valid=false;break}
                    let next=i+1<words.count ? time(words[i+1]["start_ms"]):nil
                    let e=time(word["end_ms"]) ?? next ?? end ?? s
                    guard e>=s,e<=7200 else{valid=false;break}
                    parts.append(LyricWord(text:t.replacingOccurrences(of:"\r",with:""),start:s,end:e,role:LyricRole(raw:word),vocalist:vocalist(word)));last=s
                }
                if valid,parts.map(\.text).joined()==line.text{line.words=parts}
            }
            lines.append(line)
        }
        return lines.sorted{($0.time,$0.id)<($1.time,$1.id)}.enumerated().map{i,line in var line=line;line.id=i;return line}
    }
    private static func scalar(_ raw:String)->JSONValue?{
        let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if trimmed.hasPrefix("'"){
            guard trimmed.hasSuffix("'"),trimmed.count>=2 else{return nil}
            return .string(String(trimmed.dropFirst().dropLast()).replacingOccurrences(of:"''",with:"'"))
        }
        if trimmed.hasPrefix("\""){
            guard let data=trimmed.data(using:.utf8),let text=try? JSONDecoder().decode(String.self,from:data)else{return nil};return .string(text)
        }
        if trimmed=="true"{return .bool(true)}
        if trimmed=="false"{return .bool(false)}
        if trimmed=="null" || trimmed=="~"{return .null}
        if trimmed.hasPrefix("["){
            guard trimmed.hasSuffix("]") else{return nil}
            let pieces=trimmed.dropFirst().dropLast().split(separator:",")
            return .array(pieces.compactMap{scalar(String($0))})
        }
        if let number=Double(trimmed),number.isFinite{return .number(number)}
        guard !trimmed.hasPrefix("{"),!trimmed.hasPrefix("|"),!trimmed.hasPrefix(">") else{return nil}
        return .string(trimmed)
    }
    /// Deliberately limited Lyricsfile 1.0/1.1 YAML mapping/sequence decoder.
    /// No tags, aliases, executable objects, multiline scalars or invented
    /// timing. Unsupported syntax falls back to structured JSON/LRC.
    public static func lyricsfile(_ raw:String)->[LyricLine]{
        guard raw.utf8.count<=400000,
            raw.range(of:#"(?:^|[\s\[{,:])(?:[&*][\w-]+|!![\w:.-]+)(?=$|[\s\]},])"#,options:.regularExpression)==nil else{return []}
        var version:String?,inLines=false,lineIndent:Int?,wordsIndent:Int?,wordIndent:Int?
        var rows:[JSONValue]=[],row:[String:JSONValue]=[:],words:[JSONValue]=[],word:[String:JSONValue]=[:]
        func flushWord(){if !word.isEmpty{words.append(.object(word));word=[:]}}
        func flushLine(){flushWord();if !row.isEmpty{if !words.isEmpty{row["words"] = .array(words)};rows.append(.object(row))};row=[:];words=[];wordsIndent=nil;wordIndent=nil}
        func field(_ content:String,_ target:inout [String:JSONValue])->Bool{
            guard let colon=content.firstIndex(of:":")else{return false}
            let key=String(content[..<colon]).trimmingCharacters(in:.whitespacesAndNewlines)
            guard let value=scalar(String(content[content.index(after:colon)...])) else{return false}
            target[key]=value;return true
        }
        for rawLine in raw.components(separatedBy:.newlines){
            let trimmed=rawLine.trimmingCharacters(in:.whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#"){continue}
            let indent=rawLine.prefix(while:{$0==" "}).count
            guard indent<48,!rawLine.hasPrefix("\t")else{return []}
            if indent==0 && trimmed.hasPrefix("version:"){
                let value=scalar(String(trimmed.dropFirst(8)));version=value?.string ?? value?.number.map{String($0)};continue
            }
            if indent==0 && trimmed.hasPrefix("lines:"){inLines=true;continue}
            guard inLines else{continue}
            if trimmed.hasPrefix("- "){
                if lineIndent==nil{lineIndent=indent}
                if indent==lineIndent{
                    flushLine();guard field(String(trimmed.dropFirst(2)),&row)else{return []}
                    if rows.count>4000{return []}
                }else if let wordsIndent,indent>wordsIndent{
                    flushWord();wordIndent=indent;guard field(String(trimmed.dropFirst(2)),&word)else{return []}
                }else{return []}
            }else if !row.isEmpty{
                if trimmed=="words:"{flushWord();wordsIndent=indent;wordIndent=nil}
                else if let wordIndent,indent>wordIndent{guard field(trimmed,&word)else{return []}}
                else{flushWord();wordsIndent=nil;wordIndent=nil;guard field(trimmed,&row)else{return []}}
            }
        }
        flushLine();guard version=="1.0" || version=="1.1" else{return []}
        return normalize(rows)
    }
    private static let prefix=try! NSRegularExpression(pattern:#"^\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordTag=try! NSRegularExpression(pattern:#"<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>"#)
    private static func stamp(_ match:NSTextCheckingResult,_ ns:NSString)->Double?{
        guard let m=Double(ns.substring(with:match.range(at:1))),let s=Double(ns.substring(with:match.range(at:2))),s<60 else{return nil}
        let fraction=match.range(at:3).location==NSNotFound ? "0":ns.substring(with:match.range(at:3))
        return m*60+s+(Double("0."+fraction) ?? 0)
    }
    public static func enhancedLRC(_ raw:String)->[LyricLine]{
        guard raw.utf8.count<=250000 else{return []}
        let offsetPattern=try! NSRegularExpression(pattern:#"(?im)^\[offset:\s*([+-]?\d+)\]"#)
        let rawNS=raw as NSString
        let offset=(offsetPattern.firstMatch(in:raw,range:NSRange(location:0,length:rawNS.length)).flatMap{Double(rawNS.substring(with:$0.range(at:1)))} ?? 0)/1000
        var rows:[JSONValue]=[]
        func ms(_ value:Double)->JSONValue{.number(max(0,((value+offset)*1000).rounded()))}
        for string in raw.components(separatedBy:.newlines){
            let ns=string as NSString
            guard let p=prefix.firstMatch(in:string,range:NSRange(location:0,length:ns.length)),let base=stamp(p,ns)else{continue}
            let body=ns.substring(from:NSMaxRange(p.range)),bodyNS=body as NSString,span=NSRange(location:0,length:bodyNS.length)
            let tags=wordTag.matches(in:body,range:span)
            var parts:[JSONValue]=[],valid=tags.first.map{bodyNS.substring(to:$0.range.location).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty} ?? false
            var row:[String:JSONValue]=["start_ms":ms(base),"text":.string(wordTag.stringByReplacingMatches(in:body,range:span,withTemplate:""))]
            for (i,tag) in tags.enumerated(){
                let next=i+1<tags.count ? tags[i+1]:nil
                guard let s=stamp(tag,bodyNS)else{valid=false;break}
                let end=next.flatMap{stamp($0,bodyNS)}
                if next != nil,end==nil{valid=false;break}
                let start=NSMaxRange(tag.range),length=(next?.range.location ?? bodyNS.length)-start
                let text=bodyNS.substring(with:NSRange(location:start,length:length))
                if text.isEmpty{continue}
                var word:[String:JSONValue]=["text":.string(text),"start_ms":ms(s)]
                if let end{word["end_ms"]=ms(end)}
                parts.append(.object(word))
            }
            if valid,!parts.isEmpty{row["words"] = .array(parts);if let end=parts.last?["end_ms"].number{row["end_ms"] = .number(end)}}
            if tags.isEmpty{row["text"] = .string(body.trimmingCharacters(in:.whitespaces))}
            rows.append(.object(row))
        }
        return normalize(rows)
    }
    public static func lines(_ row:JSONValue)->[LyricLine]{
        let native=lyricsfile(row["lyricsfile"].string ?? "")
        if native.contains(where:{$0.words?.isEmpty==false}){return native}
        let structured=normalize(row["karalyr"]["payload"]["lines"].array ?? [])
        if structured.contains(where:{$0.words?.isEmpty==false}){return structured}
        let enhanced=enhancedLRC(row["syncedLyrics"].string ?? "")
        return enhanced.contains(where:{$0.words?.isEmpty==false}) ? enhanced:[]
    }
}

public enum LyricPresentation {
    private static func background(_ line:LyricLine)->Bool{
        line.role == .background || (line.role==nil && line.endOf>line.time && line.text.range(of:#"^\s*\([^()]+\)\s*$"#,options:.regularExpression) != nil)
    }
    private static func same(_ a:LyricLine,_ b:LyricLine)->Bool{
        a.time==b.time && a.endOf==b.endOf && a.text==b.text && a.role==b.role && a.vocalist==b.vocalist
    }
    private static func splitInline(_ line:LyricLine)->LyricLine{
        guard !background(line),let words=line.words,!words.isEmpty else{return line}
        var main:[LyricWord]=[],backing:[LyricLine]=[],group:[LyricWord]=[],paren=false
        func flush(){
            guard let first=group.first else{return}
            let end=group.map(\.end).max() ?? first.start
            if end>first.start{backing.append(LyricLine(id:backing.count,time:first.start,text:group.map(\.text).joined(),end:end,words:group,role:.background,vocalist:first.vocalist ?? line.vocalist))}
            else{main+=group};group=[]
        }
        for word in words{
            let t=word.text.trimmingCharacters(in:.whitespacesAndNewlines)
            if word.role == .background{flush();group.append(word);flush();continue}
            if t.hasPrefix("("),!paren{flush();paren=true}
            if paren{group.append(word);if t.hasSuffix(")"){paren=false;flush()}}
            else{main.append(word)}
        }
        if paren{main+=group}else{flush()}
        guard !main.isEmpty,!backing.isEmpty else{return line}
        var result=line;result.words=main;result.backing=backing;return result
    }
    public static func grouped(_ input:[LyricLine])->[LyricLine]{
        if !input.contains(where:{$0.end != nil || $0.words?.isEmpty==false || $0.role != nil}){return input}
        let ordered=input.enumerated().sorted{($0.element.time,$0.offset)<($1.element.time,$1.offset)}.map(\.element)
        var out:[LyricLine]=[],secondary:[LyricLine]=[]
        for original in ordered{
            var line=original
            if line.endOf>line.time{line.end=line.endOf}
            if background(line){line.role = .background;secondary.append(line);continue}
            if line.role == .parallel,line.endOf>line.time{secondary.append(line);continue}
            if let last=out.last,!last.text.isEmpty,!line.text.isEmpty,abs(last.time-line.time)<0.001,line.endOf>line.time,last.endOf>last.time{
                if same(last,line){continue}
                if line.role == .lead,last.role != .lead{
                    var prior=out.removeLast();prior.role = .parallel;secondary.append(prior);out.append(splitInline(line))
                }else{line.role = .parallel;secondary.append(line)}
            }else if let last=out.last,!last.text.isEmpty,!line.text.isEmpty,line.role==nil,line.endOf>line.time,line.time>last.time,line.endOf<=last.endOf,line.text != last.text{
                line.role = .parallel;secondary.append(line)
            }else{out.append(splitInline(line))}
        }
        // Inline backing is also a secondary voice so it follows the next
        // primary line when that actual provider interval extends across it.
        for voice in out.flatMap({$0.backing ?? []}) where !secondary.contains(where:{same($0,voice)}){secondary.append(voice)}
        for voice in secondary{
            let first=out.first{!$0.text.isEmpty && $0.role != .background && $0.time<voice.endOf && $0.endOf>voice.time}
            if first==nil || voice.time<(first?.time ?? 0)-0.001{if !out.contains(where:{same($0,voice)}){out.append(voice)}}
        }
        out.sort{if $0.time != $1.time{return $0.time<$1.time};if $0.role == .background && $1.role != .background{return false};if $1.role == .background && $0.role != .background{return true};return $0.id<$1.id}
        var ids:[String:Int]=[:],reserved=Set<Int>(),next=1
        func singer(_ v:LyricLine)->String{(v.vocalist ?? "").lowercased().trimmingCharacters(in:.whitespacesAndNewlines)}
        func explicit(_ v:LyricLine)->Int?{
            let raw=singer(v)
            let normalized=raw.replacingOccurrences(of:#"^(?:v|singer[-_ ]?|vocalist[-_ ]?|role[-_ ]?)"#,with:"",options:.regularExpression)
            guard let n=Int(normalized),n>0 else{return nil};return n
        }
        for line in out+secondary where line.role != .background{if let n=explicit(line){reserved.insert(n)}}
        func side(_ voice:LyricLine,fallback:Bool=false)->Bool{
            if let n=explicit(voice){return n%2==0}
            let key=singer(voice);if key.isEmpty{return fallback}
            if ids[key]==nil{while reserved.contains(next){next+=1};ids[key]=next;reserved.insert(next);next+=1}
            return (ids[key] ?? 1)%2==0
        }
        // Keep the original background side across every overlapping primary row.
        var backgroundSides:[String:Bool]=[:]
        func voiceID(_ line:LyricLine)->String{
            "\(line.time)|\(line.endOf)|\(line.text)|\(line.vocalist ?? "")"
        }
        return out.enumerated().map{i,raw in
            var line=raw;line.id=i;let right=side(line);line.vocalRight=right
            let end=i+1<out.count ? out[i+1].time:line.endOf
            var backing=line.backing ?? []
            for j in 0..<i where out[j].role != .background && !out[j].text.isEmpty && out[j].endOf>line.time{
                var voice=out[j];voice.role = .parallel;voice.backing=nil
                if !backing.contains(where:{same($0,voice)}){backing.append(voice)}
            }
            for v in secondary where !same(line,v) && v.time<end && v.endOf>line.time && !backing.contains(where:{same($0,v)}){backing.append(v)}
            line.backing=backing.isEmpty ? nil:backing.map{v in
                var voice=v
                if voice.role == .background{
                    let key=voiceID(voice),assigned=backgroundSides[key] ?? right
                    backgroundSides[key]=assigned;voice.vocalRight=assigned
                }else{voice.vocalRight=side(voice,fallback:right)}
                return voice
            }
            return line
        }
    }
    public static func active(_ lines:[LyricLine],position:Double)->Int?{
        var lo=0,hi=lines.count
        while lo<hi{let mid=(lo+hi)/2;if lines[mid].time<=position{lo=mid+1}else{hi=mid}}
        return lo>0 ? lo-1:nil
    }
}

/// Secondary vocals have their own clock. Keep a searchable timeline (not a
/// per-frame scan of the whole lyric document) even when the lead has ended.
public struct LyricVoiceTimeline:Sendable{
    private let voices:[LyricLine],prefixEnd:[Double]
    private static func key(_ v:LyricLine)->String{
        "\(v.time)|\(v.endOf)|\(v.text)|\(v.vocalist ?? "")"
    }
    public init(_ grouped:[LyricLine]){
        var rows:[LyricLine]=[],seen=Set<String>()
        for line in grouped{
            var candidates=line.backing ?? []
            if line.role == .background || line.role == .parallel{candidates.append(line)}
            for var voice in candidates where voice.endOf>voice.time{
                if seen.insert(Self.key(voice)).inserted{voice.backing=nil;rows.append(voice)}
            }
        }
        rows.sort{($0.time,$0.endOf,$0.text)<($1.time,$1.endOf,$1.text)}
        var maximum=0.0,ends:[Double]=[]
        for i in rows.indices{rows[i].id=i;maximum=max(maximum,rows[i].endOf);ends.append(maximum)}
        voices=rows;prefixEnd=ends
    }
    public func active(at position:Double,excluding primary:LyricLine?=nil)->[LyricLine]{
        guard position.isFinite else{return []}
        var lo=0,hi=voices.count
        while lo<hi{let mid=(lo+hi)/2;if voices[mid].time<=position{lo=mid+1}else{hi=mid}}
        var result:[LyricLine]=[],i=lo-1
        let excluded=primary.map(Self.key)
        while i>=0,prefixEnd[i]>position{
            let voice=voices[i]
            if voice.visible(at:position),Self.key(voice) != excluded{result.append(voice)}
            i-=1
        }
        return Array(result.reversed())
    }
}
