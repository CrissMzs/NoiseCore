import AppKit
import XCTest
import NoiseCore
@testable import NoiseMac

final class NativeQueueLifecycleTests:XCTestCase{
    func testRepeatedNativeQueueMountAndCloseWithLargeQueue()async{
        await MainActor.run{
            _=NSApplication.shared
            let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            defer{try? FileManager.default.removeItem(at:root)}
            let model=AppModel(rootOverride:root)
            let player=model.player
            let tracks=(0..<4096).map{i in
                Track(id:UUID().uuidString,title:"Fixture \(i)",artist:"Fixture Artist",album:"Fixture",duration:180,sources:[:])
            }
            let ids=tracks.map(\.id)
            let snapshot=PlaybackSnapshot(trackIDs:ids,index:2048,position:11,shuffle:false,repeatMode:"off",volume:0.5)
            player.restore(snapshot,tracks:Dictionary(uniqueKeysWithValues:tracks.map{($0.id,$0)}))
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:600),styleMask:[.titled],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            for _ in 0..<8{
                model.toggleQueue()
                XCTAssertTrue(model.queueSidebar)
                XCTAssertEqual(model.route,.home)
                let view=NativeQueueTable(model:model)
                window.contentView=view
                view.frame=NSRect(x:0,y:0,width:900,height:600)
                view.needsLayout=true;view.layoutSubtreeIfNeeded()
                XCTAssertEqual(view.presentedRowCount,4096)
                XCTAssertGreaterThan(view.presentedDocumentSize.width,100)
                XCTAssertGreaterThan(view.presentedDocumentSize.height,200_000)
                model.closeQueue()
                XCTAssertFalse(model.queueSidebar)
                view.close()
                window.contentView=NSView(frame:.zero)
                XCTAssertEqual(model.route,.home)
                XCTAssertEqual(player.playbackSnapshot?.trackIDs,ids)
                XCTAssertEqual(player.index,2048)
                XCTAssertEqual(player.position,11)
            }
            window.orderOut(nil);window.close()
            player.stop()
            model.finishPendingStateWrites()
        }
    }
    func testRestoredShuffleAllowsIntelligentContinuationWithoutRestartingCurrent()async{
        await MainActor.run{
            _=NSApplication.shared
            let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            defer{try? FileManager.default.removeItem(at:root)}
            let model=AppModel(rootOverride:root),player=model.player
            let current=Track(id:UUID().uuidString,title:"Current",artist:"A",duration:180)
            let candidates=(0..<8).map{i in
                Track(id:UUID().uuidString,title:"Candidate \(i)",artist:"B",duration:180)
            }
            player.restore(PlaybackSnapshot(trackIDs:[current.id],index:0,position:37,shuffle:true,repeatMode:"off",volume:0.5),tracks:[current.id:current])
            let session=player.playbackSessionID
            player.appendAutomatic(candidates,session:session)
            XCTAssertEqual(player.queue.count,5)
            XCTAssertEqual(player.automaticIDs.count,4)
            XCTAssertEqual(player.track?.id,current.id)
            XCTAssertEqual(player.position,37)
            XCTAssertTrue(player.shuffle)
            XCTAssertEqual(player.index,0)
            player.appendAutomatic(candidates,session:UUID())
            XCTAssertEqual(player.queue.count,5)
            player.stop();model.finishPendingStateWrites()
        }
    }

}
