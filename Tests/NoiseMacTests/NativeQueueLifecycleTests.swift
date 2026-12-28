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
                XCTAssertEqual(model.route,.queue)
                let view=NativeQueueTable(model:model)
                window.contentView=view
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(view.presentedRowCount,4096)
                model.closeQueue()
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
}
