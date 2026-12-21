import XCTest
@testable import NoiseCore

final class AutomaticDownloadsTests:XCTestCase{
    private func song(_ id:String,artist:String="Artist",album:String="Album")->Track{
        Track(id:id,title:id,artist:artist,album:album,duration:180,sources:["96":"r2:\(id).mp3"])
    }
    func testPlaylistAutomaticRuleUsesSharedBooleanAndDurableQueue(){
        let a=song("a"),b=song("b")
        var library=LibrarySnapshot()
        library.apply(LibraryOperation(.createPlaylist,target:"list",text:"Offline"))
        library.apply(LibraryOperation(.addTracks,target:"list",trackIDs:["a","a","b"]))
        library.apply(LibraryOperation(.playlistAutomatic,target:"list",flag:true))
        XCTAssertEqual(library.playlists.first?.trackIDs,["a","b"])
        XCTAssertEqual(library.playlists.first?.raw["auto"].bool,true)
        let rules=AutomaticDownloads()
        let wanted=rules.wanted(catalog:[a,b],favorites:[],playlistTracks:Set(library.playlists.filter(\.automaticDownload).flatMap(\.trackIDs)))
        var queue=DownloadQueue()
        _=rules.reconcile(queue:&queue,wanted:wanted,have:[],quality:.standard,canFeed:true)
        XCTAssertEqual(queue.jobs.map(\.id),["a","b"])
        library.apply(LibraryOperation(.playlistAutomatic,target:"list",flag:false))
        let removed=rules.reconcile(queue:&queue,wanted:[],have:[],quality:.standard,canFeed:true)
        XCTAssertEqual(removed,Set(["a","b"]))
        XCTAssertTrue(queue.jobs.isEmpty)
    }
    func testRulesSelectVisibleRemoteCatalogWithoutDuplicates(){
        let a=song("a"),b=song("b",artist:"Other")
        var c=song("c",artist:"Guest",album:"Different");c.artists=["Guest","Ártist"]
        var hidden=song("hidden");hidden.visible=false
        let local=Track(id:"local",title:"Local",artist:"Artist",duration:30,localPath:"/tmp/audio")
        var rules=AutomaticDownloads()
        let catalog=[a,b,c,a,hidden,local]
        XCTAssertTrue(rules.wanted(catalog:catalog,favorites:["b"]).isEmpty)
        rules.setRule("album:"+a.albumKey,enabled:true)
        rules.setRule("favorites",enabled:true)
        XCTAssertEqual(rules.wanted(catalog:catalog,favorites:["b"]).map(\.id),["a","b"])
        rules.setRule("artist:"+"Artist".folded,enabled:true)
        XCTAssertEqual(rules.wanted(catalog:catalog,favorites:["b"]).map(\.id),["a","b","c"])
        rules.setAll(true)
        XCTAssertEqual(rules.wanted(catalog:catalog,favorites:[]).map(\.id),["a","b","c"])
    }
    func testBoundedFeedPromotionAndRuleRemoval(){
        let catalog=(0..<12).map{song(String($0))}
        var rules=AutomaticDownloads(),q=DownloadQueue()
        rules.setAll(true)
        _=q.enqueue([catalog[1]],quality:.standard,have:[])
        XCTAssertTrue(rules.reconcile(queue:&q,wanted:catalog,have:["0"],quality:.standard,canFeed:true).isEmpty)
        XCTAssertEqual(q.jobs.count,6)
        XCTAssertFalse(q.jobs.contains{$0.id=="0"})
        XCTAssertEqual(q.jobs.filter{$0.automatic==true}.count,5)
        _=q.enqueue([catalog[2]],quality:.standard,have:[])
        rules.setAll(false)
        XCTAssertEqual(rules.reconcile(queue:&q,wanted:[],have:["0"],quality:.standard,canFeed:true).count,4)
        XCTAssertEqual(q.jobs.map(\.id),["1","2"])
    }
    func testSkipAndFailedQueueArePersistent()throws{
        let a=song("a"),b=song("b");var rules=AutomaticDownloads(),q=DownloadQueue()
        rules.setAll(true);rules.skip("a")
        rules=try JSONDecoder().decode(AutomaticDownloads.self,from:JSONEncoder().encode(rules))
        _=rules.reconcile(queue:&q,wanted:[a,b],have:[],quality:.standard,canFeed:true)
        XCTAssertEqual(q.begin(capacity:1).map(\.id),["b"])
        q.failure("b",message:"network",retryable:false)
        rules.allow("a")
        _=rules.reconcile(queue:&q,wanted:[a,b],have:[],quality:.standard,canFeed:true)
        XCTAssertEqual(q.jobs.map(\.id),["b"])
        q.retry("b")
        _=rules.reconcile(queue:&q,wanted:[a,b],have:[],quality:.standard,canFeed:false)
        XCTAssertEqual(q.jobs.map(\.id),["b"])
        _=rules.reconcile(queue:&q,wanted:[a,b],have:[],quality:.standard,canFeed:true)
        XCTAssertEqual(q.jobs.map(\.id),["b","a"])
    }
    func testOlderManualJobDecodesWithoutAutomaticKey()throws{
        let job=DownloadJob(track:song("a"),source:"r2:a.mp3")
        var payload=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(job)) as? [String:Any])
        payload.removeValue(forKey:"automatic")
        let decoded=try JSONDecoder().decode(DownloadJob.self,from:JSONSerialization.data(withJSONObject:payload))
        XCTAssertNil(decoded.automatic)
    }
}
