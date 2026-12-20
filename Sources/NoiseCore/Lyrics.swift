import Foundation

public struct LyricLine: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var time: Double
    public var text: String
    public var end:Double?=nil
    public var words:[LyricWord]?=nil
    public var role:LyricRole?=nil
    public var vocalist:String?=nil
    public var backing:[LyricLine]?=nil
    public var vocalRight:Bool?=nil
    public var endOf:Double{if let end,end>time{return end};return max(time,words?.map(\.end).max() ?? time)}
    public func visible(at position:Double)->Bool{position>=time && position<endOf}
    public init(id:Int,time:Double,text:String,end:Double?=nil,words:[LyricWord]?=nil,role:LyricRole?=nil,vocalist:String?=nil,backing:[LyricLine]?=nil,vocalRight:Bool?=nil){
        self.id=id;self.time=time;self.text=text;self.end=end;self.words=words;self.role=role;self.vocalist=vocalist;self.backing=backing;self.vocalRight=vocalRight
    }
}
public struct LyricsDocument: Codable, Equatable, Sendable {
    public var lines: [LyricLine]
    public var plain: String
    public var instrumental: Bool
    public var source:LyricProvider?
    public var sourceID:String?
    public init(lines: [LyricLine] = [], plain: String = "", instrumental: Bool = false,source:LyricProvider?=nil,sourceID:String?=nil) {
        self.lines = lines; self.plain = plain; self.instrumental = instrumental;self.source=source;self.sourceID=sourceID
    }
    public var hasWords:Bool{lines.contains{$0.words?.isEmpty==false}}
    public var hasText:Bool{!plain.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || lines.contains{!$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}}
    public var japaneseScore:Int{
        let text=lines.map(\.text).joined(separator:"\n")+"\n"+plain
        guard text.range(of:#"[\p{Hiragana}\p{Katakana}]"#,options:.regularExpression) != nil else{return 0}
        return text.range(of:#"\p{Han}"#,options:.regularExpression) != nil ? 2:1
    }
    public func rank(preferences:LyricPreferences)->Int{
        let quality=hasWords && preferences.wordSync ? 5:(!lines.isEmpty ? 3:hasText ? 1:instrumental ? 2:0)
        return quality+(preferences.preferKanji ? japaneseScore*10:0)
    }
    public static func parse(_ text: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let offsetPattern = try! NSRegularExpression(pattern: #"(?i)\[offset:([+-]?\d+)\]"#)
        let nsText = text as NSString
        let offset = offsetPattern.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)).flatMap {
            Double(nsText.substring(with: $0.range(at: 1)))
        } ?? 0
        var rows: [(Double, String)] = []
        for line in text.components(separatedBy: .newlines) {
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let lyric = ns.substring(from: NSMaxRange(last.range)).replacingOccurrences(of:#"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#,with:"",options:.regularExpression).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                guard seconds < 60 else { continue }
                let fraction = match.range(at: 3).location == NSNotFound ? "" : ns.substring(with: match.range(at: 3))
                let decimal = fraction.isEmpty ? 0 : (Double("0." + fraction) ?? 0)
                rows.append((max(0, minutes * 60 + seconds + decimal + offset / 1000), lyric))
            }
        }
        let ordered=rows.enumerated().sorted{$0.element.0==$1.element.0 ? $0.offset<$1.offset:$0.element.0<$1.element.0}
        var lines:[LyricLine]=[]
        for row in ordered{
            let (time,text)=row.element
            if let last=lines.last,abs(last.time-time)<0.001 {
                if !text.isEmpty,text != last.text{lines[lines.count-1].text=[last.text,text].filter{!$0.isEmpty}.joined(separator:"\n")}
            }else if lines.count<4000{lines.append(LyricLine(id:lines.count,time:time,text:text))}
        }
        return lines
    }
    public func activeIndex(at time: Double) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi { let mid = (lo + hi) / 2; if lines[mid].time <= time { lo = mid + 1 } else { hi = mid } }
        return lo > 0 ? lo - 1 : nil
    }
    public static func bestMatch(_ rows:[JSONValue],track:Track,preferences:LyricPreferences=LyricPreferences(),source:LyricProvider = .lrclib)->LyricsDocument?{
        func titleKey(_ text:String)->String{
            text.folded.replacingOccurrences(of:"[’‘]",with:"'",options:.regularExpression)
                .replacingOccurrences(of:#"\s*[\[(]\s*(?:feat\.?|ft\.?|featuring)\s+.*?[\])]\s*$"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"\s+(?:feat\.?|ft\.?|featuring)\s+.+$"#,with:"",options:.regularExpression)
                .replacingOccurrences(of:#"\s*\.+$"#,with:"",options:.regularExpression).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let title=titleKey(track.title),album=(track.album ?? "").folded.trimmingCharacters(in:.whitespacesAndNewlines)
        let credits=Set(([track.artist]+(track.artists ?? [])).map{$0.folded.trimmingCharacters(in:.whitespacesAndNewlines)})
        let ranked=rows.compactMap{row -> (rank:Int,score:Int,difference:Double,doc:LyricsDocument)? in
            guard !title.isEmpty,let remoteTitle=row["trackName"].string,titleKey(remoteTitle)==title,
                  let artist=row["artistName"].string,let duration=row["duration"].number,duration.isFinite,track.duration>0 else{return nil}
            let artistKey=artist.folded.trimmingCharacters(in:.whitespacesAndNewlines)
            let parts=artistKey.replacingOccurrences(of:#"\s+(?:&|and|feat\.?|ft\.?|featuring|x|with)\s+|\s*[,;]\s*|\s+/\s+"#,with:"|",options:.regularExpression).split(separator:"|").map(String.init)
            guard credits.contains(artistKey) || parts.contains(where:{credits.contains($0)})else{return nil}
            let difference=abs(duration-track.duration)
            guard difference<=max(3,track.duration*0.015)else{return nil}
            let remoteAlbum=(row["albumName"].string ?? "").folded
            guard album.isEmpty || ["sencillos","sencillo"].contains(album) || remoteAlbum.isEmpty || remoteAlbum==album else{return nil}
            let rich=preferences.wordSync ? RichLyrics.lines(row):[]
            let lines=rich.isEmpty ? parse(row["syncedLyrics"].string ?? ""):rich
            let remoteID=row["id"].string ?? row["id"].number.flatMap{value in value.isFinite && value>=0 && value<Double(Int64.max) ? String(Int64(value)):nil}
            let doc=LyricsDocument(lines:lines,plain:String((row["plainLyrics"].string ?? "").prefix(65000)),instrumental:row["instrumental"].bool ?? false,source:source,sourceID:remoteID)
            guard doc.instrumental || doc.hasText else{return nil}
            let score=(!album.isEmpty && remoteAlbum==album ? 10:0)+(difference<=1 ? 3:0)
            return (doc.rank(preferences:preferences),score,difference,doc)
        }
        return ranked.max{a,b in if a.rank != b.rank{return a.rank<b.rank};if a.score != b.score{return a.score<b.score};return a.difference>b.difference}?.doc
    }
}
