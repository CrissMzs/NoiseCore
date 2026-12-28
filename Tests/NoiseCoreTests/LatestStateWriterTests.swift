import Foundation
import XCTest
@testable import NoiseCore

final class LatestStateWriterTests:XCTestCase{
    private final class Values:@unchecked Sendable{
        private let lock=NSLock()
        private var values:[Int]=[]
        func add(_ value:Int){lock.lock();values.append(value);lock.unlock()}
        func read()->[Int]{lock.lock();defer{lock.unlock()};return values}
    }
    func testSlowDiskCoalescesPendingSnapshotsAndFlushesLatest(){
        let writer=LatestStateWriter(),values=Values()
        let entered=DispatchSemaphore(value:0),release=DispatchSemaphore(value:0)
        writer.enqueue(key:"slow"){entered.signal();release.wait()}
        XCTAssertEqual(entered.wait(timeout:.now()+2),.success)
        for number in 0..<1000{writer.enqueue(key:"playback"){values.add(number)}}
        writer.enqueue(key:"listening"){values.add(1001)}
        release.signal();writer.finish()
        XCTAssertEqual(values.read(),[999,1001])
    }
}
