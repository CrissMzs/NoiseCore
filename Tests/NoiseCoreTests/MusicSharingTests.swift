import XCTest
@testable import NoiseCore
final class MusicSharingTests:XCTestCase{
    func testPlaylistCodeMatchesPWA(){
        XCTAssertEqual(PlaylistShareCode.normalize("snr-abcd-efgh-jkmn-pqrs"),"SNR-ABCD-EFGH-JKMN-PQRS")
        XCTAssertEqual(PlaylistShareCode.normalize("abcd efgh jkmo pqrI"),"SNR-ABCD-EFGH-JKM0-PQR1")
        XCTAssertNil(PlaylistShareCode.normalize("SNR-ABCD-EFGH-JKMU-PQRS"))
        XCTAssertNil(PlaylistShareCode.normalize("https://example.com"))
    }
    func testGuestLinkScopeAndExpiration()throws{
        let id=UUID().uuidString.lowercased(),now=Date(timeIntervalSince1970:1000)
        let origin=URL(string:"https://demo.workers.dev/guest-song-link")!
        func value(_ host:String,_ expiration:Double,_ token:String)->JSONValue{
            .object(["url":.string("https://"+host+"/guest-song?token="+token),"expires":.number(expiration)])
        }
        let valid=value("demo.workers.dev",87400,id+".signature")
        XCTAssertEqual(try GuestSongLink(raw:valid,worker:origin,trackID:id,now:now).expires.timeIntervalSince1970,87400)
        XCTAssertThrowsError(try GuestSongLink(raw:value("evil.example",87400,id+".signature"),worker:origin,trackID:id,now:now))
        XCTAssertThrowsError(try GuestSongLink(raw:value("demo.workers.dev",90000,id+".signature"),worker:origin,trackID:id,now:now))
        XCTAssertThrowsError(try GuestSongLink(raw:value("demo.workers.dev",87400,"different.signature"),worker:origin,trackID:id,now:now))
    }
    func testSharedPlaylistIsOnlyAnExplicitPreview()throws{
        let id=UUID().uuidString
        let result=try SharedPlaylist(raw:.object(["playlist":.object(["name":.string("Public"),"tracks":.array([.string(id),.string(id),.string("local")])])]))
        XCTAssertEqual(result.trackIDs,[id])
        XCTAssertThrowsError(try SharedPlaylist(raw:.object(["unavailable":.bool(true)])))
    }
}
