import XCTest
@testable import NoiseCore

final class PlaylistMixTests:XCTestCase {
    func testPairKeyAndLosslessMixJournal() throws {
        let from="a/b", to="b", third="c", key=PlaylistMix.key(from,to)
        XCTAssertEqual(key,"[\"a/b\",\"b\"]")
        let second=PlaylistMix.key(to,third)
        let raw:JSONValue = .object(["id":.string("p"),"name":.string("Playlist"),"tracks":.array([.string(from),.string(to),.string(third)]),"extra":.string("preserve"),"mix":.object(["enabled":.bool(false),"pairs":.object([second:MixPlan().raw])])])
        var snap=LibrarySnapshot(raw:.object(["playlists":.array([raw]),"favorites":.array([])]))
        var plan=MixPlan();plan.duration=12
        snap.apply(LibraryOperation(.mixEnabled,target:"p",flag:true))
        snap.apply(LibraryOperation(.mixPair,target:"p",text:key,mixPlan:plan))
        let edited=try XCTUnwrap(snap.playlists.first)
        XCTAssertTrue(edited.mix.enabled)
        XCTAssertEqual(edited.mix.pairs[key]?.duration,12)
        XCTAssertNotNil(edited.mix.pairs[second])
        XCTAssertEqual(edited.raw["extra"].string,"preserve")
        snap.apply(LibraryOperation(.removeTrack,target:"p",text:from))
        XCTAssertNil(snap.playlists.first?.mix.pairs[key])
        XCTAssertNotNil(snap.playlists.first?.mix.pairs[second])
        snap.apply(LibraryOperation(.removeMixPair,target:"p",text:second))
        XCTAssertTrue(snap.playlists.first?.mix.pairs.isEmpty==true)
    }
    func testCurvePointEditCopyAndLimits() {
        var plan=MixPlan()
        XCTAssertTrue(plan.setPoint(.outVolume,time:0.4,value:0.25))
        XCTAssertTrue(plan.setPoint(.outVolume,time:0.5,value:0.3,old:0.4))
        XCTAssertFalse(plan.outVolume.contains{$0.t==0.4})
        plan.copyVolumeToBass(outgoing:true)
        XCTAssertEqual(plan.outBass.first?.v,0)
        XCTAssertEqual(plan.outBass.last?.v,0)
        XCTAssertEqual(plan.outBass[1].v,-12.6,accuracy:0.000001)
        for i in 1...30{_ = plan.setPoint(.inVolume,time:Double(i)/31,value:0.3)}
        XCTAssertEqual(plan.inVolume.count,24)
        plan.clearInterior(.inVolume);XCTAssertEqual(plan.inVolume.count,2)
    }
    func testChainAndTimeLabels() throws {
        var m=MixPlan()
        m.duration=10;m.outOffset=95;m.inOffset=20
        let p=try m.constrained(outDuration:180,inDuration:160,outgoingFloor:100,followingStart:25)
        XCTAssertGreaterThanOrEqual(p.window(outDuration:180,inDuration:160).outStart,100)
        XCTAssertLessThanOrEqual(p.incomingFloor(p.window(outDuration:180,inDuration:160)),25.00001)
        XCTAssertEqual(MixPlan.parseTime("2:32.25"),152.25)
        XCTAssertNil(MixPlan.parseTime("1:60"))
        XCTAssertEqual(MixPlan.label(152.25),"2:32.25")
    }
    func testSavedPwaPairPlaybackUsesOriginalMark() throws {
        let ids=["a","b","c"]
        let pair=PlaylistMix.key("b","c")
        // A transition saved in the PWA, from 234 of 250 source seconds.
        let raw:JSONValue = .object(["enabled":.bool(true),"pairs":.object([
            pair:.object(["duration":.number(6),"outOffset":.number(10),"inOffset":.number(34),
                          "outRate":.number(1),"inRate":.number(1)])
        ])])
        let mix=PlaylistMix(raw:raw,tracks:ids)
        let plan=try XCTUnwrap(mix.playbackPlan(from:"b",to:"c",tracks:ids))
        let window=plan.window(outDuration:250,inDuration:180)
        XCTAssertEqual(window.outStart,234,accuracy:0.000001)
        XCTAssertEqual(window.inStart,34,accuracy:0.000001)
        XCTAssertEqual(window.duration,6,accuracy:0.000001)
        XCTAssertEqual(mix.playbackPlan(from:"a",to:"b",tracks:ids),MixPlan())
        XCTAssertNil(mix.playbackPlan(from:"b",to:"b",tracks:ids))
        XCTAssertNil(mix.playbackPlan(from:"b",to:"outside",tracks:ids))
        var disabled=mix;disabled.enabled=false
        XCTAssertNil(disabled.playbackPlan(from:"b",to:"c",tracks:ids))
        XCTAssertEqual(disabled.pairs[pair],plan)
        XCTAssertEqual(MixPlan(.object(["duration":.number(0)])).duration,6)
    }
    func testIndexedPairsMatchLegacyJSONAndFastConstraints() throws {
        let ids=(0..<800).map{"track-\($0)"}
        var pairs:[String:JSONValue]=[:]
        for i in 0..<799{
            var plan=MixPlan();plan.duration=Double(1+i%25);plan.inOffset=Double(i%33)
            pairs[PlaylistMix.key(ids[i],ids[i+1])]=plan.raw
        }
        let raw:JSONValue = .object(["enabled":.bool(true),"pairs":.object(pairs)])
        let legacy=PlaylistMix(raw:raw,tracks:ids),index=PlaylistMixPairIndex(raw:raw)
        for i in [0,110,340,798]{
            XCTAssertEqual(index.plan(ids[i],ids[i+1]),legacy.plan(ids[i],ids[i+1]))
        }
        XCTAssertEqual(index.plan(ids[0],ids[4]),MixPlan())
        let escaped=PlaylistMix.key("a/b","b\"c")
        XCTAssertEqual(PlaylistMix.ids(escaped),["a/b","b\"c"])
        let spaced:JSONValue = .object(["pairs":.object(["[\"a\", \"b\"]":MixPlan().raw])])
        XCTAssertEqual(PlaylistMixPairIndex(raw:spaced).storedPlan(key:PlaylistMix.key("a","b")),MixPlan())
        var plan=MixPlan();plan.duration=10;plan.outOffset=130;plan.inOffset=25
        XCTAssertTrue(plan.setPoint(.outVolume,time:0.36,value:0.5))
        let full=try plan.constrained(outDuration:180,inDuration:150,outgoingFloor:80,followingStart:30)
        let fast=try plan.constrainedMarks(outDuration:180,inDuration:150,outgoingFloor:80,followingStart:30)
        XCTAssertEqual(fast,full)
        XCTAssertEqual(fast.outVolume,plan.outVolume)
    }

}
