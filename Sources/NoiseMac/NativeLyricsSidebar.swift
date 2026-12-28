import AppKit
import SwiftUI
import NoiseCore

/// The right rail is a single native drawing surface. Only the explicit share
/// action mounts a SwiftUI sheet; no transport or account publisher observes
/// this view's render tree.
@MainActor
struct DesktopLyricsSidebar:View{
    let model:AppModel
    let player:NativePlayer
    let colors:NoiseColors
    @State private var excerpt:SidebarLyricExcerpt?
    var body:some View{
        NativeLyricsRail(model:model,player:player,colors:colors,onShare:{excerpt=$0})
            .sheet(item:$excerpt){value in LyricExcerpt(track:value.track,document:value.document)}
    }
}

struct SidebarLyricExcerpt:Identifiable{
    let id=UUID()
    let track:Track
    let document:LyricsDocument
}

@MainActor
private struct NativeLyricsRail:NSViewRepresentable{
    let model:AppModel
    let player:NativePlayer
    let colors:NoiseColors
    let onShare:(SidebarLyricExcerpt)->Void
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.noiseWindowContentActive) private var contentActive
    func makeNSView(context:Context)->NativeLyricsSidebarView{
        let view=NativeLyricsSidebarView(model:model,player:player)
        view.onShare=onShare;view.apply(colors:colors);view.setAnimationsActive(visualsActive);view.setVisible(contentActive)
        return view
    }
    func updateNSView(_ view:NativeLyricsSidebarView,context:Context){
        view.onShare=onShare;view.apply(colors:colors);view.setAnimationsActive(visualsActive);view.setVisible(contentActive)
    }
    static func dismantleNSView(_ view:NativeLyricsSidebarView,coordinator:()){view.stop()}
}

@MainActor
final class NativeLyricsSidebarView:NSView{
    private weak var model:AppModel?
    private let player:NativePlayer
    private let canvas=ExpandedNativeLyricView()
    private let heading=NSTextField(labelWithString:"Letras")
    private let title=NSTextField(labelWithString:"")
    private let artist=NSTextField(labelWithString:"")
    private let status=NSTextField(labelWithString:"")
    private let closeButton=NSButton(),download=NSButton(),share=NSButton()
    private let retry=NSButton(title:"Reintentar",target:nil,action:nil)
    private let divider=NSView()
    private var timer:Timer?
    private var task:Task<Void,Never>?
    private var token=UUID()
    private var key:String?
    private var request:ExpandedLyricsRequest?
    private var page:ExpandedLyricPage?
    private var downloaded=false
    private var saving=false
    private var deadline:TimeInterval?
    private var visible=true,stopped=false,animationsActive=true
    private var lastControlClock:TimeInterval=0,lastSampleClock:TimeInterval=0
    private var lastPosition:Double = -1
    private var ink=NSColor.labelColor,muted=NSColor.secondaryLabelColor
    private var appliedPalette:[NSColor]=[]
    var onShare:((SidebarLyricExcerpt)->Void)?
    /// Exposed internally to exercise the actual native lifecycle in XCTest.
    var hasLyricPage:Bool{canvas.hasPage}
    var displayedTrackTitle:String{title.stringValue}
    var running:Bool{timer != nil}
    override var isFlipped:Bool{true}

