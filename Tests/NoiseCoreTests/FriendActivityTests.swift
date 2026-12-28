import XCTest
@testable import NoiseCore
final class FriendActivityTests:XCTestCase{
    let uid="10000000-0000-0000-0000-000000000001",friend="10000000-0000-0000-0000-000000000002",track="10000000-0000-0000-0000-000000000003",listen="10000000-0000-0000-0000-000000000004"
    func testActivityPreservesListenAcrossPauseAndResume(){
        var transport=DeviceTransport(track:track,entry:"entry",position:15,duration:100,playing:true)
        let first=FriendPublication.next(transport:transport,previous:nil,makeID:{self.listen})!
        XCTAssertEqual(first.status,.playing);XCTAssertEqual(first.remaining,85);XCTAssertTrue(first.valid)
        transport.position=30
        XCTAssertNil(FriendPublication.next(transport:transport,previous:first))
        transport.playing=false
        let pause=FriendPublication.next(transport:transport,previous:first)!
        XCTAssertEqual(pause.status,.paused);XCTAssertEqual(pause.listen,listen);XCTAssertEqual(pause.remaining,0)
        XCTAssertNil(FriendPublication.next(transport:transport,previous:pause))
        transport.playing=true
        let resume=FriendPublication.next(transport:transport,previous:pause)!
        XCTAssertEqual(resume.listen,listen);XCTAssertEqual(resume.status,.playing)
        let stop=FriendPublication.next(transport:nil,previous:resume)!
        XCTAssertEqual(stop.status,.stopped)
        XCTAssertNil(FriendPublication.next(transport:nil,previous:stop))
        let again=FriendPublication.next(transport:transport,previous:stop,makeID:{self.uid})!
        XCTAssertEqual(again.listen,uid)
    }
    func testExpiryAndNotificationRecipient()throws{
        let raw:JSONValue = .object(["user_id":.string(friend),"listen_id":.string(listen),"track_id":.string(track),"status":.string("playing"),"updated_at":.string("2026-12-20T18:00:00.000Z"),"expires_at":.string("2026-12-20T18:02:00Z")])
        let activity=try XCTUnwrap(FriendActivity(raw))
        XCTAssertTrue(activity.active(at:activity.updated))
        XCTAssertFalse(activity.active(at:activity.expires))
        let notice:JSONValue = .object(["id":.string(listen),"recipient_id":.string(uid),"sender_name":.string("Amigo"),"track_id":.string(track),"created_at":.string("2026-12-20T18:00:00Z"),"read_at":.null])
        XCTAssertNotNil(FriendNotice(notice,uid:uid));XCTAssertNil(FriendNotice(notice,uid:friend))
        let event:JSONValue = .object(["payload":.object(["data":.object(["schema":.string("public"),"table":.string("noise_social_notifications"),"type":.string("INSERT"),"record":notice])])])
        XCTAssertEqual(PhoenixInbox.activitySignal(event,uid:uid)?.table,"noise_social_notifications")
        XCTAssertNil(PhoenixInbox.activitySignal(event,uid:friend))
        let snapshot=try FriendActivitySnapshot(.object(["friendsVersion":.number(1),"directory":.object(["profile":.object(["user_id":.string(uid)])]),"activity":.array([raw]),"notifications":.array([notice]),"liked":.array([.string(listen)])]),uid:uid)
        XCTAssertEqual(snapshot.activities,[activity]);XCTAssertEqual(snapshot.notices.count,1);XCTAssertEqual(snapshot.liked,[listen])
    }
    func testRecentTracksOnlyCurrentFriends()throws{
        func top(_ id:String)->JSONValue{.object(["user_id":.string(id),"tracks":.array([.string(track)]),"recent_tracks":.array([.string(track),.string(track),.string("")])])}
        let raw=JSONValue.object(["friends":.array([top(friend),top(uid)])])
        XCTAssertEqual(try FriendRecentTracks.decode(raw,friends:[friend]),[friend:[track]])
        XCTAssertEqual(try FriendRecentTracks.decode(raw,friends:[]),[:])
        XCTAssertThrowsError(try FriendRecentTracks.decode(.object([:]),friends:[friend]))
    }
}
