import XCTest
@testable import NoiseCore

final class ShareTests:XCTestCase{
    private let room="10000000-0000-0000-0000-000000000001"
    private let host="10000000-0000-0000-0000-000000000002"
    private let guest="10000000-0000-0000-0000-000000000003"
    private let song="10000000-0000-0000-0000-000000000004"
    private let second="10000000-0000-0000-0000-000000000005"
    private func snapshot(phase:String="scheduled",roster:String="r",members:Bool=true,playing:Bool=true)throws->JSONValue{
        var data:[String:JSONValue]=["server_ms":.number(10000),"roster":.string(roster),"invites":.array([]),
            "room":.object(["id":.string(room),"host":.string(host),"mode":.string("both"),"phase":.string(phase),"generation":.number(3),"track_id":.string(song),"entry_id":.string("entry"),"position":.number(20),"duration":.number(90),"playing":.bool(playing),"updated_ms":.number(9000),"start_ms":.number(12000),"joined_count":.number(2),"ready_count":.number(2),"started_count":.number(1)])]
        if members{data["members"] = .array([.object(["user_id":.string(host),"display_name":.string("Host"),"status":.string("joined")])])}
        return .object(data)
    }
    func testClockGenerationAndRoster()throws{
        let first=try ShareSnapshot(snapshot(),receivedUptime:100)
        XCTAssertEqual(first.room?.key,room+":3.0")
        XCTAssertEqual(first.room?.waiting,true)
        XCTAssertEqual(first.position(uptime:101),20)
        XCTAssertEqual(first.position(uptime:104),22)
        XCTAssertEqual(first.secondsToStart(uptime:101),1)
        XCTAssertEqual(first.position(uptime:200),90)
        XCTAssertFalse(first.leaseExpired(uptime:189))
        XCTAssertTrue(first.leaseExpired(uptime:190))
        let same=try ShareSnapshot(snapshot(members:false),previous:first,receivedUptime:102)
        XCTAssertEqual(same.members,first.members)
        let change=try ShareSnapshot(snapshot(roster:"r2",members:false),previous:first,receivedUptime:102)
        XCTAssertTrue(change.members.isEmpty)
        let paused=try ShareSnapshot(snapshot(phase:"paused",playing:false),receivedUptime:100)
        XCTAssertEqual(paused.position(uptime:120),20)
    }
    func testRPCFieldsAndRejectedArguments()throws{
        let value=DeviceTransport(track:song,entry:"entry",position:19,duration:90,playing:true)
        let packet=try ShareRequest.transport(.prepare,room:room,transport:value).body(roster:"r")
        XCTAssertEqual(packet["p_action"].string,"prepare")
        XCTAssertEqual(packet["p_roster"].string,"r")
        XCTAssertEqual(packet["p_track"].string,song)
        XCTAssertEqual(packet["p_position"].number,19)
        let current=try XCTUnwrap(ShareSnapshot(snapshot()).room)
        let ready=try ShareRequest.barrier(.ready,room:current).body(roster:"r")
        XCTAssertEqual(ready["p_generation"].number,3)
        XCTAssertThrowsError(try ShareRequest(.invite,["p_room":.string(room),"p_user":.string("bad")]).body(roster:""))
        XCTAssertThrowsError(try ShareRequest(.snapshot,["secret":.string("bad")]).body(roster:""))
        XCTAssertThrowsError(try ShareRequest(.ready,["p_room":.string(room),"p_generation":.number(-1)]).body(roster:""))
    }
    func testPartyGroupsProposalsAndClosesAtTwentySeconds()throws{
        let third="10000000-0000-0000-0000-000000000006"
        let party=try XCTUnwrap(ShareParty(.object([
            "round":.string("round"),"entry":.string("entry"),"track":.string(song),"duration":.number(120),
            "proposals":.object([host:.object(["track":.string(second),"at":.number(50)]),guest:.object(["track":.string(second),"at":.number(70)]),third:.object(["track":.string(song),"at":.number(10)])]),
            "votes":.object([host:.string(second),guest:.string(second),third:.string(song)])])))
        XCTAssertEqual(party.candidates.map(\.id),[song,second])
        XCTAssertEqual(party.candidates.last?.votes,2)
        XCTAssertEqual(party.candidates.last?.users,[host,guest])
        XCTAssertEqual(party.remaining(position:90),10)
        XCTAssertEqual(party.remaining(position:100),0)
    }
    func testSingleModePublishesEntryPauseAndExplicitSeekOnly(){
        let value=DeviceTransport(track:song,entry:"e",position:20,duration:90,playing:true)
        let old=SharePublishedTransport(value,uptime:100)
        var next=value;next.position=25
        XCTAssertFalse(SharePublishedTransport.changed(next,previous:old,uptime:105,seek:true))
        next.position=50
        XCTAssertFalse(SharePublishedTransport.changed(next,previous:old,uptime:105,seek:false))
        XCTAssertTrue(SharePublishedTransport.changed(next,previous:old,uptime:105,seek:true))
        next.playing=false
        XCTAssertTrue(SharePublishedTransport.changed(next,previous:old,uptime:105,seek:false))
    }
    func testRealtimeSignalsAreScopedToMember()throws{
        let raw=try JSONDecoder().decode(JSONValue.self,from:Data(PhoenixInbox.join(topic:"realtime:noise-social-v1",token:"test",changes:PhoenixInbox.shareChanges(uid:host)).utf8))
        let changes=try XCTUnwrap(raw["payload"]["config"]["postgres_changes"].array)
        XCTAssertEqual(changes.count,2);XCTAssertEqual(changes[0]["filter"].string,"user_id=eq."+host)
        let event:JSONValue = .object(["payload":.object(["data":.object(["schema":.string("public"),"table":.string("noise_share_signals"),"type":.string("UPDATE"),"record":.object(["user_id":.string(host)])])])])
        XCTAssertEqual(PhoenixInbox.shareSignal(event,uid:host),"noise_share_signals")
        XCTAssertNil(PhoenixInbox.shareSignal(event,uid:guest))
    }
}
