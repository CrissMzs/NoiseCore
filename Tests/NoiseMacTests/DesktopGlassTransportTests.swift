import AppKit
import AVKit
import SwiftUI
import XCTest
import NoiseCore
@testable import NoiseMac

final class DesktopGlassTransportTests:XCTestCase{
    func testExpandedMixLyricsRemainInTheirOriginalColumn(){
        let area=NSSize(width:640,height:600)
        let start=ExpandedMixLyricLayout(size:area,edges:.init(progress:0,duration:8))
        let hold=ExpandedMixLyricLayout(size:area,edges:.init(progress:0.5,duration:8))
        let finish=ExpandedMixLyricLayout(size:area,edges:.init(progress:1,duration:8))
        XCTAssertEqual(start.outgoing.width,area.width,accuracy:0.01)
        XCTAssertEqual(start.incoming.minX,area.width,accuracy:0.01)
        XCTAssertEqual(hold.outgoing.width,hold.incoming.width,accuracy:0.01)
        XCTAssertLessThan(hold.outgoing.maxX,hold.incoming.minX)
        XCTAssertEqual(hold.incoming.maxX,area.width,accuracy:0.01)
        XCTAssertLessThanOrEqual(finish.outgoing.maxX,0)
        XCTAssertEqual(finish.incoming.minX,0,accuracy:0.01)
        XCTAssertEqual(finish.incoming.width,area.width,accuracy:0.01)
    }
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

    @MainActor
    func testSidecarRestoresLyricsWithoutChangingBrowsingRoute(){
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root)
        defer{model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        model.navigate(.album("fixture"))
        model.openQueue()
        XCTAssertTrue(model.queueSidebar)
        XCTAssertFalse(model.lyricsPanelVisible)
        model.closeQueue()
        XCTAssertFalse(model.lyricsPanelVisible)
        model.setLyricsSidebar(true)
        model.toggleQueue()
        XCTAssertTrue(model.lyricsSidebar)
        XCTAssertFalse(model.lyricsPanelVisible)
        model.navigate(.artist("fixture"))
        model.toggleQueue()
        XCTAssertEqual(model.route,.artist("fixture"))
        XCTAssertTrue(model.lyricsPanelVisible)
        model.openQueue()
        model.setLyricsSidebar(true)
        XCTAssertFalse(model.queueSidebar)
        XCTAssertTrue(model.lyricsPanelVisible)
        model.setLyricsSidebar(false)
        XCTAssertFalse(model.lyricsPanelVisible)
    }

    func testSidecarWidthClampsWithoutOverwritingPreference(){
        XCTAssertEqual(DesktopSidecarSizing.clamp(420,available:1000),420)
        XCTAssertEqual(DesktopSidecarSizing.clamp(900,available:1300),560)
        XCTAssertEqual(DesktopSidecarSizing.clamp(50,available:1000),250)
        XCTAssertEqual(DesktopSidecarSizing.clamp(560,available:780),408)
        XCTAssertEqual(DesktopSidecarSizing.clamp(420,available:400),28)
        XCTAssertEqual(DesktopSidecarSizing.clamp(420,available:1000),420)
    }
    @MainActor
    func testClosingAlreadyOccludedWindowSuspendsContentAndShowKeepsPlayback(){
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root)
        defer{model.player.stop();model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let track=Track(id:UUID().uuidString,title:"Fixture",artist:"Fixture",duration:240)
        model.player.restore(PlaybackSnapshot(trackIDs:[track.id],index:0,position:17,shuffle:false,repeatMode:"off",volume:0.5),tracks:[track.id:track])
        model.navigate(.album("fixture"))
        model.setWindowVisibility(false,parked:false)
        XCTAssertFalse(model.presentation.contentSuspended)
        model.setWindowVisibility(false,parked:true,closed:true)
        XCTAssertTrue(model.presentation.contentSuspended)
        let revision=model.presentation.windowContentRevision
        model.prepareWindowPresentation(rebuild:true)
        XCTAssertFalse(model.presentation.contentSuspended)
        XCTAssertGreaterThan(model.presentation.windowContentRevision,revision)
        XCTAssertEqual(model.player.track?.id,track.id)
        XCTAssertEqual(model.player.position,17)
        XCTAssertEqual(model.route,.album("fixture"))
    }
    @MainActor
    func testOrdinaryPlaybackDoesNotRequireCustomPCMGraph(){
        var preferences=NativeAudioPreferences()
        XCTAssertFalse(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:false,mixBoundary:false))
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:true,hasVocalBacking:false,mixBoundary:false))
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:true,mixBoundary:false))
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:false,mixBoundary:true))
        preferences.gapless=true
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:false,mixBoundary:false))
        preferences.gapless=false;preferences.crossfade=6
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:false,mixBoundary:false))
        preferences.crossfade=0;preferences.normalization=true
        XCTAssertTrue(NativePlayer.requiresPCM(preferences:preferences,hasMix:false,hasVocalBacking:false,mixBoundary:false))
    }
}
