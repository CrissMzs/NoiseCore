import XCTest
@testable import NoiseCore

final class AutoplayQueuePolicyTests:XCTestCase{
    func testSingleSelectionAndExplicitCollection(){
        XCTAssertTrue(AutoplayQueuePolicy.individualSelection(contextIsIndividual:true,wholeCollection:false,playlist:false))
        XCTAssertFalse(AutoplayQueuePolicy.individualSelection(contextIsIndividual:true,wholeCollection:true,playlist:false))
        XCTAssertFalse(AutoplayQueuePolicy.individualSelection(contextIsIndividual:true,wholeCollection:false,playlist:true))
        XCTAssertFalse(AutoplayQueuePolicy.individualSelection(contextIsIndividual:false,wholeCollection:false,playlist:false))
    }
    func testRollingRadioWindowDoesNotReplaceManualCollection(){
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:true,flow:false,repeatOff:true,moments:false,manualUpcoming:false,playableUpcoming:0),16)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:true,flow:false,repeatOff:true,moments:false,manualUpcoming:false,playableUpcoming:4),12)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:true,flow:false,repeatOff:true,moments:false,manualUpcoming:false,playableUpcoming:6),0)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:true,flow:false,repeatOff:true,moments:false,manualUpcoming:true,playableUpcoming:1),0)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:false,flow:false,repeatOff:true,moments:false,manualUpcoming:false,playableUpcoming:0),0)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:true,flow:false,repeatOff:false,moments:false,manualUpcoming:false,playableUpcoming:0),0)
        XCTAssertEqual(AutoplayQueuePolicy.needed(enabled:false,flow:true,repeatOff:true,moments:false,manualUpcoming:false,playableUpcoming:0),16)
    }
    func testSparseMetadataFallbackUsesEvidenceAndRejectsConflict(){
        func track(_ id:String,_ artist:String,_ genre:String?,_ language:String)->Track{
            var t=Track(id:id,title:id,artist:artist,album:"Album",duration:180,sources:["128":"test.mp3"])
            if let genre{t.genres=[genre]}
            var meta=TrackAudioMetadata();meta.language=language;t.audioMetadata=meta
            return t
        }
        let root=track("root","A",nil,"es"),same=track("same","A",nil,"es"),liked=track("liked","B",nil,"es"),wrong=track("wrong","A",nil,"en")
        let graph=DiscoveryGraph(catalog:[root,same,liked,wrong])
        let selected=graph.autoplayFallback(anchor:root,stats:[],favorites:["liked","wrong"],recent:[],blocked:[],queue:[],tuning:AutoplayTuning(),limit:16)
        XCTAssertEqual(Set(selected.map(\.id)),["same","liked"])
        var strict=AutoplayTuning();strict.genreSimilarity=100
        XCTAssertTrue(graph.autoplayFallback(anchor:root,stats:[],favorites:["liked"],recent:[],blocked:[],queue:[],tuning:strict,limit:16).isEmpty)
        XCTAssertFalse(graph.autoplayFallback(anchor:root,stats:[],favorites:["liked"],recent:[],blocked:["liked"],queue:[],tuning:AutoplayTuning(),limit:16).contains{$0.id=="liked"})
    }
}
