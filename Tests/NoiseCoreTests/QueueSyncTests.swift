import XCTest
@testable import NoiseCore

final class QueueSyncTests:XCTestCase{
    private let a="10000000-0000-0000-0000-000000000001"
    private let b="10000000-0000-0000-0000-000000000002"
    func testReplicaPollStartsDueAndWakeIsSafe()async{
        await MainActor.run{
            let replica=QueueReplica()
            XCTAssertTrue(replica.isPollDue(room:nil))
            XCTAssertTrue(replica.isPollDue(room:"room"))
            replica.reset();replica.wake()
            XCTAssertTrue(replica.isPollDue(room:nil))
        }
    }
    func testCatalogQueuePreservesDuplicatesAndIndex(){
        let source=PlaybackSnapshot(trackIDs:["local:one",a,b,a,"local:two"],index:3,position:17,shuffle:true,repeatMode:"all",volume:0.5,originPlaylist:"playlist")
        guard let state=QueueState(source)else{return XCTFail("missing queue")}
        XCTAssertEqual(state.ids,[a,b,a]);XCTAssertEqual(state.index,2)
        XCTAssertEqual(QueueState(state.raw),state)
        XCTAssertEqual(state.aligned(to:a,position:80)?.index,2)
        XCTAssertEqual(state.aligned(to:b,position:25)?.index,1)
        XCTAssertEqual(state.snapshot(volume:0.25).volume,0.25)
        XCTAssertEqual(state.snapshot().originPlaylist,"playlist")
        XCTAssertEqual(state.snapshot(updatedMS:123).queueUpdatedMS,123)
        XCTAssertNil(QueueState(PlaybackSnapshot(trackIDs:["local"],index:0,position:0,shuffle:false,repeatMode:"off",volume:1)))
    }
    func testRestoreSameOrderPreservesLocalRadioMetadata(){
        let local=PlaybackSnapshot(trackIDs:[a,b],index:1,position:17,shuffle:false,repeatMode:"off",volume:1,automaticIDs:[b],autoplayAnchorID:a)
        guard let remote=QueueState(local) else{return XCTFail("missing queue")}
        let restored=remote.snapshot(preserving:local)
        XCTAssertEqual(restored.automaticIDs,[b]);XCTAssertEqual(restored.autoplayAnchorID,a)
        let other=PlaybackSnapshot(trackIDs:[b,a],index:0,position:0,shuffle:false,repeatMode:"off",volume:1)
        XCTAssertNil(remote.snapshot(preserving:other).automaticIDs)
    }
    func testReadOnlyWireAndOrderChanges(){
        let state=QueueState(PlaybackSnapshot(trackIDs:[a,b],index:0,position:0,shuffle:false,repeatMode:"off",volume:1))!
        let row:JSONValue = .object(["revision":.number(3),"state":state.raw,"writer":.string(a),"active_device":.string(b),"conflict":.bool(true)])
        let response=try! QueueSyncResponse(row)
        XCTAssertEqual(response.revision,3);XCTAssertEqual(response.state,state);XCTAssertEqual(response.activeDevice,b);XCTAssertTrue(response.conflict)
        XCTAssertFalse(state.changed(QueueState(state.snapshot(position:3))))
        XCTAssertTrue(state.changed(QueueState(state.snapshot(position:12))))
        XCTAssertNil(QueueState(.object(["track_ids":.array([.string(a)]),"index":.number(7)])))
    }
    func testCoverWebKeyframes(){
        let outgoing=CoverFlipFrame.sample(0.16,incoming:false,back:false,width:300)
        XCTAssertEqual(outgoing.scale,0.86,accuracy:0.0001)
        XCTAssertEqual(CoverFlipFrame.sample(0.419,incoming:false,back:false,width:300).angle,-89.8,accuracy:0.001)
        XCTAssertEqual(CoverFlipFrame.sample(0.42,incoming:false,back:false,width:300).opacity,0)
        let incoming=CoverFlipFrame.sample(0.42,incoming:true,back:false,width:300)
        XCTAssertEqual(incoming.angle,90);XCTAssertEqual(incoming.opacity,1)
        XCTAssertEqual(CoverFlipFrame.sample(0.68,incoming:true,back:true,width:300).scale,1.018,accuracy:0.001)
        XCTAssertEqual(CoverFlipFrame.sample(1,incoming:true,back:true,width:300).scale,1)
        XCTAssertEqual(CoverFlipFrame.sample(1,incoming:true,back:true,width:300).blur,0)
    }
    func testIndependentBackingSurvivesLeadGap(){
        let first=LyricLine(id:0,time:1,text:"Demo A",end:2,role:.lead)
        let backing=LyricLine(id:1,time:1.5,text:"Demo B",end:5,role:.background)
        let next=LyricLine(id:2,time:4,text:"Demo C",end:6,role:.lead)
        let timeline=LyricVoiceTimeline(LyricPresentation.grouped([first,backing,next]))
        XCTAssertEqual(timeline.active(at:3).map(\.text),["Demo B"])
        XCTAssertEqual(timeline.active(at:4.5).map(\.text),["Demo B"])
        XCTAssertTrue(timeline.active(at:5).isEmpty)
    }
}
