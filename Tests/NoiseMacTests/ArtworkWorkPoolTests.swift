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
}
