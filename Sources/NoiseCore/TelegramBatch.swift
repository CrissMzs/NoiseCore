import Foundation

/// The private store bot can report audio results, unavailable tracks and
/// ordinal captions. Albums finish by verified count; playlists need the
/// explicit Finished protocol. A count is never interpreted as an audio file.
public struct TelegramBatchEvidence:Sendable,Equatable {
    public let expected:Int?
    public let received:Int
    public let missing:Int
    public let finished:Bool
    public let signature:String
    public init(rows:[JSONValue],audioIDs:Set<Int64>,expected:Int?,finished:Bool) {
        var total=expected,done=finished,slots:[String:Bool]=[:],fingerprints:[String]=[]
        for row in rows {
            guard let id=TelegramValue.integer(row["id"]) else{continue}
            let text=Self.text(row)
            let audio=audioIDs.contains(id),absent = !audio && Self.missingTrack(text)
            if let count=Self.total(text),count>0{total=max(total ?? 0,count)}
            if Self.matches(text.trimmingCharacters(in:.whitespacesAndNewlines),"(?i)^(finished|completed|done)[.!]?$"){done=true}
            let ordinal=Self.ordinal(text)
            if let ordinal{total=max(total ?? 0,ordinal.total)}
            if audio || absent {
                let key=ordinal.map{"slot:"+String($0.index)} ?? "message:"+String(id)
                slots[key]=(slots[key] ?? false) || audio
            }
            let body=String(text.prefix(500))
            fingerprints.append(String(id)+"|"+String(audio)+"|"+body)
        }
        self.expected=total;self.finished=done
        received=slots.values.filter{$0}.count;missing=slots.values.filter{!$0}.count
        signature=OfflineStore.digest(fingerprints.sorted().joined(separator:"\n"))
    }
    public func complete(playlist:Bool)->Bool{
        if finished{return true}
        guard !playlist,let expected,expected>0 else{return false}
        return received+missing>=expected
    }
    public static func text(_ row:JSONValue)->String{
        row["content"]["text"]["text"].string ?? row["content"]["caption"]["text"].string ?? ""
    }
    public static func autoButton(_ label:String)->Bool{
        matches(label.trimmingCharacters(in:.whitespacesAndNewlines),"(?i)^(get\\s+all|download\\s+all|all\\s+tracks|obtener\\s+todo|descargar\\s+todo)(?:\\b|$)") && !matches(label,"(?i)\\bzip\\b")
    }
    public static func singleAlbumButton(_ label:String)->Bool{
        matches(label,"^\\d{1,3}:\\d{2}(?::\\d{2})?\\s*\\|\\s*\\S")
    }
    public static func missingTrack(_ text:String)->Bool{
        matches(text,"(?i)\\b(?:no\\s+(?:suitable\\s+|available\\s+|matching\\s+)?alternatives?\\b|(?:could\\s+not|couldn't|cannot|can't|unable\\s+to|failed\\s+to)\\s+(?:find|locate|match)\\s+(?:an?\\s+)?(?:alternative|(?:this\\s+|the\\s+)?(?:track|song))\\b|(?:alternative|track|song)\\s+(?:was\\s+|is\\s+)?not\\s+found\\b|no\\s+(?:matching\\s+)?(?:track|song)\\s+found\\b)")
    }
    private static func matches(_ text:String,_ pattern:String)->Bool{text.range(of:pattern,options:.regularExpression) != nil}
    private static func groups(_ text:String,_ pattern:String)->[String] {
        guard let rule=try? NSRegularExpression(pattern:pattern),let match=rule.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else{return []}
        return (0..<match.numberOfRanges).map{index in Range(match.range(at:index),in:text).map{String(text[$0])} ?? ""}
    }
    private static func total(_ text:String)->Int?{
        let parts=groups(text,"(?im)^\\W*total\\s+(?:tracks|songs)\\s*:\\s*(\\d{1,6})\\b")
        return parts.count==2 ? Int(parts[1]):nil
    }
    private static func ordinal(_ text:String)->(index:Int,total:Int)?{
        let parts=groups(text,"(?i)\\b(?:audio|track|song|canci[oó]n)\\s*(?:#\\s*)?(\\d{1,6})\\s*(?:/|of\\b|de\\b)\\s*(\\d{1,6})\\b")
        guard parts.count==3,let index=Int(parts[1]),let total=Int(parts[2]),index>=1,total>=index else{return nil}
        return (index,total)
    }
}
