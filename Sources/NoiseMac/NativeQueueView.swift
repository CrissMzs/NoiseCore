import AppKit
import SwiftUI
import Combine
import NoiseCore

/// AppKit recycles a small number of cells regardless of how long the
/// persisted queue is. The table receives a coalesced presentation snapshot,
/// not the transport clock or the account/room polling loop.
@MainActor
struct NativeQueueList:NSViewRepresentable{
    let model:AppModel
    @Environment(\.noiseWindowContentActive) private var contentActive
    func makeNSView(context:Context)->NativeQueueTable{
        NativeQueueTable(model:model)
    }
    func updateNSView(_ view:NativeQueueTable,context:Context){view.setVisible(contentActive)}
    static func dismantleNSView(_ view:NativeQueueTable,coordinator:()){view.close()}
}

@MainActor
final class NativeQueueTable:NSView,NSTableViewDataSource,NSTableViewDelegate{
    private weak var model:AppModel?
    private let scroll=NSScrollView(),table=NSTableView()
    private var changes:AnyCancellable?
    private var rows:[VisibleQueueRow]=[]
    private var currentIndex=0
    private var automatic=Set<String>()
    private var readOnly=false,canReorder=false,playing=false
    private var visible=true
    private var closed=false
    private var firstReload=true
    private var revision:UInt=0
    private var orderRevision:UInt=0
    private let cellID=NSUserInterfaceItemIdentifier("noise.queue.row")

