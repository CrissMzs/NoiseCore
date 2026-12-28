import AppKit
import SwiftUI
import NoiseCore
import os

/// SwiftUI owns only this mount point. No SwiftUI lyric tree, animation
/// timeline, geometry reader, observed player or presentation modifier lives
/// inside the expanded player's render graph.
@MainActor
struct FullPlayer:NSViewRepresentable {
    let model:AppModel
    let player:NativePlayer
    @Environment(\.noiseVisualsActive) private var visualsActive
    func makeNSView(context:Context)->ExpandedNativePlayerView{
        ExpandedNativePlayerView(model:model,player:player)
    }
    func updateNSView(_ view:ExpandedNativePlayerView,context:Context){view.setVisible(visualsActive)}
    static func dismantleNSView(_ view:ExpandedNativePlayerView,coordinator:()){view.stop()}
}

@MainActor
final class ExpandedNativePlayerView:NSView {
    private weak var model:AppModel?
    private let player:NativePlayer
    private let log=Logger(subsystem:"com.noise.core",category:"ExpandedPlayer")
    private let cover=NSImageView()
    private let title=NSButton(),artist=NSButton(),favorite=NSButton(),closeButton=NSButton()
    private let previous=NSButton(),playPause=NSButton(),next=NSButton()
    private let elapsed=NSTextField(labelWithString:"0:00"),remaining=NSTextField(labelWithString:"0:00")
    private let slider=NSSlider(value:0,minValue:0,maxValue:1,target:nil,action:nil)
    private let waves=ExpandedTitleWaveView()
    private let lyricPane=ExpandedNativeLyricView()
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
    private var stopped=false
    private var didRenderInitialFrame=false
    private var lastPlaying:Bool?
    private var lastLiked:Bool?
    private var lastPosition:Double = -1
    private var lastLyricPosition:Double = -1
    private var lastLyricClock:TimeInterval=0
    private var motionAllowed=false
    private var themeKey:String?
    override var isFlipped:Bool{true}

    init(model:AppModel,player:NativePlayer){
        self.model=model;self.player=player
        super.init(frame:.zero)
        wantsLayer=true
        layer?.backgroundColor=NSColor(white:0.125,alpha:1).cgColor
        appearance=NSAppearance(named:.darkAqua)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer=true;cover.layer?.cornerRadius=18;cover.layer?.masksToBounds=true
        cover.layer?.backgroundColor=NSColor(white:0.21,alpha:1).cgColor
        cover.image=NSImage(systemSymbolName:"music.note",accessibilityDescription:"Portada")
        configure(closeButton,"arrow.down.right.and.arrow.up.left","Cerrar pantalla completa",#selector(exitExpanded),size:20)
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
            field.textColor=NSColor(white:0.72,alpha:1);field.alignment = .center
        }
        slider.isContinuous=false;slider.target=self;slider.action=#selector(seek)
        retry.target=self;retry.action=#selector(retryLyrics);retry.isHidden=true
        lyricPane.seek={[weak self] time in self?.player.seek(time)}
        // No auxiliary layers cover the exit button.
        let views:[NSView]=[cover,waves,title,artist,favorite,elapsed,slider,remaining,previous,playPause,next,lyricPane,retry,closeButton]
        for view in views{addSubview(view)}
        log.debug("mounted expanded player")
    }
    required init?(coder:NSCoder){return nil}

