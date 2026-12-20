import XCTest
@testable import NoiseCore
final class ArtistPhotoTests:XCTestCase{
    func testDailyProviderAndPassiveReadAreIndependent(){
        var state=ArtistPhotoState()
        let now=Date(timeIntervalSince1970:100000)
        XCTAssertTrue(state.requiresProviderCheck(now:now))
        state.readAt=now
        XCTAssertFalse(state.requiresSharedRead(now:now))
        XCTAssertTrue(state.requiresProviderCheck(now:now))
        state.checkedAt=now
        XCTAssertFalse(state.requiresProviderCheck(now:now.addingTimeInterval(86399)))
        XCTAssertTrue(state.requiresProviderCheck(now:now.addingTimeInterval(86400)))
        XCTAssertTrue(state.requiresSharedRead(now:now.addingTimeInterval(600)))
        XCTAssertFalse(ArtistPhotoService.eligible("Various Artists"))
        XCTAssertTrue(ArtistPhotoService.eligible("Beyoncé"))
    }
    func testWorkerPhotoResponseRejectsUnpublishedAndOversize()throws{
        let data=Data([1,2,3])
        XCTAssertThrowsError(try ArtistPhotoResponse.decode(status:200,mime:"image/jpeg",cached:false,etag:nil,data:data,previousVersion:nil))
        XCTAssertThrowsError(try ArtistPhotoResponse.decode(status:200,mime:"image/jpeg",cached:true,etag:nil,data:Data(repeating:0,count:2*1024*1024+1),previousVersion:nil))
        XCTAssertThrowsError(try ArtistPhotoResponse.decode(status:204,mime:nil,cached:true,etag:nil,data:Data(),previousVersion:nil))
        if case .unchanged(let version)=try ArtistPhotoResponse.decode(status:204,mime:nil,cached:true,etag:nil,data:Data(),previousVersion:"v1"){XCTAssertEqual(version,"v1")}else{XCTFail()}
        if case .photo(let bytes,let version)=try ArtistPhotoResponse.decode(status:200,mime:"image/jpeg",cached:true,etag:"\"v2\"",data:data,previousVersion:nil){XCTAssertEqual(bytes,data);XCTAssertEqual(version,"v2")}else{XCTFail()}
        if case .missing=try ArtistPhotoResponse.decode(status:404,mime:"text/plain",cached:false,etag:nil,data:Data("artist-photo:not-found".utf8),previousVersion:nil){}else{XCTFail()}
    }
}