    init(model:AppModel){
        self.model=model
        super.init(frame:.zero)
        let column=NSTableColumn(identifier:NSUserInterfaceItemIdentifier("queue"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView=nil;table.rowHeight=58
        table.autoresizingMask=[.width]
        table.intercellSpacing=NSSize(width:0,height:2)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.allowsEmptySelection=true
        table.dataSource=self;table.delegate=self
        scroll.documentView=table;scroll.hasVerticalScroller=true
        scroll.drawsBackground=false;scroll.borderType = .noBorder
        scroll.autohidesScrollers=true
        addSubview(scroll)
        let player=model.player
        let publishers:[AnyPublisher<Void,Never>]=[
            player.$queue.map{_ in ()}.eraseToAnyPublisher(),
            player.$index.removeDuplicates().map{_ in ()}.eraseToAnyPublisher(),
            player.$automaticIDs.removeDuplicates().map{_ in ()}.eraseToAnyPublisher(),
            player.$playing.removeDuplicates().map{_ in ()}.eraseToAnyPublisher(),
            model.$displayedRemoteQueue.map{_ in ()}.eraseToAnyPublisher(),
            model.transportChanges,model.artworkChanges
        ]
        changes=Publishers.MergeMany(publishers)
            .receive(on:RunLoop.main)
            .throttle(for:.milliseconds(100),scheduler:RunLoop.main,latest:true)
            .sink{[weak self] _ in self?.refresh()}
        refresh()
    }
    required init?(coder:NSCoder){return nil}
    override func layout(){
        super.layout()
        scroll.frame=bounds
        resizeDocument()
    }
    private func resizeDocument(){
        let width=max(1,scroll.contentSize.width)
        let height=max(scroll.contentSize.height,CGFloat(rows.count)*(table.rowHeight+table.intercellSpacing.height))
        let size=NSSize(width:width,height:height)
        if table.frame.size != size{
            table.setFrameSize(size)
            table.sizeLastColumnToFit()
        }
    }
    private func refreshAfterAttachment(){
        DispatchQueue.main.async{[weak self] in
            guard let self,self.window != nil else{return}
            self.refresh()
        }
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{cancelCellArtwork()}else if visible{refreshAfterAttachment()}
    }
    func setVisible(_ active:Bool){
        guard active != visible,!closed else{return}
        visible=active
        if active{refreshAfterAttachment()}else{cancelCellArtwork()}
    }
    func close(){
        guard !closed else{return}
        closed=true;changes?.cancel();changes=nil
        cancelCellArtwork()
        table.delegate=nil;table.dataSource=nil
        rows=[]
    }
    private func cancelCellArtwork(){
        table.enumerateAvailableRowViews{row,_ in
            for view in row.subviews{(view as? NativeQueueCell)?.cancelArtwork()}
        }
    }
    private func refresh(){
        guard visible,!closed,let model else{return}
        // Read the coherent state after @Published has completed its setter.
        let player=model.player
        rows=model.visibleQueue()
        currentIndex=model.visibleQueueIndex
        automatic=player.automaticIDs
        readOnly=model.queueReadOnly
        canReorder = !readOnly && !player.shareSession && !player.remoteDisplay
        playing=player.playing
        revision &+= 1;orderRevision=player.queueRevision
        table.reloadData()
        resizeDocument()
        if firstReload,!rows.isEmpty,window != nil,bounds.width>1,bounds.height>1{
            firstReload=false
            if let row=rows.firstIndex(where:{$0.id==currentIndex}){table.scrollRowToVisible(row)}
        }
    }
    var presentedRowCount:Int{rows.count}
    var presentedDocumentSize:NSSize{table.frame.size}
    func numberOfRows(in tableView:NSTableView)->Int{presentedRowCount}
    func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView?{
        guard rows.indices.contains(row),let model else{return nil}
        let value=rows[row]
        let cell=(tableView.makeView(withIdentifier:cellID,owner:self) as? NativeQueueCell) ?? NativeQueueCell(frame:.zero)
        cell.identifier=cellID
        let actual=value.id==currentIndex
        cell.configure(model:model,row:value,current:actual,playing:playing,automatic:automatic.contains(value.track.id),
                       readOnly:readOnly,canReorder:canReorder && value.id>currentIndex,
                       canMoveUp:value.id>currentIndex+1,canMoveDown:value.id<rows.count-1,
                       visible:visible && window != nil)
        let stamp=revision
        cell.action={[weak self] action in self?.perform(action,row:value,stamp:stamp)}
        return cell
    }
    private func perform(_ action:NativeQueueCell.Action,row:VisibleQueueRow,stamp:UInt){
        guard !closed,stamp==revision,let model,!model.queueReadOnly,model.player.queueRevision==orderRevision,
              model.player.queue.indices.contains(row.id),model.player.queue[row.id].id==row.track.id else{return}
        let player=model.player
        switch action{
        case .play:player.jump(to:row.id)
        case .remove:player.remove(at:row.id)
        case .up,.down:
            let target=row.id+(action == .up ? -1:1)
            if !player.moveUpcoming(from:row.id,to:target){model.notification="Espera a que termine la transición para ordenar la cola."}
        }
    }
}

@MainActor
private final class NativeQueueCell:NSTableCellView{
    enum Action:Equatable{case play,remove,up,down}
    var action:((Action)->Void)?
    private let cover=NSImageView(),titleButton=NSButton(),subtitle=NSTextField(labelWithString:"")
    private let mark=NSImageView()
    private let up=NSButton(),down=NSButton(),remove=NSButton()
    private var artworkTask:Task<Void,Never>?
    private var artworkKey:String?
    private var artworkLoaded=false
    private var artToken=UUID()
    override var isFlipped:Bool{true}
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true;layer?.cornerRadius=8
        cover.wantsLayer=true;cover.layer?.cornerRadius=7;cover.layer?.masksToBounds=true
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.contentTintColor = .secondaryLabelColor
        titleButton.isBordered=false;titleButton.alignment = .left
        titleButton.font=NSFont.systemFont(ofSize:13,weight:.semibold)
        titleButton.cell?.lineBreakMode = .byTruncatingTail
        titleButton.target=self;titleButton.action=#selector(playPressed)
        subtitle.font=NSFont.systemFont(ofSize:11);subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail
        mark.imageScaling = .scaleProportionallyDown
        configure(up,"chevron.up","Subir en la cola",#selector(upPressed))
        configure(down,"chevron.down","Bajar en la cola",#selector(downPressed))
        configure(remove,"xmark","Quitar de la cola",#selector(removePressed))
        for view in [cover,titleButton,subtitle,mark,up,down,remove]{addSubview(view)}
    }
    required init?(coder:NSCoder){return nil}
    private func configure(_ button:NSButton,_ symbol:String,_ label:String,_ selector:Selector){
        button.target=self;button.action=selector;button.isBordered=false;button.imagePosition = .imageOnly
        button.image=NSImage(systemSymbolName:symbol,accessibilityDescription:label)
        button.contentTintColor = .secondaryLabelColor
        button.toolTip=label;button.setAccessibilityLabel(label)
    }
    func configure(model:AppModel,row:VisibleQueueRow,current:Bool,playing:Bool,automatic:Bool,readOnly:Bool,
                   canReorder:Bool,canMoveUp:Bool,canMoveDown:Bool,visible:Bool){
        let track=row.track
        titleButton.title=track.title;titleButton.isEnabled = !readOnly
        subtitle.stringValue=track.artistLabel
        layer?.backgroundColor=current ? NSColor.labelColor.withAlphaComponent(0.09).cgColor:NSColor.clear.cgColor
        mark.image=NSImage(systemSymbolName:current ? (playing ? "waveform":"pause.fill"):"sparkles",accessibilityDescription:current ? "Actual":"Recomendada por Nøise")
        mark.isHidden = !current && !automatic;mark.contentTintColor = .labelColor
        up.isHidden = !canReorder;down.isHidden = !canReorder
        up.isEnabled=canMoveUp;down.isEnabled=canMoveDown
        remove.isHidden=current || readOnly
        let key=[model.account?.id ?? "local",track.id,track.coverKey ?? "",String(model.isOffline)].joined(separator:"|")
        if artworkKey != key{
            cancelArtwork();artworkKey=key;artworkLoaded=false
            cover.image=NSImage(systemSymbolName:"music.note",accessibilityDescription:"Portada")
        }
        if visible,!artworkLoaded,artworkTask==nil{
            let token=UUID();artToken=token
            artworkTask=Task{[weak self,weak model] in
                let image=await model?.artwork(track,maxPixel:128)
                guard let self,self.artToken==token,!Task.isCancelled else{return}
                self.artworkTask=nil;self.artworkLoaded=true
                if let image{self.cover.image=image}
            }
        }
        needsLayout=true
    }
    override func layout(){
        super.layout()
        cover.frame=NSRect(x:5,y:9,width:40,height:40)
        var right=bounds.width-5
        for control in [remove,down,up] where !control.isHidden{
            right-=23
            control.frame=NSRect(x:right,y:15,width:23,height:28)
        }
        if !mark.isHidden{
            right-=19;mark.frame=NSRect(x:right,y:19,width:18,height:20)
        }
        let width=max(1,right-54)
        titleButton.frame=NSRect(x:49,y:7,width:width,height:25)
        subtitle.frame=NSRect(x:51,y:32,width:width,height:17)
    }
    override func viewDidMoveToWindow(){
        super.viewDidMoveToWindow()
        if window==nil{cancelArtwork()}
    }
    func cancelArtwork(){artToken=UUID();artworkTask?.cancel();artworkTask=nil}
    @objc private func playPressed(){action?(.play)}
    @objc private func removePressed(){action?(.remove)}
    @objc private func upPressed(){action?(.up)}
    @objc private func downPressed(){action?(.down)}
}
