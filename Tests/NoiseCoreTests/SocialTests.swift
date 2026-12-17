import XCTest
@testable import NoiseCore

final class SocialTests:XCTestCase {
    let uid="762001ad-5b09-4874-9a8e-6a6f2d281a66",peer="436efe79-ab77-4aab-8e3f-373660158ee9"
    func testMessagesValidateParticipantsAndMergeStableIDs() throws {
        let id=UUID().uuidString.lowercased()
        func message(_ from:String,_ to:String,_ stamp:Double)->JSONValue {
            .object(["id":.string(id),"from":.string(from),"to":.string(to),"ts":.number(stamp),"text":.string("Hola"),"ref":.string("")])
        }
        let first=try XCTUnwrap(ChatMessage(json:message(uid,peer,10),uid:uid,peer:peer))
        XCTAssertNil(ChatMessage(json:message(uid,uid,10),uid:uid,peer:peer))
        XCTAssertEqual(ChatMessage.merge([first],[first]).count,1)
        let other=try XCTUnwrap(ChatMessage(json:message(peer,uid,11),uid:uid,peer:peer))
        XCTAssertEqual(ChatMessage.merge([other],[first]).map(\.from),[uid,peer])
    }
    func testPendingMessageRetainsIdAndDeadline() throws {
        let now=Date(timeIntervalSince1970:1000)
        let pending=try PendingChat(text:" Hola ",now:now)
        let restored=try JSONDecoder().decode(PendingChat.self,from:JSONEncoder().encode(pending))
        XCTAssertEqual(restored.body,pending.body)
        XCTAssertEqual(pending.text,"Hola")
        XCTAssertTrue(pending.canRetry(now:now.addingTimeInterval(500)))
        XCTAssertFalse(pending.canRetry(now:now.addingTimeInterval(600)))
        XCTAssertThrowsError(try PendingChat(text:String(repeating:"😊",count:151)))
    }
    func testPrivateInboxUsesExactPWAContract() throws {
        let config=Deployment(supabaseUrl:"https://test.supabase.co",supabaseKey:"sb_publishable_test",workerUrl:"https://test.workers.dev",ownerId:uid)
        let url=try PhoenixInbox.url(config:config)
        XCTAssertEqual(url.scheme,"wss");XCTAssertEqual(url.path,"/realtime/v1/websocket")
        let data=Data(try PhoenixInbox.join(topic:"realtime:noise-k-v1:"+uid,token:"test-token").utf8)
        let frame=try JSONDecoder().decode(JSONValue.self,from:data)
        XCTAssertEqual(frame["event"].string,"phx_join")
        XCTAssertEqual(frame["payload"]["config"]["private"].bool,true)
    }
}
