import AppKit
import SwiftUI
import XCTest
import NoiseCore
@testable import NoiseMac

final class NativeLyricsLifecycleTests:XCTestCase{
    @MainActor
    func testNativeLyricsRailRepeatedMountAndCancelWithSavedLyrics()async throws{
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root),player=model.player
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:294,height:650),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{window.orderOut(nil);window.close();player.stop();model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let track=Track(id:UUID().uuidString,title:"Fixture",artist:"Fixture artist",duration:240)
        let key="lyric-download-"+OfflineStore.digest(track.id)
        let document=LyricsDocument(lines:(0..<600).map{LyricLine(id:$0,time:Double($0)/3,text:"Synthetic fixture \($0)")},source:.lrclib)
        try model.store.write(document,name:key)
        player.restore(PlaybackSnapshot(trackIDs:[track.id],index:0,position:33,shuffle:false,repeatMode:"off",volume:0.5),tracks:[track.id:track])
        for i in 0..<5{
            model.setLyricsSidebar(true)
            let rail=NativeLyricsSidebarView(model:model,player:player)
            rail.apply(colors:NoiseColors(model:model,scheme:.dark))
            window.contentView=rail;rail.frame=NSRect(x:0,y:0,width:294,height:650);rail.needsLayout=true;rail.layoutSubtreeIfNeeded()
            XCTAssertTrue(rail.running)
            if i%2==0{
                for _ in 0..<80 where !rail.hasLyricPage{try await Task.sleep(for:.milliseconds(25))}
                XCTAssertTrue(rail.hasLyricPage)
                XCTAssertFalse(model.scrubLyricRows(trackID:track.id).isEmpty)
                rail.displayIfNeeded()
            }
            // Actual native close control, including cancellation while lookup is pending.
            let close=rail.subviews.compactMap{$0 as? NSButton}.first{$0.accessibilityIdentifier()=="noise.closeLyricsSidebar"}
            XCTAssertNotNil(close);close?.performClick(nil)
            XCTAssertFalse(model.lyricsSidebar);XCTAssertFalse(rail.running);XCTAssertFalse(rail.hasLyricPage)
            window.contentView=NSView(frame:.zero)
            try await Task.sleep(for:.milliseconds(80))
            XCTAssertFalse(rail.hasLyricPage);XCTAssertFalse(model.sidebarLyricsLoading)
            XCTAssertEqual(player.track?.id,track.id);XCTAssertEqual(player.position,33)
        }
    }
    @MainActor
    func testExpandedPlayerLoadsMetadataAndLyricsWithoutActiveAnimations()async throws{
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root),player=model.player
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1180,height:700),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{window.orderOut(nil);window.close();player.stop();model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let a=Track(id:UUID().uuidString,title:"Expanded A",artist:"Artist A",duration:240)
        let b=Track(id:UUID().uuidString,title:"Expanded B",artist:"Artist B",duration:240)
        for track in [a,b]{
            try model.store.write(LyricsDocument(lines:[LyricLine(id:0,time:0,text:track.title)]),name:"lyric-download-"+OfflineStore.digest(track.id))
        }
        func restore(_ track:Track){
            player.restore(PlaybackSnapshot(trackIDs:[track.id],index:0,position:17,shuffle:false,repeatMode:"off",volume:0.5),tracks:[track.id:track])
        }
        restore(a);model.openExpandedPlayer()
        let host=NSHostingView(rootView:FullPlayer(model:model,player:player)
            .environment(\.noiseVisualsActive,false)
            .environment(\.noiseWindowVisible,false)
            .environment(\.noiseWindowContentActive,true))
        window.contentView=host;window.orderFrontRegardless()
        host.frame=NSRect(x:0,y:0,width:1180,height:700);host.layoutSubtreeIfNeeded()
        func expanded(in view:NSView)->ExpandedNativePlayerView?{
            if let found=view as? ExpandedNativePlayerView{return found}
            for child in view.subviews{if let found=expanded(in:child){return found}}
            return nil
        }
        for _ in 0..<80 where expanded(in:host)?.hasLyricPage != true{try await Task.sleep(for:.milliseconds(25))}
        let view=try XCTUnwrap(expanded(in:host))
        XCTAssertTrue(view.running);XCTAssertTrue(view.hasLyricPage)
        XCTAssertEqual(view.displayedTrackTitle,a.title);XCTAssertEqual(view.displayedArtist,a.artistLabel)
        view.setVisible(false);XCTAssertFalse(view.running)
        restore(b);view.setVisible(true)
        for _ in 0..<80 where view.displayedTrackTitle != b.title || !view.hasLyricPage{try await Task.sleep(for:.milliseconds(25))}
        XCTAssertTrue(view.running);XCTAssertTrue(view.hasLyricPage)
        XCTAssertEqual(view.displayedTrackTitle,b.title);XCTAssertEqual(view.displayedArtist,b.artistLabel)
        view.stop()
    }
    @MainActor
    func testSidebarResumesWithNewTrackWhileOccluded()async throws{
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root),player=model.player
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:294,height:650),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{window.orderOut(nil);window.close();player.stop();model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let a=Track(id:UUID().uuidString,title:"Fixture A",artist:"Fixture",duration:240)
        let b=Track(id:UUID().uuidString,title:"Fixture B",artist:"Fixture",duration:240)
        for track in [a,b]{
            try model.store.write(LyricsDocument(lines:[LyricLine(id:0,time:0,text:track.title)]),name:"lyric-download-"+OfflineStore.digest(track.id))
        }
        func restore(_ track:Track){
            player.restore(PlaybackSnapshot(trackIDs:[track.id],index:0,position:17,shuffle:false,repeatMode:"off",volume:0.5),tracks:[track.id:track])
        }
        restore(a);model.setLyricsSidebar(true)
        let rail=NativeLyricsSidebarView(model:model,player:player)
        window.contentView=rail;rail.frame=NSRect(x:0,y:0,width:294,height:650)
        for _ in 0..<80 where !rail.hasLyricPage{try await Task.sleep(for:.milliseconds(25))}
        XCTAssertEqual(rail.displayedTrackTitle,a.title);XCTAssertTrue(rail.hasLyricPage)
        rail.setVisible(false);XCTAssertFalse(rail.running)
        restore(b)
        // Simulates a reopened window before AppKit reports visual occlusion
        // as visible. Content must recover independently of animations.
        rail.setAnimationsActive(false);rail.setVisible(true)
        for _ in 0..<100 where !rail.hasLyricPage{try await Task.sleep(for:.milliseconds(25))}
        XCTAssertEqual(rail.displayedTrackTitle,b.title);XCTAssertTrue(rail.hasLyricPage)
        XCTAssertFalse(model.scrubLyricRows(trackID:b.id).isEmpty)
        XCTAssertTrue(model.scrubLyricRows(trackID:a.id).isEmpty)
        rail.stop()
    }
    /// Mount the real SwiftUI desktop host, not only the native canvas. The
    /// UI must be able to reflow, change routes and return without recreating
    /// the playback queue or opening the expanded player.
    @MainActor
    func testDesktopHostCanToggleLyricsAndChangeRoutes()async throws{
        _=NSApplication.shared
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let model=AppModel(rootOverride:root),player=model.player
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1180,height:700),styleMask:[.titled],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer{window.orderOut(nil);window.close();player.stop();model.finishPendingStateWrites();try? FileManager.default.removeItem(at:root)}
        var prefs=OfflinePreferences();prefs.offlineOnly=true;model.setOfflinePreferences(prefs)
        let tracks=(0..<400).map{Track(id:UUID().uuidString,title:"Fixture \($0)",artist:"Fixture",duration:200)}
        let ids=tracks.map(\.id),track=tracks[12]
        try model.store.write(LyricsDocument(lines:[LyricLine(id:0,time:0,text:"Synthetic fixture")]),name:"lyric-download-"+OfflineStore.digest(track.id))
        player.restore(PlaybackSnapshot(trackIDs:ids,index:12,position:17,shuffle:false,repeatMode:"off",volume:0.5),tracks:Dictionary(uniqueKeysWithValues:tracks.map{($0.id,$0)}))
        let host=NSHostingView(rootView:MainView(model:model).equatable())
        window.contentView=host;window.orderFrontRegardless()
        host.frame=NSRect(x:0,y:0,width:1180,height:700);host.needsLayout=true;host.layoutSubtreeIfNeeded()
        func settle()async throws{
            try await Task.sleep(for:.milliseconds(130));host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        }
        func rail(in view:NSView)->NativeLyricsSidebarView?{
            if let found=view as? NativeLyricsSidebarView{return found}
            for child in view.subviews{if let found=rail(in:child){return found}}
            return nil
        }
        try await settle()
        for _ in 0..<3{
            model.setLyricsSidebar(true);try await settle()
            for _ in 0..<20 where rail(in:host)==nil{try await settle()}
            XCTAssertNotNil(rail(in:host))
            model.toggleQueue();try await settle()
            XCTAssertEqual(model.route,.home);XCTAssertTrue(model.queueSidebar)
            XCTAssertFalse(model.lyricsPanelVisible);XCTAssertNil(rail(in:host))
            model.closeQueue();try await settle()
            XCTAssertEqual(model.route,.home);XCTAssertTrue(model.lyricsPanelVisible)
            XCTAssertNotNil(rail(in:host))
            model.setLyricsSidebar(false);try await settle()
            XCTAssertFalse(rail(in:host)?.running ?? false)
            XCTAssertEqual(player.playbackSnapshot?.trackIDs,ids);XCTAssertEqual(player.position,17);XCTAssertFalse(model.expandedPlayer)
        }
        window.contentView=NSView(frame:.zero)
    }
}
