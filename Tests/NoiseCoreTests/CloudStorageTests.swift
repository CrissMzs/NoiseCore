import XCTest
@testable import NoiseCore
final class CloudStorageTests:XCTestCase{
    func testStorageAggregationAndProjection()throws{
        func page(bytes:Double,cursor:JSONValue)->JSONValue{
            .object(["bytes":.number(bytes),"standardBytes":.number(bytes),"objects":.number(1),"cursor":cursor,
                     "totals":.object(["audio":.number(bytes),"covers":.number(0),"artists":.number(0),"pending":.number(0),"other":.number(0)])])
        }
        var usage=BucketUsage()
        XCTAssertEqual(try usage.append(page(bytes:4e9,cursor:.string("next"))),"next")
        XCTAssertNil(try usage.append(page(bytes:5e9,cursor:.null)))
        XCTAssertEqual(usage.standardBytes,9_000_000_000)
        XCTAssertEqual(usage.average(songCount:900),10_000_000)
        let projection=try XCTUnwrap(BucketProjection(usage:usage,songCount:900,bySongs:true,increase:200,operationsA:0,operationsB:0))
        XCTAssertEqual(projection.billableGB,1)
        XCTAssertEqual(projection.addedSongs,200)
        XCTAssertEqual(projection.referenceCost,0.015,accuracy:0.000001)
        XCTAssertThrowsError(try usage.append(page(bytes:-1,cursor:.null)))
    }
}
