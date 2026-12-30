import AppKit
import SwiftUI
import NoiseCore
import os
import QuartzCore

/// SwiftUI owns only this mount point. No SwiftUI lyric tree, animation
/// timeline, geometry reader, observed player or presentation modifier lives
/// inside the expanded player's render graph.
@MainActor
struct FullPlayer:NSViewRepresentable {
    let model:AppModel
    let player:NativePlayer
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.noiseWindowContentActive) private var contentActive
    func makeNSView(context:Context)->ExpandedNativePlayerView{
        let view=ExpandedNativePlayerView(model:model,player:player)
        view.setAnimationsActive(visualsActive);view.setVisible(contentActive)
        return view
    }
    func updateNSView(_ view:ExpandedNativePlayerView,context:Context){view.setAnimationsActive(visualsActive);view.setVisible(contentActive)}
    static func dismantleNSView(_ view:ExpandedNativePlayerView,coordinator:()){view.stop()}
}

@MainActor
final class ExpandedNativePlayerView:NSView {
    private weak var model:AppModel?
    private let player:NativePlayer
    private let log=Logger(subsystem:"com.noise.core",category:"ExpandedPlayer")
    private let cover=ExpandedCoverView(frame:.zero)
    private let atmosphere=ExpandedAtmosphereView(frame:.zero)
    private let title=NSButton(),artist=NSButton(),favorite=NSButton(),closeButton=NSButton()
    private let previous=NSButton(),playPause=NSButton(),next=NSButton()
    private let elapsed=NSTextField(labelWithString:"0:00"),remaining=NSTextField(labelWithString:"0:00")
    private let slider=NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private let lyricHost=NSView()
    private var lyricPane=ExpandedNativeLyricView()
    private var mixPane=ExpandedNativeLyricView()
    private var mixEdges:MixPresentationEdges?
    private var mixIndex:Int?
    private var mixArtKey:String?
    private var mixLyricKey:String?
    private var mixToken=UUID()
    private var mixArtwork:CGImage?
    private var mixTexture:CGImage?
    private var mixArtTask:Task<Void,Never>?
    private var mixLyricTask:Task<Void,Never>?
    private var mixDeadline:TimeInterval?
    private var mixMissingSince:TimeInterval?
    private var timerInterval:TimeInterval=0
    private let retry=NSButton(title:"Reintentar",target:nil,action:nil)
    private var timer:Timer?
    private var artworkTask:Task<Void,Never>?
    private var lyricTask:Task<Void,Never>?
    private var lyricToken=UUID()
    private var lyricKey:String?
    private var artKey:String?
    private var current:Track?
    private var deadline:TimeInterval?
    private var visible=true
    private var animationsActive=true
    private var stopped=false
    private var lastPlaying:Bool?
    private var lastLiked:Bool?
    private var lastPosition:Double = -1
    private var lastLyricPosition:Double = -1
    private var lastLyricClock:TimeInterval=0
    private var motionAllowed=false
    private var lastControlClock:TimeInterval=0
    private var previousIndex=0
    private var artAccount:String?
    private var themeKey:String?
    var displayedTrackTitle:String{title.title}
    var displayedArtist:String{artist.title}
    var hasLyricPage:Bool{lyricPane.hasPage}
    var running:Bool{timer != nil}
    override var isFlipped:Bool{true}