    private func configure(_ button:NSButton,_ symbol:String,_ label:String,_ action:Selector,size:CGFloat){
        button.target=self;button.action=action;button.isBordered=false
        button.imagePosition = .imageOnly
        button.contentTintColor = .white
        button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)?
            .withSymbolConfiguration(.init(pointSize:size,weight:.medium))
        button.toolTip=label;button.setAccessibilityLabel(label)
    }
    private func textButton(_ button:NSButton,action:Selector,size:CGFloat,weight:NSFont.Weight){
        button.target=self;button.action=action;button.isBordered=false
        button.alignment = .left;button.font=NSFont.systemFont(ofSize:size,weight:weight)
        button.cell?.lineBreakMode = .byTruncatingTail;button.contentTintColor = .white
    }
    override func layout(){
        super.layout()
        let w=bounds.width,h=bounds.height
        let left=max(120,min(430,w*0.43-30)),art=max(48,min(left,h-254))
        let x=max(16,w*0.025),y=max(48,(h-(art+164))/2)
        closeButton.frame=NSRect(x:16,y:9,width:38,height:35)
        cover.frame=NSRect(x:x+(left-art)/2,y:y,width:art,height:art)
        let titleY=y+art+10
        waves.frame=NSRect(x:x,y:titleY,width:max(1,left-39),height:32)
        title.frame=waves.frame
        artist.frame=NSRect(x:x,y:titleY+31,width:max(1,left-39),height:24)
        favorite.frame=NSRect(x:x+left-37,y:titleY,width:37,height:51)
        let barY=titleY+61
        elapsed.frame=NSRect(x:x,y:barY,width:40,height:25)
        slider.frame=NSRect(x:x+40,y:barY,width:max(1,left-80),height:25)
        remaining.frame=NSRect(x:x+left-40,y:barY,width:40,height:25)
        let mid=x+left/2
        previous.frame=NSRect(x:mid-112,y:barY+36,width:56,height:50)
        playPause.frame=NSRect(x:mid-28,y:barY+36,width:56,height:50)
        next.frame=NSRect(x:mid+56,y:barY+36,width:56,height:50)
        let lyricsX=x+left+36
        lyricPane.frame=NSRect(x:lyricsX,y:42,width:max(1,w-lyricsX-25),height:max(1,h-76))
        retry.frame=NSRect(x:lyricsX+(lyricPane.frame.width-112)/2,y:h/2+26,width:112,height:30)
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{pauseUpdates(clear:true)}
        else{startIfNeeded()}
    }
    func setVisible(_ active:Bool){
        guard visible != active else{return}
        visible=active
        if active{startIfNeeded()}else{pauseUpdates(clear:true)}
    }
    private func startIfNeeded(){
        guard !stopped,visible,window != nil,timer==nil else{return}
        // The first native layout is allowed to finish before touching playback
        // or requesting artwork/lyrics. Timer callbacks never enter SwiftUI.
        motionAllowed = !UserDefaults.standard.bool(forKey:"noiseDisableMotion") && !UserDefaults.standard.bool(forKey:"noiseDisableWaves") && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let clock=Timer(timeInterval:1.0/12,repeats:true){[weak self] _ in
            MainActor.assumeIsolated{if let self{self.tick()}}
        }
        timer=clock;RunLoop.main.add(clock,forMode:.default)
    }
    private func pauseUpdates(clear:Bool){
        timer?.invalidate();timer=nil
        artworkTask?.cancel();artworkTask=nil
        cancelLyrics()
        if clear{artKey=nil;lyricKey=nil;didRenderInitialFrame=false}
    }
    func stop(){
        stopped=true;pauseUpdates(clear:true)
        lyricPane.seek=nil
    }
    private func cancelLyrics(){
        lyricTask?.cancel();lyricTask=nil;lyricToken=UUID();deadline=nil
    }
    private func tick(){
        guard visible,!stopped,window != nil,let model,model.expandedPlayer else{return}
        if !didRenderInitialFrame{didRenderInitialFrame=true;log.debug("first native frame");return}
        let currentTheme=model.theme.rawValue+"|"+model.paletteID
        if themeKey != currentTheme{
            themeKey=currentTheme
            let rgb:UInt32=model.theme == .monochrome ? 0x202020 : model.theme == .oled ? 0x000000 : (model.appearance(dark:true)?.background ?? 0x171520)
            layer?.backgroundColor=NSColor(srgbRed:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1).cgColor
        }
        let song=player.track
        let account=model.account?.id ?? "local"
        let artworkKey=account+"|"+(song?.id ?? "")+"|"+(song?.coverKey ?? "")+"|"+String(model.isOffline)
        if artKey != artworkKey{
            artKey=artworkKey;current=song
            lastLiked=nil;lastPosition = -1;lastLyricPosition = -1
            title.title=song?.title ?? "Sin canción";artist.title=song?.artistLabel ?? ""
            artworkTask?.cancel()
            cover.image=NSImage(systemSymbolName:"music.note",accessibilityDescription:"Portada")
            if let song{
                artworkTask=Task{[weak self,weak model] in
                    let image=await model?.artwork(song,maxPixel:768)
                    guard let self,!Task.isCancelled,self.artKey==artworkKey,!self.stopped else{return}
                    if let image{self.cover.image=image}
                }
            }
        }
        let key=[account,song?.id ?? "",String(model.isOffline),model.lyricPrefs.effectiveProvider.rawValue,String(model.lyricPrefs.wordSync),String(model.lyricPrefs.preferKanji)].joined(separator:"|")
        if lyricKey != key{
            lyricKey=key;cancelLyrics();retry.isHidden=true
            lyricPane.reset(message:song==nil ? "Sin canción":"Buscando letra…")
            if let song{beginLyrics(model.expandedLyricsRequest(for:song))}
        }
        let now=ProcessInfo.processInfo.systemUptime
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
        let sample=player.position
        if sample != lastLyricPosition || !player.playing || player.loading{
            lastLyricPosition=sample;lastLyricClock=now
        }
        let interpolation=player.playing && !player.loading ? min(0.25,max(0,now-lastLyricClock)):0
        lyricPane.advance(to:sample+interpolation)
        let animate=player.playing && lyricPane.hasPage && motionAllowed
        waves.setPhase(animate ? now.truncatingRemainder(dividingBy:120)*2:nil)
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
private final class ExpandedTitleWaveView:NSView{
    private var phase:Double?
    func setPhase(_ value:Double?){if phase != value{phase=value;needsDisplay=true}}
    override func hitTest(_ point:NSPoint)->NSView?{nil}
    override func draw(_ dirtyRect:NSRect){
        guard let phase else{return}
        for layer in 0..<2{
            let path=NSBezierPath()
            for step in 0...28{
                let t=Double(step)/28
                let p=NSPoint(x:bounds.width*CGFloat(t),y:bounds.height*CGFloat(0.5+sin(t*Double.pi*3+phase+Double(layer)*1.5)*0.2))
                if step==0{path.move(to:p)}else{path.line(to:p)}
            }
            NSColor.white.withAlphaComponent(layer==0 ? 0.13:0.06).setStroke()
            path.lineWidth=layer==0 ? 2:4;path.stroke()
        }
    }
}

/// Bounded native text rendering. The user can browse the entire document
/// by scrolling, and click timed lines to seek. No scroll-to-row layout,
/// per-word GeometryReaders, masks, or large view trees.
@MainActor
private final class ExpandedNativeLyricView:NSView{
    private var page:ExpandedLyricPage?
    private var message="Buscando letra…"
    private var position=0.0
    private var browsed:Int?
    private var browseUntil:TimeInterval=0
    private var targets:[(NSRect,Double)]=[]
    var seek:((Double)->Void)?
    var hasPage:Bool{page != nil}
    override var isFlipped:Bool{true}
    func reset(message:String){page=nil;self.message=message;browsed=nil;targets=[];needsDisplay=true}
    func install(_ value:ExpandedLyricPage){page=value;browsed=nil;needsDisplay=true}
    func advance(to value:Double){
        guard value.isFinite else{return}
        if browsed != nil,ProcessInfo.processInfo.systemUptime>=browseUntil{browsed=nil;needsDisplay=true}
        guard value != position else{return}
        position=value
        if let page,!page.rows.isEmpty{needsDisplay=true}
    }
    override func scrollWheel(with event:NSEvent){
        guard let page else{return}
        let count=max(page.rows.count,page.plain.count)
        guard count>0 else{return}
        let active=LyricPresentation.active(page.rows,position:position) ?? 0
        let delta=event.scrollingDeltaY
        guard abs(delta)>0.3 else{return}
        browsed=min(count-1,max(0,(browsed ?? active)+(delta<0 ? 1:-1)))
        browseUntil=ProcessInfo.processInfo.systemUptime+5;needsDisplay=true
    }
    override func mouseDown(with event:NSEvent){
        let point=convert(event.locationInWindow,from:nil)
        if let target=targets.first(where:{$0.0.contains(point)}){browsed=nil;seek?(target.1)}
    }
    override func draw(_ dirtyRect:NSRect){
        targets=[]
        guard bounds.width>10,bounds.height>10 else{return}
        guard let page else{drawMessage(message);return}
        if page.instrumental{drawMessage("Instrumental");return}
        let width=max(1,bounds.width-16)
        if page.rows.isEmpty{
            let start=browsed ?? 0
            var y:CGFloat=16
            for line in page.plain.dropFirst(start).prefix(12){
                y+=drawText(attributed(line,active:false,right:false,size:21),x:8,y:y,width:width)+12
                if y>=bounds.height{break}
            }
            return
        }
        let active=LyricPresentation.active(page.rows,position:position)
        let center=browsed ?? max(0,active ?? 0)
        let start=max(0,center-2),end=min(page.rows.count,start+9)
        var y:CGFloat=16
        for i in start..<end{
            let line=page.rows[i],isActive=i==active
            let height=drawText(lineText(line,active:isActive,wordSync:page.wordSync,size:25),x:8,y:y,width:width)
            targets.append((NSRect(x:8,y:y,width:width,height:height),line.time))
            y+=height+14
            if isActive{
                for voice in page.voices.active(at:position,excluding:line).prefix(4){
                    y+=drawText(lineText(voice,active:true,wordSync:page.wordSync,size:18),x:8,y:y,width:width)+8
                    if y>=bounds.height{break}
                }
            }
            if y>=bounds.height{break}
        }
    }
    private func attributed(_ text:String,active:Bool,right:Bool,size:CGFloat)->NSAttributedString{
        let paragraph=NSMutableParagraphStyle();paragraph.alignment=right ? .right:.left
        return NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:size,weight:.bold),.foregroundColor:NSColor.white.withAlphaComponent(active ? 1:0.4),.paragraphStyle:paragraph])
    }
    private func lineText(_ line:LyricLine,active:Bool,wordSync:Bool,size:CGFloat)->NSAttributedString{
        let right=line.vocalRight==true
        guard active,wordSync,let words=line.words,!words.isEmpty else{
            return attributed(String((line.words?.map(\.text).joined() ?? (line.text.isEmpty ? "♪":line.text)).prefix(1000)),active:active,right:right,size:size)
        }
        let paragraph=NSMutableParagraphStyle();paragraph.alignment=right ? .right:.left
        let text=NSMutableAttributedString(string:""),font=NSFont.systemFont(ofSize:size,weight:.bold)
        var budget=1400
        for word in words.prefix(200) where budget>0{
            let progress=word.progress(at:position)
            let alpha=progress.isFinite ? 0.38+CGFloat(progress)*0.62:0.38
            let fragment=String(word.text.prefix(min(500,budget)));budget-=fragment.count
            text.append(NSAttributedString(string:fragment,attributes:[.font:font,.foregroundColor:NSColor.white.withAlphaComponent(alpha),.paragraphStyle:paragraph]))
        }
        return text
    }
    private func drawText(_ text:NSAttributedString,x:CGFloat,y:CGFloat,width:CGFloat)->CGFloat{
        let options:NSString.DrawingOptions=[.usesLineFragmentOrigin,.usesFontLeading]
        let measured=text.boundingRect(with:NSSize(width:width,height:240),options:options).height
        let height=max(24,min(240,ceil(measured)))
        text.draw(with:NSRect(x:x,y:y,width:width,height:height),options:options)
        return height
    }
    private func drawMessage(_ text:String){
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        let value=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:16,weight:.medium),.foregroundColor:NSColor(white:0.7,alpha:1),.paragraphStyle:paragraph])
        value.draw(in:NSRect(x:0,y:max(0,bounds.midY-20),width:bounds.width,height:40))
    }
}
