import XCTest
@testable import NoiseCore
final class DNATests: XCTestCase {
    func testWeightsAliasesDecayAndNegativeSignals() throws {
        var liked=Track(id:"a",title:"A",artist:"Beyoncé",duration:200,sources:["128":"a.mp3"])
        liked.genres=["R&B"]
        var related=Track(id:"b",title:"B",artist:"Beyonce",duration:200,sources:["128":"b.mp3"])
        related.genres=["Rhythm and Blues"]
        let unrelated=Track(id:"c",title:"C",artist:"Other",duration:200,sources:["128":"c.mp3"])
        let now=Date(timeIntervalSince1970:0)
        let row:JSONValue = .object(["id":.string("a"),"day":.string("1970-01-01"),"completed":.number(1),"skipped":.number(1),"partial":.number(2),"removedLikes":.number(1)])
        let dna=PersonalDNA(catalog:[liked,related,unrelated],stats:[row],favorites:["a","a"],now:now,timezone:TimeZone(secondsFromGMT:0)!)
        XCTAssertEqual(dna.direct["a"] ?? 0,4.3,accuracy:0.0000001)
        XCTAssertEqual(dna.signalCounts["favorite"],1)
        XCTAssertEqual(dna.explain(liked).song,0.5*tanh(4.3/8),accuracy:0.0000001)
        XCTAssertGreaterThan(dna.explain(related).artist,0)
        XCTAssertGreaterThan(dna.explain(related).genre,0)
        XCTAssertEqual(dna.explain(unrelated).total,0)
        let decay=PersonalDNA(catalog:[liked],stats:[.object(["id":.string("a"),"day":.string("1970-01-01"),"completed":.number(1)])],favorites:[],now:Date(timeIntervalSince1970:90*86400+43200),timezone:TimeZone(secondsFromGMT:0)!)
        XCTAssertEqual(decay.direct["a"] ?? 0,1.5,accuracy:0.0000001)
    }
    func testBlendBoundsAndLegacySignal() {
        let many=(0..<9).map{Track(id:"a\($0)",title:"T",artist:"Artist A",duration:100,sources:["128":"a"])}
        let legacy=Track(id:"legacy",title:"T",artist:"Artist B",duration:100,sources:["128":"b"])
        let local=Track(id:"local",title:"T",artist:"Artist A",duration:100,localPath:"/local")
        let rows:[JSONValue]=[.object(["id":.string("legacy"),"seconds":.number(100),"plays":.number(2)])]
        let catalog=many+[legacy,local]
        let dna=PersonalDNA(catalog:catalog,stats:rows,favorites:many.map(\.id)+[local.id])
        let ids=dna.blendCandidates(catalog)
        XCTAssertEqual(ids.filter{$0.hasPrefix("a")}.count,5)
        XCTAssertTrue(ids.contains("legacy"))
        XCTAssertFalse(ids.contains("local"))
    }
    func testReadyStateAndPrivateIdempotentPlaylist() throws {
        let playlist=UUID().uuidString,track=UUID().uuidString
        let state=try BlendState(.object(["status":.string("ready"),"id":.string(playlist),"tracks":.array([.string(track)])]))
        XCTAssertEqual(state.tracks,[track])
        XCTAssertThrowsError(try BlendState(.object(["status":.string("ready"),"id":.string(playlist),"tracks":.array([])])))
        XCTAssertThrowsError(try BlendState(.object(["status":.string("invited")])))
        let op=LibraryOperation(.createBlend,target:playlist,text:"Blend",trackIDs:[track])
        var snap=LibrarySnapshot()
        snap.apply(op)
        snap.apply(LibraryOperation(.renamePlaylist,target:playlist,text:"Editada"))
        snap.apply(op)
        XCTAssertEqual(snap.playlists.count,1)
        XCTAssertEqual(snap.playlists.first?.name,"Editada")
        XCTAssertEqual(snap.playlists.first?.trackIDs,[track])
        XCTAssertEqual(snap.playlists.first?.isPublic,false)
    }
}