    init(model:AppModel,player:NativePlayer){
        self.model=model;self.player=player
        super.init(frame:.zero)
        wantsLayer=true
        layer?.backgroundColor=NSColor(white:0.125,alpha:1).cgColor
        appearance=NSAppearance(named:.darkAqua)
        previousIndex=player.index
        configure(closeButton,"xmark","Cerrar pantalla completa",#selector(exitExpanded),size:20)
        closeButton.keyEquivalent="\u{1b}";closeButton.keyEquivalentModifierMask=[]
        closeButton.setAccessibilityIdentifier("noise.closeExpandedPlayer")
        configure(favorite,"heart","Favorito",#selector(toggleFavorite),size:22)
        configure(previous,"backward.end.fill","Anterior",#selector(previousTrack),size:25)
        configure(playPause,"play.fill","Reproducir",#selector(togglePlayback),size:30)
        configure(next,"forward.end.fill","Siguiente",#selector(nextTrack),size:25)
        textButton(title,action:#selector(openAlbum),size:22,weight:.bold)
        textButton(artist,action:#selector(openArtist),size:14,weight:.medium)
        for field in [elapsed,remaining]{
            field.font=NSFont.monospacedDigitSystemFont(ofSize:11,weight:.medium)
            field.textColor=NSColor(white:0.74,alpha:1)
        }
        elapsed.alignment = .left;remaining.alignment = .right
        slider.cell=ExpandedWhiteSliderCell()
        slider.minValue=0;slider.maxValue=1;slider.doubleValue=0;slider.sliderType = .linear
        slider.isContinuous=false;slider.target=self;slider.action=#selector(seek)
        slider.setAccessibilityLabel("Progreso de reproducción")
        retry.target=self;retry.action=#selector(retryLyrics);retry.isHidden=true
        lyricPane.seek={[weak self] time in self?.player.seek(time)}
        lyricHost.wantsLayer=true;lyricHost.layer?.masksToBounds=true
        lyricHost.addSubview(lyricPane);lyricHost.addSubview(mixPane);mixPane.isHidden=true
        // No auxiliary layers cover the exit button.
        let views:[NSView]=[atmosphere,cover,title,artist,favorite,elapsed,slider,remaining,previous,playPause,next,lyricHost,retry,closeButton]
        for view in views{addSubview(view)}
        log.debug("mounted expanded player")
    }
    required init?(coder:NSCoder){return nil}

    private func configure(_ button:NSButton,_ symbol:String,_ label:String,_ action:Selector,size:CGFloat){
        button.target=self;button.action=action;button.isBordered=false
        button.title="";button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)?
            .withSymbolConfiguration(.init(pointSize:size,weight:.medium))
        button.toolTip=label;button.setAccessibilityLabel(label)
    }
    private func textButton(_ button:NSButton,action:Selector,size:CGFloat,weight:NSFont.Weight){
        button.target=self;button.action=action;button.isBordered=false
        button.title="";button.imagePosition = .noImage
        button.alignment = .left;button.font=NSFont.systemFont(ofSize:size,weight:weight)
        button.cell?.lineBreakMode = .byTruncatingTail;button.contentTintColor = .white
    }
    override func layout(){
        super.layout()
        let layout=ExpandedPlayerLayout(size:bounds.size)
        atmosphere.frame=bounds
        closeButton.frame=layout.close;cover.frame=layout.cover
        title.frame=layout.title
        artist.frame=layout.artist;favorite.frame=layout.favorite
        title.font=NSFont.systemFont(ofSize:layout.titleSize,weight:.bold)
        artist.font=NSFont.systemFont(ofSize:layout.artistSize,weight:.medium)
        slider.frame=layout.progress;elapsed.frame=layout.elapsed;remaining.frame=layout.remaining
        previous.frame=layout.previous;playPause.frame=layout.play;next.frame=layout.next
        lyricHost.frame=layout.lyrics;layoutLyricPanes();retry.frame=layout.retry

    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{pauseUpdates(clear:true)}
        else{startIfNeeded()}
    }
    func setVisible(_ active:Bool){
        guard !stopped else{return}
        let changed=visible != active
        visible=active
        if active{startIfNeeded()}else if changed{pauseUpdates(clear:true)}
    }
    func setAnimationsActive(_ active:Bool){
        guard !stopped,animationsActive != active else{return}
        animationsActive=active;timer?.invalidate();timer=nil
        if !active{atmosphere.setMotionEnabled(false)}
        startIfNeeded()
    }
    private func startIfNeeded(){
        guard !stopped,visible,window != nil,timer==nil else{return}
        // The first native layout is allowed to finish before touching playback
        // or requesting artwork/lyrics. Timer callbacks never enter SwiftUI.
        motionAllowed = animationsActive && !UserDefaults.standard.bool(forKey:"noiseDisableMotion") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        lyricPane.reduceMotion = !motionAllowed;mixPane.reduceMotion = !motionAllowed
        // Keep the artwork-derived atmosphere static; perpetual full-window
        // layer drift was expensive even with no lyrics or user interaction.
        atmosphere.setMotionEnabled(false)
        let interval:TimeInterval=motionAllowed && player.playing ? 1.0/15:0.25
        timerInterval=interval
        let clock=Timer(timeInterval:interval,repeats:true){[weak self] _ in
            MainActor.assumeIsolated{if let self{self.tick()}}
        }
        clock.tolerance=interval*0.12
        timer=clock;RunLoop.main.add(clock,forMode:.common)
        // Occlusion controls animation cadence, not static content. Sample
        // after mounting even if the window has not yet received an occlusion event.
        DispatchQueue.main.async{[weak self] in self?.tick()}
    }
    private func pauseUpdates(clear:Bool){
        timer?.invalidate();timer=nil
        atmosphere.setMotionEnabled(false)
        artworkTask?.cancel();artworkTask=nil
        cancelLyrics();discardMixPreview()
        if clear{artKey=nil;if !lyricPane.hasPage{lyricKey=nil};lastControlClock=0}
    }
    func stop(){
        stopped=true;pauseUpdates(clear:true)
        lyricPane.seek=nil;mixPane.seek=nil
    }
    private func cancelLyrics(){
        lyricTask?.cancel();lyricTask=nil;lyricToken=UUID();deadline=nil
    }
    private func tick(){
        guard visible,!stopped,window != nil,let model,model.expandedPlayer else{return}
        let wantedInterval:TimeInterval=motionAllowed && player.playing ? 1.0/15:0.25
        if timerInterval != wantedInterval{timer?.invalidate();timer=nil;startIfNeeded()}
        let now=ProcessInfo.processInfo.systemUptime
        // Frame-rate drawing is local to the lyric canvas. Model polling and
        // controls are rate-limited independently of rendering.
        if now-lastControlClock>=0.125 {
        lastControlClock=now
        let currentTheme=model.theme.rawValue+"|"+model.paletteID
        if themeKey != currentTheme{
            themeKey=currentTheme
            let rgb:UInt32=model.theme == .oled ? 0x000000 : (model.theme == .monochrome ? 0x101010:(model.appearance(dark:true)?.background ?? 0x202020))
            atmosphere.setFallback(rgb:rgb)
        }
        let song=player.track
        let account=model.account?.id ?? "local"
        let artworkKey=artworkIdentity(song,model:model)
        let key=lyricIdentity(song,model:model)
        // The rendered incoming face becomes the primary face, without a
        // redundant flip or clearing a lyric page that is already prepared.
        let handoff=mixIndex==player.index && mixIndex != nil && (mixArtKey==artworkKey || mixLyricKey==key)
        let prefetchedArtwork=handoff && mixArtKey==artworkKey ? mixArtwork:nil
        let prefetchedTexture=handoff && mixArtKey==artworkKey ? mixTexture:nil
        if handoff{
            cover.finishMix(promote:mixArtKey==artworkKey)
            if mixLyricKey==key,mixPane.hasPage{
                let upgrade=mixLyricTask != nil
                cancelLyrics();let previous=lyricPane;lyricPane=mixPane;mixPane=previous
                lyricPane.seek={[weak self] time in self?.player.seek(time)}
                mixPane.seek=nil;lyricKey=key;retry.isHidden=true
                if upgrade,let song{beginLyrics(model.expandedLyricsRequest(for:song))}
            }
            discardMixPreview()
        }
        if artKey != artworkKey || handoff{
            artKey=artworkKey;current=song
            lastLiked=nil;lastPosition = -1;lastLyricPosition = -1
            title.title=song?.title ?? "Sin canción";artist.title=song?.artistLabel ?? ""
            title.isEnabled=song != nil;artist.isEnabled=song != nil
            artworkTask?.cancel()
            let back=player.index<previousIndex
            previousIndex=player.index
            if artAccount != account || song==nil{
                cover.clear();setAtmosphere(nil,animated:false)
                artAccount=account
            }
            if let prefetchedArtwork{
                cover.install(prefetchedArtwork,animated:false,back:false,duration:0)
                if let prefetchedTexture{setAtmosphere(prefetchedTexture,animated:motionAllowed)}
                else{
                    artworkTask=Task{[weak self] in
                        let work=Task.detached(priority:.utility){ExpandedCoverAtmosphere.texture(from:prefetchedArtwork)}
                        let texture=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                        guard let self,!Task.isCancelled,self.artKey==artworkKey,!self.stopped else{return}
                        self.setAtmosphere(texture,animated:self.motionAllowed)
                    }
                }
            }else if let song{
                artworkTask=Task{[weak self,weak model] in
                    let image=await model?.artwork(song,maxPixel:1024)
                    guard let self,!Task.isCancelled,self.artKey==artworkKey,!self.stopped,
                          self.player.track?.id==song.id else{return}
                    guard let cg=image?.cgImage(forProposedRect:nil,context:nil,hints:nil)else{
                        self.cover.clearCurrentArtwork();self.setAtmosphere(nil,animated:self.motionAllowed);return
                    }
                    let raw=UserDefaults.standard.double(forKey:"coverDuration")
                    let seconds=max(0.48,min(2,raw>0 ? raw/1000:0.82))
                    self.cover.install(cg,animated:self.motionAllowed && !handoff,back:back,duration:seconds)
                    let work=Task.detached(priority:.utility){ExpandedCoverAtmosphere.texture(from:cg)}
                    let texture=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                    guard !Task.isCancelled,self.artKey==artworkKey,!self.stopped,self.player.track?.id==song.id else{return}
                    self.setAtmosphere(texture,animated:self.motionAllowed)
                }
            }
        }
        if lyricKey != key{
            lyricKey=key;cancelLyrics();retry.isHidden=true
            lyricPane.reset(message:song==nil ? "Sin canción":"Buscando letra…")
            if let song{beginLyrics(model.expandedLyricsRequest(for:song))}
        }
        updateMixPreview(model:model,now:now)
        if let deadline,now>=deadline{
            cancelLyrics()
            if !lyricPane.hasPage{lyricPane.reset(message:"No se pudo obtener la letra");retry.isHidden=false}
            log.debug("lyric deadline reached")
        }
        if let song{
            let liked=model.isLiked(song)
            if lastLiked != liked{
                lastLiked=liked
                configure(favorite,liked ? "heart.fill":"heart","Favorito",#selector(toggleFavorite),size:22)
            }
        }
        if lastPlaying != player.playing{
            lastPlaying=player.playing
            configure(playPause,player.playing ? "pause.fill":"play.fill",player.playing ? "Pausar":"Reproducir",#selector(togglePlayback),size:30)
        }
        let end=player.timelineDuration,position=player.timelinePosition
        if end.isFinite,position.isFinite{
            let maximum=max(0.001,end)
            if slider.maxValue != maximum{slider.maxValue=maximum;remaining.stringValue=durationLabel(end)}
            if slider.doubleValue != position{slider.doubleValue=min(maximum,max(0,position))}
            if position.rounded(.down) != lastPosition.rounded(.down){elapsed.stringValue=durationLabel(position)}
            lastPosition=position
        }
        slider.isEnabled=song != nil && end.isFinite && end>0
        }
        let sample=player.position
        if sample != lastLyricPosition || !player.playing || player.loading{
            lastLyricPosition=sample;lastLyricClock=now
        }
        let interpolation=player.playing && !player.loading ? min(0.25,max(0,now-lastLyricClock)):0
        if let clock=player.expandedMixClock,clock.index==player.index,
           let incoming=clock.incomingIndex,incoming==mixIndex,
           let position=clock.incomingSeconds,clock.transitionDuration>0{
            let delta=player.playing && !player.loading ? min(0.25,max(0,now-player.expandedMixSampleTime)):0
            let progress=min(1,clock.coverProgress+delta/clock.transitionDuration)
            let edges=MixPresentationEdges(progress:progress,duration:clock.transitionDuration,motion:motionAllowed)
            if mixEdges != edges{
                mixEdges=edges;cover.showMix(edges);layoutLyricPanes()
            }
            lyricPane.advance(to:min(clock.duration,clock.seconds+delta*clock.rate),clock:now)
            mixPane.advance(to:position+max(0,delta-clock.incomingDelayRemaining)*clock.incomingRate,clock:now)
        }else{
            if mixEdges != nil{
                mixEdges=nil;cover.finishMix(promote:false);layoutLyricPanes()
                cover.setMixArtwork(mixArtwork)
                retry.isHidden=lyricPane.hasPage || deadline != nil || current==nil
            }
            lyricPane.advance(to:sample+interpolation,clock:now)
        }
    }
    private func artworkIdentity(_ song:Track?,model:AppModel)->String{
        (model.account?.id ?? "local")+"|"+(song?.id ?? "")+"|"+(song?.coverKey ?? "")+"|"+String(model.isOffline)
    }
    private func lyricIdentity(_ song:Track?,model:AppModel)->String{
        [model.account?.id ?? "local",song?.id ?? "",String(model.isOffline),model.lyricPrefs.effectiveProvider.rawValue,String(model.lyricPrefs.wordSync),String(model.lyricPrefs.preferKanji)].joined(separator:"|")
    }
    private func layoutLyricPanes(){
        let area=lyricHost.bounds
        if let edges=mixEdges{
            retry.isHidden=true
            // Don't animate the readable outgoing page away before the
            // incoming document is ready. Once ready both use the same edges.
            let displayEdges=mixPane.hasPage ? edges:MixPresentationEdges(progress:0.5,duration:100,motion:false)
            let pair=ExpandedMixLyricLayout(size:area.size,edges:displayEdges)
            lyricPane.frame=pair.outgoing;mixPane.frame=pair.incoming
            lyricPane.alphaValue=CGFloat(1-displayEdges.exit);mixPane.alphaValue=CGFloat(displayEdges.enter)
            mixPane.isHidden=false
        }else{
            lyricPane.frame=area;lyricPane.alphaValue=1
            mixPane.isHidden=true;mixPane.alphaValue=1
        }
    }
    private func discardMixPreview(){
        mixToken=UUID();mixArtTask?.cancel();mixLyricTask?.cancel()
        mixArtTask=nil;mixLyricTask=nil;mixDeadline=nil;mixMissingSince=nil
        mixIndex=nil;mixArtKey=nil;mixLyricKey=nil;mixArtwork=nil;mixTexture=nil
        mixEdges=nil;cover.finishMix(promote:false);cover.setMixArtwork(nil)
        mixPane.reset(message:"Buscando letra…");layoutLyricPanes()
    }
    private func updateMixPreview(model:AppModel,now:TimeInterval){
        guard let candidate=player.expandedMixCandidate else{
            if mixIndex != nil{
                if mixMissingSince==nil{mixMissingSince=now}
                // The PCM clock can report a boundary before the song index
                // changes. Retain prefetched pages across that short gap.
                if let since=mixMissingSince,now-since>2{discardMixPreview()}
            }
            return
        }
        mixMissingSince=nil
        let art=artworkIdentity(candidate.track,model:model),lyrics=lyricIdentity(candidate.track,model:model)
        if mixIndex==candidate.index,mixArtKey==art,mixLyricKey==lyrics{
            if let mixDeadline,now>=mixDeadline{
                mixLyricTask?.cancel();mixLyricTask=nil;self.mixDeadline=nil
                if !mixPane.hasPage{mixPane.reset(message:"No se pudo obtener la letra")}
            }
            return
        }
        discardMixPreview();mixIndex=candidate.index;mixArtKey=art;mixLyricKey=lyrics
        let token=mixToken,song=candidate.track
        // At most one extra cover and lyric document, exclusively in the
        // visible expanded player. No additional animation timers.
        mixArtTask=Task{[weak self,weak model] in
            let image=await model?.artwork(song,maxPixel:1024)
            guard let self,!Task.isCancelled,self.mixToken==token,!self.stopped,
                  let cg=image?.cgImage(forProposedRect:nil,context:nil,hints:nil) else{return}
            self.mixArtwork=cg;self.cover.setMixArtwork(cg)
            let work=Task.detached(priority:.utility){ExpandedCoverAtmosphere.texture(from:cg)}
            let texture=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard !Task.isCancelled,self.mixToken==token,!self.stopped else{return}
            self.mixTexture=texture
        }
        let request=model.expandedLyricsRequest(for:song)
        mixDeadline=now+12
        mixLyricTask=Task.detached(priority:.utility){[weak self] in
            await request.run{[weak self] page in
                await MainActor.run{[weak self] in
                    guard let self,self.mixToken==token,!self.stopped,self.model?.expandedPlayer==true,
                          self.model?.account?.id==request.accountID,
                          let deadline=self.mixDeadline,ProcessInfo.processInfo.systemUptime<deadline else{return}
                    self.mixPane.install(page);self.layoutLyricPanes()
                }
            }
            guard !Task.isCancelled else{return}
            await MainActor.run{[weak self] in
                guard let self,self.mixToken==token,!self.stopped else{return}
                self.mixDeadline=nil;self.mixLyricTask=nil
                if !self.mixPane.hasPage{self.mixPane.reset(message:"Sin letra disponible")}
            }
        }
    }
    private func setAtmosphere(_ image:CGImage?,animated:Bool){
        atmosphere.setImage(image,animated:animated)
    }
    private func beginLyrics(_ request:ExpandedLyricsRequest){
        cancelLyrics()
        let token=lyricToken
        deadline=ProcessInfo.processInfo.systemUptime+12
        log.debug("lyric lookup scheduled")
        // No structured wait on the UI actor: even a stuck provider cannot
        // prevent exit, playback or the deadline from being processed.
        lyricTask=Task.detached(priority:.utility){[weak self] in
            do{try await Task.sleep(for:.milliseconds(250))}catch{return}
            await request.run{[weak self] page in
                await MainActor.run{[weak self] in
                    guard let self,self.lyricToken==token,!self.stopped,self.player.track?.id==request.track.id,
                          self.model?.expandedPlayer==true,self.model?.account?.id==request.accountID,
                          let deadline=self.deadline,ProcessInfo.processInfo.systemUptime<deadline else{return}
                    self.lyricPane.install(page);self.retry.isHidden=true
                    self.log.debug("lyric page delivered")
                }
            }
            guard !Task.isCancelled else{return}
            await MainActor.run{[weak self] in
                guard let self,self.lyricToken==token,!self.stopped,self.player.track?.id==request.track.id,self.model?.expandedPlayer==true,self.model?.account?.id==request.accountID else{return}
                self.deadline=nil;self.lyricTask=nil
                if !self.lyricPane.hasPage{self.lyricPane.reset(message:"Sin letra disponible");self.retry.isHidden=false}
            }
        }
    }
    @objc private func exitExpanded(){stop();model?.closeExpandedPlayer()}
    @objc private func previousTrack(){player.previous()}
    @objc private func nextTrack(){player.next()}
    @objc private func togglePlayback(){player.toggle()}
    @objc private func toggleFavorite(){if let current{model?.toggleFavorite(current)}}
    @objc private func seek(){player.seekTimeline(slider.doubleValue)}
    @objc private func retryLyrics(){lyricKey=nil}
    @objc private func openAlbum(){
        guard let current,let model else{return}
        exitExpanded();model.navigate(.album(current.albumKey))
    }
    @objc private func openArtist(){
        guard let current,let model else{return}
        var seen=Set<String>()
        let names=([current.artist]+(current.artists ?? [])).filter{!$0.isEmpty && seen.insert($0.folded).inserted}
        if names.count<=1{exitExpanded();model.navigate(.artist((names.first ?? current.artist).folded));return}
        let menu=NSMenu()
        for name in names{
            let item=NSMenuItem(title:name,action:#selector(selectArtist(_:)),keyEquivalent:"")
            item.target=self;item.representedObject=name;menu.addItem(item)
        }
        menu.popUp(positioning:nil,at:NSPoint(x:0,y:artist.bounds.height),in:artist)
    }
    @objc private func selectArtist(_ item:NSMenuItem){
        guard let name=item.representedObject as? String,let model else{return}
        exitExpanded();model.navigate(.artist(name.folded))
    }
}

/// Pure native drawing; no audio tap, no audio-thread lock and no SwiftUI
/// TimelineView. Only the tiny title rectangle is invalidated.
@MainActor
private final class ExpandedWhiteSliderCell:NSSliderCell{
    override func drawBar(inside rect:NSRect,flipped:Bool){
        let track=NSRect(x:rect.minX,y:rect.midY-1.5,width:rect.width,height:3)
        NSColor.white.withAlphaComponent(isEnabled ? 0.29:0.15).setFill()
        NSBezierPath(roundedRect:track,xRadius:1.5,yRadius:1.5).fill()
        let span=maxValue-minValue
        let progress=span>0 ? max(0,min(1,(doubleValue-minValue)/span)):0
        let filled=NSRect(x:track.minX,y:track.minY,width:track.width*CGFloat(progress),height:track.height)
        if filled.width>0{
            NSColor.white.withAlphaComponent(isEnabled ? 0.96:0.4).setFill()
            NSBezierPath(roundedRect:filled,xRadius:1.5,yRadius:1.5).fill()
        }
    }
    override func drawKnob(_ knobRect:NSRect){
        let diameter=min(10,knobRect.width,knobRect.height)
        let dot=NSRect(x:knobRect.midX-diameter/2,y:knobRect.midY-diameter/2,width:diameter,height:diameter)
        NSColor.white.withAlphaComponent(isEnabled ? 1:0.4).setFill()
        NSBezierPath(ovalIn:dot).fill()
    }
}
