import XCTest
@testable import NoiseCore

final class DownloadQueueTests:XCTestCase {
    private func song(_ id:String)->Track{Track(id:id,title:id,artist:"Artist",duration:180,sources:["96":"r2:\(id)-96.mp3","128":"r2:\(id)-128.mp3"])}
    func testQueueDeduplicationQualityAndResume()throws{
        let a=song("a"),b=song("b"),c=song("c")
        var q=DownloadQueue()
        XCTAssertEqual(q.enqueue([a,a,b,c],quality:.standard,have:["c"]),2)
        XCTAssertEqual(q.begin(capacity:1).first?.source,"r2:a-96.mp3")
        var restored=try JSONDecoder().decode(DownloadQueue.self,from:JSONEncoder().encode(q));restored.restored()
        XCTAssertEqual(restored.begin(capacity:2).map(\.id),["a","b"])
        restored.setPaused(true);XCTAssertTrue(restored.begin(capacity:2).isEmpty)
        restored.setPaused(false);XCTAssertEqual(restored.begin(capacity:1,excluding:["a"]).first?.id,"b")
    }
    func testFailureRetriesAtEndAndDoesNotBlockOtherJob(){
        var q=DownloadQueue();_ = q.enqueue([song("a"),song("b")],quality:.high,have:[])
        let now=Date(timeIntervalSince1970:100)
        _=q.begin(capacity:1,now:now)
        q.failure("a",message:"network",retryable:true,now:now)
        XCTAssertEqual(q.begin(capacity:1,now:now).first?.id,"b")
        XCTAssertTrue(q.begin(capacity:1,now:now).isEmpty)
        XCTAssertEqual(q.begin(capacity:1,now:now.addingTimeInterval(10)).first?.id,"a")
        q.failure("a",message:"invalid",retryable:false,now:now)
        XCTAssertEqual(q.jobs.first(where:{$0.id=="a"})?.phase,.failed)
        q.retry("a");XCTAssertEqual(q.begin(capacity:1,now:now).first?.id,"a")
    }
    func testInterruptedTransferKeepsPinnedQualityAndManualPromotion() throws {
        let a=song("a"),b=song("b")
        var q=DownloadQueue()
        _ = q.enqueue([a,b],quality:.standard,have:[],automatic:true)
        let running=q.begin(capacity:1).first!
        XCTAssertEqual(running.source,a.sources["96"])
        q.markPending(a.id)
        _ = q.enqueue([a],quality:.high,have:[],automatic:false)
        XCTAssertEqual(q.jobs.first?.source,a.sources["96"])
        XCTAssertEqual(q.jobs.first?.automatic,false)
        var recovered=try JSONDecoder().decode(DownloadQueue.self,from:JSONEncoder().encode(q))
        recovered.restored()
        recovered.removeCompleted([a.id])
        XCTAssertEqual(recovered.begin(capacity:1).first?.id,b.id)
    }
    func testDigestCompatibilityWithExistingAudioKeys(){
        XCTAssertEqual(OfflineStore.digest(""),"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(OfflineStore.digest("a|r2:a-96.mp3"),"b94d6ddba8d110c77146105b17fc374e79f1b3dd665d1aefc4e2772fe00ec44a")
        XCTAssertEqual(OfflineStore.digest("Nøise · canción"),"9ea4f896fffa071b82633ce857f595ad1879705eeb7536c80597afd12fb5cee2")
    }
    func testOfflineStoreFindsAlternateQualityAndRemovesVariants()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let folder=root.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let a=song("a"),source=a.sources["96"]!
        let file=folder.appendingPathComponent(OfflineStore.digest(a.id+"|"+source)).appendingPathExtension("mp3")
        let store=OfflineStore(root:root)
        XCTAssertTrue(store.downloadedIDs([a,song("b")]).isEmpty)
        try Data([1,2,3]).write(to:file)
        XCTAssertEqual(store.audio(a),file)
        XCTAssertEqual(store.downloadedIDs([a,song("b")]),Set(["a"]))
        try store.removeAudio(a);XCTAssertNil(store.audio(a))
        XCTAssertTrue(store.downloadedIDs([a]).isEmpty)
    }
    func testSpeculativeCacheProtectsPlaybackAndPermanentDownloads()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let permanent=root.appendingPathComponent("audio")
        let cacheRoot=root.appendingPathComponent("playback-cache")
        let cache=cacheRoot.appendingPathComponent("audio")
        for folder in [permanent,cache]{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)}
        let active=cache.appendingPathComponent("playing.mp3"),stale=cache.appendingPathComponent("stale.mp3"),download=permanent.appendingPathComponent("saved.mp3")
        for file in [active,stale,download]{try Data(repeating:1,count:20).write(to:file)}
        let store=OfflineStore(root:cacheRoot)
        XCTAssertTrue(try store.trimAudioCache(to:20,protect:[active]))
        XCTAssertTrue(FileManager.default.fileExists(atPath:active.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:stale.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:download.path))
        XCTAssertFalse(try store.trimAudioCache(to:0,protect:[active]))
    }
}
