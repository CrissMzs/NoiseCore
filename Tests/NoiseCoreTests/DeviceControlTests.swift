import XCTest
@testable import NoiseCore
final class DeviceControlTests:XCTestCase{
    func testLeasePositionAndExpiry()throws{
        let device=UUID().uuidString
        let state:JSONValue = .object(["device":.string(device),"label":.string("iPhone"),"updated_ms":.number(1000),"expires_ms":.number(95000),
            "state":DeviceTransport(track:"song",entry:"entry",position:20,duration:100,playing:true).raw])
        let received=Date(timeIntervalSince1970:100)
        let snapshot=try DeviceSnapshot(.object(["server_ms":.number(5000),"session":state]),receivedAt:received)
        XCTAssertEqual(snapshot.position(now:received.addingTimeInterval(5)),29,accuracy:0.00001)
        XCTAssertTrue(snapshot.active(now:received.addingTimeInterval(89)));XCTAssertFalse(snapshot.active(now:received.addingTimeInterval(91)))
        XCTAssertEqual(snapshot.position(now:received.addingTimeInterval(200)),100,accuracy:0.00001)
    }
    func testPresenceAndHandoffCompatibility()throws{
        let device=UUID().uuidString.lowercased(),other=UUID().uuidString.lowercased()
        let now=Date(timeIntervalSince1970:100)
        let raw:JSONValue = .object(["server_ms":.number(1000),"session":.null,"devices":.array([
            .object(["device":.string(device),"label":.string("Mac"),"expires_ms":.number(5000)]),
            .object(["device":.string(other),"label":.string("iPhone"),"expires_ms":.number(900)])])])
        let snapshot=try DeviceSnapshot(raw,receivedAt:now)
        XCTAssertTrue(snapshot.supportsTransfer)
        XCTAssertEqual(snapshot.connected(now:now).map(\.id),[device])
        XCTAssertTrue(snapshot.connected(now:now.addingTimeInterval(5)).isEmpty)
        XCTAssertFalse(try DeviceSnapshot(.object(["server_ms":.number(1000),"session":.null])).supportsTransfer)
        let command=DeviceSessionState.Command(.object(["id":.string("handoff"),"type":.string("handoff"),"at":.number(1000),"playing":.bool(true),"position":.number(42)]))
        XCTAssertEqual(command?.playing,true);XCTAssertEqual(command?.position,42)
    }
    func testTransportPublishesChangesButNotNormalPlayback(){
        let old=DeviceTransport(track:"song",entry:"first",position:30,duration:200,playing:true)
        XCTAssertFalse(DeviceTransport(track:"song",entry:"first",position:35,duration:200,playing:true).changed(from:old,elapsed:5))
        XCTAssertTrue(DeviceTransport(track:"song",entry:"first",position:80,duration:200,playing:true).changed(from:old,elapsed:5))
        XCTAssertTrue(DeviceTransport(track:"song",entry:"second",position:0,duration:200,playing:true).changed(from:old,elapsed:5))
        XCTAssertTrue(DeviceTransport(track:"song",entry:"first",position:35,duration:200,playing:false).changed(from:old,elapsed:5))
    }
}
