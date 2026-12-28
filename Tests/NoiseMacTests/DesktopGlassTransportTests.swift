import AppKit
import AVKit
import SwiftUI
import XCTest
import NoiseCore
@testable import NoiseMac

final class DesktopGlassTransportTests:XCTestCase{
    @MainActor
    func testExplicitAirPlayModeUsesTheSameNativePlayer()throws{
        let player=NativePlayer()
        let original=player.airPlayPlayer
        XCTAssertFalse(player.airPlayMode)
        player.setAirPlayMode(true)
        XCTAssertTrue(player.airPlayMode)
        XCTAssertTrue(player.airPlayPlayer === original)
        XCTAssertTrue(player.queue.isEmpty)
        player.setAirPlayMode(false)
        XCTAssertFalse(player.airPlayMode)
        XCTAssertTrue(player.airPlayPlayer === original)
        player.stop()
    }
    @MainActor
    func testTransportAndGlassAtMinimumWindowSize()async throws{
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:530),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{
            window.orderOut(nil);window.close();model.player.stop()
            model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)
        }
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let track=Track(id:UUID().uuidString,title:"Fixture for transport layout",artist:"Fixture",duration:240)
        model.player.restore(PlaybackSnapshot(trackIDs:[track.id],index:0,position:17,shuffle:false,repeatMode:"off",volume:0.5),tracks:[track.id:track])
        let host=NSHostingView(rootView:MainView(model:model).equatable().environment(\.noiseWindowContentActive,true))
        window.contentView=host;window.orderFrontRegardless()
        host.frame=NSRect(x:0,y:0,width:1000,height:530);host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        model.setLyricsSidebar(true)
        try await Task.sleep(for:.milliseconds(150))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(model.player.track?.id,track.id)
        XCTAssertFalse(model.expandedPlayer)
        XCTAssertTrue(model.lyricsSidebar)
    }
}
