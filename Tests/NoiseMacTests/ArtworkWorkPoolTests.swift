import AppKit
import XCTest
@testable import NoiseMac

final class ArtworkWorkPoolTests:XCTestCase{
    @MainActor
    func testArtworkLoadsAgainAfterPoolCancellation()async throws{
        let pool=ArtworkWorkPool()
        let first=Task{
            await pool.load("cover"){
                do{try await Task.sleep(for:.seconds(10))}catch{return nil}
                return nil
            }
        }
        try await Task.sleep(for:.milliseconds(50))
        pool.cancelAll()
        pool.setLimit(2)
        let fresh=await pool.load("cover"){NSImage(size:NSSize(width:8,height:8))}
        XCTAssertNotNil(fresh)
        let cancelled=await first.value
        XCTAssertNil(cancelled)
    }
    @MainActor
    func testNewWindowHasSlotsEvenIfOldWorkerIgnoresCancellation()async throws{
        let pool=ArtworkWorkPool()
        pool.setLimit(1)
        let oldStarted=expectation(description:"old worker started")
        let freshFinished=expectation(description:"fresh cover before old worker finishes")
        var oldContinuation:CheckedContinuation<NSImage?,Never>?
        let old=Task{
            await pool.load("cover"){
                await withCheckedContinuation{continuation in
                    oldContinuation=continuation;oldStarted.fulfill()
                }
            }
        }
        await fulfillment(of:[oldStarted],timeout:2)
        pool.cancelAll()
        let fresh=Task{
            let image=await pool.load("cover"){NSImage(size:NSSize(width:8,height:8))}
            freshFinished.fulfill();return image
        }
        await fulfillment(of:[freshFinished],timeout:2)
        oldContinuation?.resume(returning:NSImage(size:NSSize(width:16,height:16)))
        let newImage=await fresh.value,oldImage=await old.value
        XCTAssertEqual(newImage?.size.width,8)
        XCTAssertNil(oldImage)
    }
}
