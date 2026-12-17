import Foundation

public struct LyricLine: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var time: Double
    public var text: String
}
public struct LyricsDocument: Codable, Equatable, Sendable {
    public var lines: [LyricLine]
    public var plain: String
    public var instrumental: Bool
    public init(lines: [LyricLine] = [], plain: String = "", instrumental: Bool = false) {
        self.lines = lines; self.plain = plain; self.instrumental = instrumental
    }
    public static func parse(_ text: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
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
            let lyric = ns.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                guard seconds < 60 else { continue }
                let fraction = match.range(at: 3).location == NSNotFound ? "" : ns.substring(with: match.range(at: 3))
                let decimal = fraction.isEmpty ? 0 : (Double("0." + fraction) ?? 0)
                rows.append((max(0, minutes * 60 + seconds + decimal + offset / 1000), lyric))
            }
        }
        return rows.enumerated().sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }
            .enumerated().map { LyricLine(id: $0.offset, time: $0.element.element.0, text: $0.element.element.1) }
    }
    public func activeIndex(at time: Double) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi { let mid = (lo + hi) / 2; if lines[mid].time <= time { lo = mid + 1 } else { hi = mid } }
        return lo > 0 ? lo - 1 : nil
    }
    public static func bestMatch(_ rows: [JSONValue], track: Track) -> LyricsDocument? {
        let ranked = rows.compactMap { row -> (Double, LyricsDocument)? in
            guard let title = row["trackName"].string, let artist = row["artistName"].string,
                  title.folded == track.title.folded, artist.folded == track.artist.folded else { return nil }
            let difference = abs((row["duration"].number ?? track.duration) - track.duration)
            guard difference <= max(5, track.duration * 0.04) else { return nil }
            let lines = parse(row["syncedLyrics"].string ?? "")
            let doc = LyricsDocument(lines: lines, plain: row["plainLyrics"].string ?? "", instrumental: row["instrumental"].bool ?? false)
            guard doc.instrumental || !doc.lines.isEmpty || !doc.plain.isEmpty else { return nil }
            return (difference + (lines.isEmpty ? 20 : 0), doc)
        }
        return ranked.min(by: { $0.0 < $1.0 })?.1
    }
}