    init(model:AppModel,player:NativePlayer){
        self.model=model;self.player=player
        super.init(frame:.zero)
        wantsLayer=true;layer?.masksToBounds=true
        heading.font=NSFont.systemFont(ofSize:17,weight:.semibold)
        title.font=NSFont.systemFont(ofSize:15,weight:.semibold)
        artist.font=NSFont.systemFont(ofSize:12,weight:.medium)
        status.font=NSFont.systemFont(ofSize:11,weight:.medium)
        for field in [heading,title,artist,status]{field.lineBreakMode = .byTruncatingTail;field.maximumNumberOfLines=1}
        configure(closeButton,"xmark","Cerrar letras",#selector(closePressed))
        closeButton.setAccessibilityIdentifier("noise.closeLyricsSidebar")
        configure(share,"square.and.arrow.up","Compartir fragmento",#selector(sharePressed))
        configure(download,"arrow.down.circle","Descargar letra",#selector(downloadPressed))
        retry.target=self;retry.action=#selector(retryPressed);retry.isHidden=true
        divider.wantsLayer=true
        canvas.compact=true;canvas.seek={[weak self] time in self?.player.seek(time)}
        canvas.reset(message:"Reproduce una canción")
        let views:[NSView]=[heading,title,artist,status,closeButton,download,share,divider,canvas,retry]
        for view in views{addSubview(view)}
        share.isEnabled=false;download.isEnabled=false
    }
    required init?(coder:NSCoder){return nil}
    private func configure(_ button:NSButton,_ symbol:String,_ label:String,_ action:Selector){
        button.target=self;button.action=action;button.isBordered=false;button.imagePosition = .imageOnly
        button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)?.withSymbolConfiguration(.init(pointSize:15,weight:.medium))
        button.toolTip=label;button.setAccessibilityLabel(label);button.contentTintColor=muted
    }
    func apply(colors:NoiseColors){
        let text=NSColor(colors.text),secondary=NSColor(colors.muted)
        let palette=[text,secondary,NSColor(colors.panel),NSColor(colors.line)]
        guard palette != appliedPalette else{return}
        appliedPalette=palette;ink=text;muted=secondary
        appearance=NSAppearance(named:colors.dark ? .darkAqua:.aqua)
        layer?.backgroundColor=NSColor.clear.cgColor
        divider.layer?.backgroundColor=NSColor(colors.line).cgColor
        heading.textColor=text;title.textColor=text;artist.textColor=secondary;status.textColor=secondary
        for button in [closeButton,download,share]{button.contentTintColor=secondary}
        canvas.ink=text
    }
    override func layout(){
        super.layout()
        let w=max(0,bounds.width),h=max(0,bounds.height),pad:CGFloat=16
        heading.frame=NSRect(x:pad,y:15,width:max(0,w-58),height:25)
        closeButton.frame=NSRect(x:max(0,w-45),y:10,width:32,height:32)
        title.frame=NSRect(x:pad,y:50,width:max(0,w-2*pad),height:20)
        artist.frame=NSRect(x:pad,y:73,width:max(0,w-2*pad),height:17)
        status.frame=NSRect(x:pad,y:100,width:max(0,w-90),height:18)
        share.frame=NSRect(x:max(0,w-78),y:94,width:30,height:28)
        download.frame=NSRect(x:max(0,w-46),y:94,width:30,height:28)
        divider.frame=NSRect(x:pad,y:130,width:max(0,w-2*pad),height:1)
        canvas.frame=NSRect(x:pad,y:139,width:max(0,w-2*pad),height:max(0,h-151))
        retry.frame=NSRect(x:max(0,(w-110)/2),y:min(max(139,h/2+72),max(139,h-36)),width:110,height:28)
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{pause()}else{start()}
    }
    func setVisible(_ active:Bool){
        guard !stopped else{return}
        let changed=visible != active
        visible=active
        if active{start()}else if changed{pause()}
    }
    func setAnimationsActive(_ active:Bool){
        guard active != animationsActive,!stopped else{return}
        animationsActive=active
        // Change the sampling rate without discarding the current page or
        // cancelling a lyric request on a transient occlusion notification.
        timer?.invalidate();timer=nil
        start()
    }
    private func start(){
        guard !stopped,visible,window != nil,timer==nil else{return}
        canvas.reduceMotion = !animationsActive || UserDefaults.standard.bool(forKey:"noiseDisableMotion") || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Wait until the next native run-loop tick so the page can first lay
        // out at its new width, independently of disk/network work.
        let clock=Timer(timeInterval:animationsActive ? 1.0/24:0.25,repeats:true){[weak self] _ in
            MainActor.assumeIsolated{self?.tick()}
        }
        timer=clock;RunLoop.main.add(clock,forMode:.common)
        // Plain window attachment can race with make/updateNSView. Always
        // sample the real track on the next run-loop pass after restoration.
        DispatchQueue.main.async{[weak self] in self?.tick()}
    }
    private func cancelLookup(){
        task?.cancel();task=nil;model?.endSidebarLyrics(token,clear:true);token=UUID();deadline=nil
    }
    private func pause(){
        timer?.invalidate();timer=nil;cancelLookup();key=nil;request=nil;page=nil;saving=false
        lastControlClock=0;lastSampleClock=0;lastPosition = -1
        title.stringValue="";artist.stringValue="";status.stringValue="";downloaded=false;retry.isHidden=true;updateButtons()
        canvas.reset(message:player.track == nil ? "Reproduce una canción":"Buscando letra…")
    }
    func stop(){
        guard !stopped else{return};stopped=true;pause();canvas.seek=nil;onShare=nil
    }
    private func tick(){
        guard visible,!stopped,window != nil,let model,model.lyricsPanelVisible,!model.expandedPlayer else{return}
        let now=ProcessInfo.processInfo.systemUptime
        if now-lastControlClock>=0.15{
            lastControlClock=now
            let track=player.track,prefs=model.lyricPrefs
            let newKey=[model.account?.id ?? "local",track?.id ?? "",String(model.isOffline),prefs.effectiveProvider.rawValue,String(prefs.wordSync),String(prefs.preferKanji)].joined(separator:"|")
            if key != newKey{
                key=newKey;cancelLookup();page=nil;request=nil;downloaded=false;saving=false
                title.stringValue=track?.title ?? "Sin canción";artist.stringValue=track?.artistLabel ?? ""
                status.stringValue="";retry.isHidden=true;updateButtons()
                canvas.reset(message:track==nil ? "Reproduce una canción":"Buscando letra…")
                if let track{begin(model.expandedLyricsRequest(for:track))}
            }
            if let deadline,now>=deadline{
                task?.cancel();task=nil;self.deadline=nil;model.endSidebarLyrics(token,clear:false)
                if !canvas.hasPage{canvas.reset(message:"No se pudo obtener la letra");retry.isHidden=false}
                status.stringValue=page?.document.source?.label ?? ""
            }
        }
        let position=player.position
        if position != lastPosition || !player.playing || player.loading{lastPosition=position;lastSampleClock=now}
        let estimate=player.playing && !player.loading ? min(0.25,max(0,now-lastSampleClock)):0
        canvas.advance(to:position+estimate,clock:now)
    }
    private func accepts(_ request:ExpandedLyricsRequest,token:UUID)->Bool{
        !stopped && visible && window != nil && self.token==token && model?.lyricsPanelVisible==true && model?.expandedPlayer==false && model?.account?.id==request.accountID && player.track?.id==request.track.id
    }
    private func begin(_ request:ExpandedLyricsRequest){
        self.request=request
        let stamp=token;deadline=ProcessInfo.processInfo.systemUptime+12
        model?.beginSidebarLyrics(stamp);status.stringValue="Buscando…"
        task=Task.detached(priority:.utility){[weak self] in
            do{try await Task.sleep(for:.milliseconds(100))}catch{return}
            await request.run{[weak self] result in
                await MainActor.run{[weak self] in
                    guard let self,self.accepts(request,token:stamp),let deadline=self.deadline,ProcessInfo.processInfo.systemUptime<deadline else{return}
                    // A provider upgrade must not undo an explicit save/delete
                    // performed while the lookup was in flight.
                    if self.page==nil{self.downloaded=result.downloaded}
                    self.page=result;self.canvas.install(result);self.retry.isHidden=true
                    self.model?.presentSidebarLyrics(stamp,trackID:request.track.id,rows:result.rows)
                    self.status.stringValue=result.document.source?.label ?? "Letra local"
                    self.updateButtons()
                }
            }
            guard !Task.isCancelled else{return}
            await MainActor.run{[weak self] in
                guard let self,self.accepts(request,token:stamp)else{return}
                self.task=nil;self.deadline=nil;self.model?.endSidebarLyrics(stamp,clear:false)
                if !self.canvas.hasPage{self.status.stringValue="";self.canvas.reset(message:"Sin letra disponible");self.retry.isHidden=false}
            }
        }
    }
    private func updateButtons(){
        share.isEnabled=page?.hasText==true
        configure(download,downloaded ? "checkmark.circle.fill":"arrow.down.circle",downloaded ? "Eliminar letra descargada":"Descargar letra",#selector(downloadPressed))
        download.isEnabled = !saving && (downloaded || page?.hasText==true)
    }
    @objc private func closePressed(){setVisible(false);model?.setLyricsSidebar(false)}
    @objc private func retryPressed(){key=nil;lastControlClock=0}
    @objc private func sharePressed(){if let request,let page,page.hasText{onShare?(SidebarLyricExcerpt(track:request.track,document:page.document))}}
    @objc private func downloadPressed(){
        guard !saving,let page,let request,page.hasText || downloaded else{return}
        let removing=downloaded,document=page.document,stamp=token
        saving=true;updateButtons()
        // Disk I/O is never performed during a button action or layout. A save
        // explicitly requested by the user may complete even after closing.
        Task{[weak self] in
            let error=await Task.detached(priority:.utility){()->String? in
                do{
                    if removing{try request.store.removeState(name:request.downloadKey)}
                    else{try request.store.write(document,name:request.downloadKey)}
                    return nil
                }catch{return error.localizedDescription}
            }.value
            guard let self,self.accepts(request,token:stamp)else{return}
            self.saving=false
            if let error{self.status.stringValue="No se pudo guardar";self.model?.notification=error}
            else{self.downloaded = !removing}
            self.updateButtons()
        }
    }
}
