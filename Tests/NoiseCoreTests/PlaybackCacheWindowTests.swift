import XCTest
@testable import NoiseCore

final class PlaybackCacheWindowTests:XCTestCase{
    func testWindowSlidesByOne(){
        let third=PlaybackCacheWindow(count:8,index:2)
        XCTAssertEqual(third.retained,[0,1,2,3,4])
        XCTAssertEqual(third.priority(),[3,4,2,1,0])
        let fourth=PlaybackCacheWindow(count:8,index:3)
        XCTAssertEqual(fourth.retained,[1,2,3,4,5])
        XCTAssertEqual(fourth.priority(),[4,5,3,2,1])
        XCTAssertEqual(Set(third.retained).subtracting(fourth.retained),[0])
        XCTAssertEqual(Set(fourth.retained).subtracting(third.retained),[5])
    }
    func testEdgesAndRepeat(){
        XCTAssertEqual(PlaybackCacheWindow(count:5,index:0).retained,[0,1,2])
        XCTAssertEqual(PlaybackCacheWindow(count:5,index:1).retained,[0,1,2,3])
        XCTAssertEqual(PlaybackCacheWindow(count:5,index:4).retained,[2,3,4])
        XCTAssertEqual(PlaybackCacheWindow(count:5,index:4,repeatAll:true).priority(),[0,1,4,3,2])
        XCTAssertEqual(PlaybackCacheWindow(count:1,index:0,repeatAll:true).retained,[0])
        XCTAssertEqual(PlaybackCacheWindow(count:2,index:1,repeatAll:true).retained,[0,1])
        XCTAssertEqual(PlaybackCacheWindow(count:0,index:0).priority(),[])
        XCTAssertEqual(PlaybackCacheWindow(count:3,index:4).retained,[])
        XCTAssertEqual(PlaybackCacheWindow(count:8,index:2).priority(currentFirst:true),[2,3,4,1,0])
    }
    func testPrunesExactWindowAndProtectsActiveFilesAndDownloads()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let permanent=OfflineStore(root:root)
        let cache=OfflineStore(root:root.appendingPathComponent("playback-cache"))
        let rows=(0..<6).map{Track(id:"song-\($0)",title:"Test \($0)",artist:"Fixture",duration:10,sources:["128":"r2:track-\($0).mp3","96":"r2:track-\($0)-96.mp3"])}
        func make(_ row:Track,_ source:String,_ store:OfflineStore)throws->URL{
            let dir=store.root.appendingPathComponent("audio")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            let file=dir.appendingPathComponent(OfflineStore.digest(row.id+"|"+source)).appendingPathExtension("mp3")
            try Data(repeating:0,count:64).write(to:file)
            return file
        }
        for row in rows{_ = try make(row,row.sources["128"]!,cache)}
        let permanentFirst=try make(rows[0],rows[0].sources["128"]!,permanent)
        // Keep a real current PCM file even if a rapid queue edit moved it out.
        let active=try XCTUnwrap(cache.audio(rows[0]))
        let oldVariant=try make(rows[3],rows[3].sources["96"]!,cache)
        let target=PlaybackCacheWindow(count:rows.count,index:3).retained.map{rows[$0]}
        let ids=try cache.retainPlaybackAudio(target,quality:.high,protect:[active])
        XCTAssertEqual(ids,Set(target.map(\.id)))
        XCTAssertTrue(FileManager.default.fileExists(atPath:active.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:oldVariant.path))
        _=try cache.retainPlaybackAudio(target,quality:.high,protect:[])
        XCTAssertNil(cache.audio(rows[0]))
        XCTAssertNotNil(cache.audio(rows[5]))
        XCTAssertTrue(FileManager.default.fileExists(atPath:permanentFirst.path))
        XCTAssertThrowsError(try permanent.retainPlaybackAudio([],quality:.high,protect:[]))
    }
    func testExistingOtherQualityIsRetained()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("playback-cache")
        defer{try? FileManager.default.removeItem(at:root.deletingLastPathComponent())}
        let cache=OfflineStore(root:root),row=Track(id:"a",title:"Fixture",artist:"Fixture",duration:60,sources:["96":"r2:one.mp3","128":"r2:two.mp3"])
        let directory=root.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let file=directory.appendingPathComponent(OfflineStore.digest(row.id+"|"+row.sources["96"]!)).appendingPathExtension("mp3")
        try Data([0]).write(to:file)
        XCTAssertEqual(try cache.retainPlaybackAudio([row],quality:.high,protect:[]),["a"])
        XCTAssertEqual(cache.audio(row),file)
    }
}
