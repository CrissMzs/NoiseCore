import XCTest
@testable import NoiseCore
final class RichLyricsTests:XCTestCase{
    func testLyricsfilePreservesProviderWordsAndRoles(){
        let rows=RichLyrics.lyricsfile("""
        version: '1.1'
        lines:
          - text: 'Hello world'
            start_ms: 1200
            end_ms: 2800
            role: chorus
            vocalist: v2
            words:
              - text: 'Hello '
                start_ms: 1200
                end_ms: 1900
              - text: world
                start_ms: 1900
                end_ms: 2800
        """)
        XCTAssertEqual(rows.first?.words?.map(\.text),["Hello ","world"])
        XCTAssertEqual(rows.first?.role,.chorus)
        XCTAssertEqual(rows.first?.vocalist,"v2")
        XCTAssertEqual(rows.first?.words?.first?.progress(at:1.55) ?? -1,0.5,accuracy:0.001)
        XCTAssertTrue(RichLyrics.lyricsfile("version: '1.0'\nlines: &alias []").isEmpty)
    }
    func testEnhancedLRCDoesNotInventTimestamps(){
        let rows=RichLyrics.enhancedLRC("[00:12.00]<00:12.00>First <00:12.60>line<00:13.00>\n[00:15.00]Ordinary")
        XCTAssertEqual(rows[0].words?.map(\.text),["First ","line"])
        XCTAssertEqual(rows[0].words?.last?.end,13)
        XCTAssertNil(rows[1].words)
        let invalid=RichLyrics.lyricsfile("version: '1.0'\nlines:\n  - text: wrong\n    start_ms: 0\n    words:\n      - text: other\n        start_ms: 0")
        XCTAssertNil(invalid.first?.words)
    }
    func testBackgroundAndVocalSidesAcrossLeadRows(){
        let lead=LyricLine(id:0,time:0,text:"Lead",end:3,role:.lead,vocalist:"v2")
        let echo=LyricLine(id:1,time:1,text:"Echo",end:6,role:.background)
        let next=LyricLine(id:2,time:4,text:"Next",end:7,role:.lead,vocalist:"v1")
        let grouped=LyricPresentation.grouped([lead,echo,next])
        XCTAssertEqual(grouped.count,2)
        XCTAssertEqual(grouped[0].vocalRight,true)
        XCTAssertEqual(grouped[1].vocalRight,false)
        XCTAssertEqual(grouped[0].backing?.first?.vocalRight,true)
        XCTAssertEqual(grouped[1].backing?.first?.vocalRight,true)
        XCTAssertTrue(grouped[1].backing?.first?.visible(at:5)==true)
        XCTAssertFalse(grouped[1].backing?.first?.visible(at:6)==true)
    }
    func testMatchingRejectsWrongAlbumAndPrefersNativeJapanese(){
        let track=Track(id:"t",title:"Song",artist:"Artist",album:"Album",duration:120)
        func row(_ text:String,_ album:String)->JSONValue{.object(["trackName":.string("Song"),"artistName":.string("Artist"),"albumName":.string(album),"duration":.number(120),"syncedLyrics":.string("[00:01.0]"+text)])}
        XCTAssertNil(LyricsDocument.bestMatch([row("Wrong","Different")],track:track))
        let doc=LyricsDocument.bestMatch([row("Romaji","Album"),row("日々の歌","Album")],track:track)
        XCTAssertEqual(doc?.lines.first?.text,"日々の歌")
        XCTAssertEqual(doc?.japaneseScore,2)
        let data=try! JSONEncoder().encode(doc)
        XCTAssertEqual(try! JSONDecoder().decode(LyricsDocument.self,from:data),doc)
    }
}
