#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Regression guard for Criss's explicit-only expansion requirement. These
# structural checks complement (not replace) interactive macOS QA.
python3 - <<'PY'
from pathlib import Path
import re
sources=Path('Sources/NoiseMac')
hits=[]
for p in sources.glob('*.swift'):
    for line in p.read_text().splitlines():
        if 'openExpandedPlayer(' in line and not re.search(r'\bfunc\s+openExpandedPlayer\(',line):
            hits.append((p.name,line.strip()))
assert len(hits)==1 and hits[0][0]=='PlayerViews.swift' and 'expandAction:{model.openExpandedPlayer()}' in hits[0][1], hits
model=(sources/'AppModel.swift').read_text()
assert '@Published private(set) var expandedPlayer = false' in model
assert len(re.findall(r'\bexpandedPlayer\s*=\s*true\b',model))==1
transport=(sources/'PlayerViews.swift').read_text().split('struct PlayerTimeline')[0]
assert transport.index('label: "Siguiente"') < transport.index('noise.expandPlayer') < transport.index('label: "Repetir:')
main=(sources/'MainView.swift').read_text()
assert 'DesktopPlayerBar(' in main and 'if showingExpanded {' in main
assert '.sheet(isPresented: $model.expandedPlayer)' not in main
assert 'MiniPlayer(' not in main
player=(sources/'PlayerViews.swift').read_text()
assert 'ActivityCloudButton(model:model,color:colors.muted,anchorActive:!model.expandedPlayer)' in player
full=(sources/'ExpandedNativePlayer.swift').read_text()
request=(sources/'ExpandedLyricsRequest.swift').read_text()
canvas=(sources/'ExpandedLyricCanvas.swift').read_text()
presentation=(sources/'ExpandedPresentation.swift').read_text()
assert 'struct FullPlayer:NSViewRepresentable' in full and 'final class ExpandedNativePlayerView:NSView' in full
assert all(name not in full for name in ['NoiseDataPanel','ActivityCloudButton','LyricRibbons','MomentBackdrop','.blur(','useVisualMeter','MotionCover','@ObservedObject','ProgressView(','TimelineView(','ScrollViewReader(','GeometryReader('])
assert 'ExpandedTitleWaveView' not in full and 'lastWaveClock' not in full and '1.0/30' in full
assert 'ExpandedPlayerLayout(size:bounds.size)' in full and 'side+(leftWidth-art)/2' in presentation
assert 'CoverFlipFrame.sample' in presentation and 'ExpandedCoverAtmosphere.texture' in full
assert 'width=112,height=76' in presentation and 'Task.detached(priority:.utility)' in full
assert 'CAKeyframeAnimation(keyPath:"position")' in presentation and 'duration:42' in presentation and 'duration:57' in presentation
assert 'shade.backgroundColor=NSColor.black' in presentation and 'removeAnimation(forKey:driftKey)' in presentation
assert 'atmosphere.setMotionEnabled(false)' in full and 'atmosphere.setMotionEnabled(motionAllowed)' in full
assert 'configure(closeButton,"xmark"' in full and 'slider.cell=ExpandedWhiteSliderCell()' in full
assert 'drawBar(inside rect:NSRect,flipped:Bool)' in full and 'drawKnob(_ knobRect:NSRect)' in full
assert 'wavesAllowed' not in full and 'player.playing && lyricPane.hasPage' not in full
assert 'Task.detached(priority:.utility)' in full and 'request.run' in full
assert 'systemUptime+12' in full and 'now>=deadline' in full and 'cancelLyrics()' in full
assert 'lyricToken==token' in full and 'dismantleNSView' in full and 'timer?.invalidate()' in full
assert 'exitExpanded(){stop();model?.closeExpandedPlayer()}' in full
assert 'LyricDiskCache.read' in request and 'LocalLyrics.read' in request
assert 'base+9' in canvas and '.prefix(4)' in canvas and 'word.timing.progress(at:position)' in canvas
assert 'CTLineDraw' in canvas and 'context.addPath(clip);context.clip()' in canvas
assert 'centerY=bounds.midY' in canvas and 'distance*(1-exp(-dt*12))' in canvas
assert 'layoutOrder.count>=56' in canvas and 'LyricVoiceTimeline(grouped+' in request
assert 'let local=saved==nil ? sidecar():nil' in request
assert 'guard !expandedPlayer else{return}' in model.split('func loadLyrics(')[1]
assert '.opacity(model.expandedPlayer' not in main
assert 'if showingExpanded {' in main and 'FullPlayer(model:model,player:model.player)' in main
assert 'transaction.disablesAnimations=true' in main
assert not (sources/'ConnectionsView.swift').exists()
assert not re.search(r'\b(?:case\s+\.connections|connectionTree\(|useVisualMeter\()', '\n'.join(p.read_text() for p in sources.glob('*.swift')))
assert 'case .connections,.universe' in (Path('Apps/NoiseiOS/Sources')/'MobileExperiences.swift').read_text()
lyrics=model.split('func loadLyrics(')[1]
assert 'Task.detached(priority:.utility)' in lyrics and 'PreparedLyrics' in lyrics
render=(sources/'LyricRendering.swift').read_text().split('struct SyncedLyricsView:')[1].split('struct LyricSettingsPanel:')[0]
assert '@ObservedObject' not in render and 'player.$position.removeDuplicates()' in render
print('Expanded player: isolated AppKit layout, CoreText fill and scrolling, native cover flip and off-main palette, bounded lyric lookup.')
rail=(sources/'NativeLyricsSidebar.swift').read_text()
assert 'NativeLyricsSidebarView:NSView' in rail and 'ExpandedNativeLyricView()' in rail
assert '@ObservedObject' not in rail and 'ScrollViewReader' not in rail and 'TimelineView' not in rail
assert 'timer?.invalidate()' in rail and 'request.run' in rail and 'dismantleNSView' in rail
sidecar=(sources/'DesktopSidecar.swift').read_text()
assert 'DesktopSidecarSplit(panelVisible:rightPanel != nil)' in main and '.animation(nil,value:panelVisible)' in sidecar
assert '@AppStorage("noise.desktopSidecarWidth")' in sidecar and 'DragGesture' in sidecar
assert 'lyricsPanelVisible' in rail and 'case .queue' not in main and 'model.$queueSidebar.combineLatest(model.$lyricsSidebar)' in main
assert '$lyricsSidebar.removeDuplicates()' not in model.split('lazy var layoutChanges:')[1].split('lazy var navigationChanges:')[0]
assert 'nav(.dj' not in main and 'nav(.store' not in main and 'nav(.imports' not in main
assert 'compactCollectionHeader' in main and 'artistName == nil ? 128:164' in main
assert 'testDesktopHostCanToggleLyricsAndChangeRoutes' in (Path('Tests/NoiseMacTests')/'NativeLyricsLifecycleTests.swift').read_text()
print('Right lyrics rail: native canvas, explicit lifecycle, independent lookup, no animated page reflow; compact artist and album headers.')
glass=(sources/'DesktopGlass.swift').read_text()
assert 'view.blendingMode = .behindWindow' in glass and 'NSVisualEffectView' in glass
assert 'AVRoutePickerView' in glass and 'view.player=player' in glass
assert 'glassEffect' not in glass and 'DesktopScrubSlider' in glass and 'DesktopScrubSlider' in player
assert 'TransportLoadingRing(stroke:onAccent' in player
assert 'DesktopGlassBackdrop()' in main and 'DesktopVolumeStrip' in player
assert '.windowStyle(.hiddenTitleBar)' not in (sources/'NoiseMacApp.swift').read_text()
assert 'window.titleVisibility = .visible' in (sources/'MenuBarLifecycle.swift').read_text()
components=(sources/'Components.swift').read_text()
row=components.split('struct TrackRow: View')[1].split('struct TrackList: View')[0]
assert 'Button{model.play(song,in:context,playlistID:removableFrom)}label:{' in row
assert 'RoundedRectangle(cornerRadius:7).fill(hover || playbackState != 0' in row and 'ArtistLinks(model:model,song:song)' in row
slider=player.split('struct PlayerTimeline: View')[1].split('struct DesktopPlayerBar: View')[0]
assert '@ObservedObject' not in slider and 'throttle(for:.milliseconds(250)' in slider
print('Desktop glass: native backdrop, compact separated panels, full-row play target, accessible transport and bounded timeline updates.')
assert '.overlayPreferenceValue(ActivityCloudAnchor.self)' in main
settings=(sources/'SettingsView.swift').read_text()
assert 'ActivityCloudButton(' in settings and '.overlayPreferenceValue(ActivityCloudAnchor.self)' in settings
activity=(sources/'ActivityCenter.swift').read_text()
assert 'telegram.owner && telegram.prompt.needsAttention' in activity
assert 'ForEach(telegram.prompt.options' in activity
assert 'service.press(' not in activity and 'telegram.press(' not in activity
print('Activity cloud: global placements and state-driven attention guard.')
discography=(sources/'ArtistDiscographyView.swift').read_text()
assert 'model.storeCollection(item,index:offset)' in discography
assert 'offset+=page.advance' in discography
assert all(label in discography for label in ['Álbumes','EP','Sencillos','Sin clasificar'])
assert 'DownloadsCenterView(model:model,rows:model.downloaded)' in main
assert 'ArtistDiscographyView(model:model' in main
downloads=(sources/'DownloadViews.swift').read_text()
assert 'LazyVGrid' in downloads and 'queue.jobs.filter' in downloads
assert 'model.$downloadProgress.removeDuplicates().throttle' in downloads
print('Artist catalog: paginated metadata; downloads: dashboard and offline collection mosaics.')
audio=(sources/'AudioSettingsPanel.swift').read_text()
assert '@ObservedObject var player' not in audio
assert 'player.$audioPreferences.removeDuplicates()' in audio
assert 'AudioCommitSlider' in audio and 'onEditingChanged' in audio
assert 'if tab=="Audio"' in settings and 'LazyVStack' in settings
assert not (sources/'MomentsViews.swift').exists() and not (sources/'DJViews.swift').exists()
assert 'func syncMoments()' not in model and 'func submitDJ(' not in model
assert 'AIServiceSettings' in settings and 'model.homeLayout.macVisible' in main
assert 'stateWriteQueue.enqueue(key:' in model and 'finishPendingStateWrites()' in model
mix=(sources/'MixEditorView.swift').read_text()
native=(sources/'NativePlayer.swift').read_text()
pcm=(sources/'LocalPCMTransport.swift').read_text()
assert 'player.timelineDuration' in player and 'player.seekTimeline(' in player
assert 'mixBoundary:boundary' in native and 'mixBoundary:mixBoundary' in native
assert 'nextRequest' in pcm and 'mixBoundary' in pcm
assert 'graphLane(outgoing:true' in mix and 'graphLane(outgoing:false' in mix
assert 'Previsualizar mezcla' in mix and 'Copiar layout en bajos' in mix
assert 'SettingsAudioContent(model:model,colors:colors).equatable()' in settings
assert 'downloadProgressUpdate' in model
assert 'MacWindowHost' in (sources/'NoiseMacApp.swift').read_text()
assert 'model.objectWillChange' not in settings
assert 'model.objectWillChange' not in main
assert 'AudioWaveform.envelope' not in mix and 'AudioWaveform.read(' not in mix
assert 'IllustrativeMixWave.bars' in mix and '.task(id:previewRequest)' in mix
assert mix.count('model.mixEditorAudio(')==2 and 'guard let request=previewRequest else{return}' in mix
assert 'timelinePanel' in mix and 'inspectorPanel' in mix
assert 'ExpandedMixLyricLayout' in presentation and 'MixPresentationEdges' in presentation
assert 'expandedMixClock' in full and 'clock.incomingSeconds' in full and 'clock.incomingDelayRemaining' in full
assert 'mixPane.advance' in full and 'cover.showMix(edges)' in full and 'lyricPane=mixPane' in full
assert 'mixArtTask?.cancel()' in full and 'mixLyricTask?.cancel()' in full
assert 'private actor MixPreviewOutput' in mix and 'constrainedMarks' in mix
assert 'libraryWriteQueue.async' in model and 'persistLibrary(updated,completion:completion)' in model
assert 'Task.detached(priority:.utility)' in settings
assert 'model.cloudChanges' in activity
print('Mixes: shared visual timeline, boundary seek, two-lane editor and isolated settings.')
print('Performance: targeted player subscriptions, lazy audio settings, retired Mac Moments/DJ and asynchronous state writes.')
cache=(Path('Sources/NoiseCore')/'OfflineStore.swift').read_text()
assert 'PlaybackCacheWindow(count:queue.count,index:index' in native
assert 'stageWindowKey' in model and 'cache.retainPlaybackAudio' in model
assert 'stageTask=Task(priority:.background)' in model
assert 'root.lastPathComponent=="playback-cache"' in cache
assert 'cacheProtectedURLs' in pcm and 'player.playbackCacheProtectedURLs' in model
print('Playback cache: queue-aware rolling window, background staging and isolated eviction.')
window=(sources/'MenuBarLifecycle.swift').read_text()
pool=(sources/'WindowPerformance.swift').read_text()
assert 'didChangeOcclusionStateNotification' in window and 'setWindowVisibility(false,parked:true)' in window
host=(sources/'NoiseMacApp.swift').read_text()
assert 'MainView(model:model).equatable()' in host and '.id(presentation.windowContentRevision)' in host
assert 'Color.clear}' not in host
assert 'NSApp.unhide(nil)' in window and 'prepareWindowPresentation(rebuild:' in window
assert 'restoreToken != nil' in window and 'windowContentRevision &+= 1' in model
assert 'if rebuild && expandedPlayer{closeExpandedPlayer()}' in model
assert 'releaseIdleResources' in native and '!wantsPlay,!playing,!loading' in native
assert 'active<limit' in pool and 'job.users.isEmpty' in pool and 'cancelWaiting' in pool
assert 'noiseVisualsActive' in (sources/'MotionCover.swift').read_text()
assert 'ThumbnailMaxPixelSize:maxPixel' in model and 'physicalMemory<=8*1024*1024*1024' in model
assert 'if !windowVisible{return 1}' in model and 'suspendIdleClock()' in pcm
queue=(sources/'NativeQueueView.swift').read_text()
assert 'NativeQueueList(model:model)' in player and 'rows=model.visibleQueue()' in queue
assert 'NSTableViewDataSource,NSTableViewDelegate' in queue and 'tableView.makeView(withIdentifier:cellID' in queue
assert '.throttle(for:.milliseconds(100)' in queue and 'changes?.cancel()' in queue
assert 'model.closeQueue()' in player and 'model.toggleQueue()' in player and 'func closeQueue()' in model
assert 'if rightPanel == .queue{' in main and '.animation(reduceMotion ? nil:.easeOut(duration:0.16),value:model.route)' not in main
assert 'case .home,.search,.songs,.recent,.library:individual=true' in model and 'AutoplayQueuePolicy.needed' in model
assert 'playableUpcomingCount(upTo limit:' in native and 'guard playbackSessionID==session,repeatMode == .off,track != nil' in native
assert 'let local=await Task.detached(priority:.utility){snapshot.flatMap(QueueState.init)}.value' in model
assert 'validateLocal:validate' in model and 'savedQueueKey' in native and 'QueueState(snapshot)' not in native
assert 'player.seekTimeline(slider.doubleValue)' in full
print('Native queue: virtualized AppKit cells, coalesced state, explicit close, off-main CAS snapshot, single-track ADN radio.')
print('Resource management: parked window, idle audio teardown, bounded/cancellable artwork, scoped queue updates.')
system=(Path('Sources/NoiseCore')/'SystemNowPlaying.swift').read_text()
ios=(Path('Apps/NoiseiOS/Sources')/'MobilePlayer.swift').read_text()
assert 'MPMediaItemPropertyArtwork' in system and 'center.playbackState' in system
assert 'systemNowPlaying.update' in native and 'systemNowPlaying.update' in ios
assert 'systemNowPlaying.stop()' in native and 'systemNowPlaying.stop()' in ios
assert 'self.token==request' in system and 'artworkTask?.cancel()' in system
print('System media: cancellable current-track artwork and native playback metadata (macOS/iOS).')
assert 'if presentation.contentSuspended{' in host and 'suspendContent(closed:closed)' in model
assert 'setWindowVisibility(false,parked:true,closed:true)' in window and 'recoverForegroundConnectivity(reopened:wasParked)' in model
assert 'verifyMembership()' in model and 'artworkRecoveryRevision' in model and 'if self.missingNetwork{self.updateNetwork(false)}' in model
assert 'epoch=UUID()' in pool and 'for (_,continuation) in abandoned' in pool and 'if epoch==generation{active-=1;drain()}' in pool
assert 'requiresPCM(preferences:audioPreferences' in native and 'url.isFileURL,needsPCM' in native
assert 'setBackgroundMode(background)' in native and 'background ? 0.5:0.25' in native and 'backgroundClock ? 0.20:0.08' in pcm
assert 'let needsTap=enabled' in pcm and 'if meterTapInstalled' in pcm and 'if backgroundClock{engine?.pause()}' in pcm
reader=(Path('Sources/NoiseCore')/'PCMFileReader.swift').read_text()
assert 'sourceWindow(first:first,end:end)' in reader and 'if file.framePosition != readFirst' in reader
assert 'cachedInput=result' in reader and 'max(required,32768)' in reader
cloud=(Path('Sources/NoiseCore')/'CloudClient.swift').read_text()
assert 'sign(source,forceRefresh:attempt>0)' in cloud and 'http.statusCode==401 || http.statusCode==403' in cloud
assert 'guard integrated else{statsStatus="Cambios pendientes";return}' in model and 'persistListeningState(force:true)' in model
print('Background energy and resume: unloaded window, decoder reuse, conditional PCM, scoped cover requests, bounded network recovery.')
print('Desktop player: explicit-only expansion, fixed top transport and in-window immersive view.')
PY
