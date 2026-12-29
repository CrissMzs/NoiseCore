import AppKit
import CoreText
import NoiseCore

/// Cache CoreText shaping for visible rows. Each word is a UTF-16 range in
/// the provider's original text, not a synthetic subdivision of a lyric line.
@MainActor
private final class ExpandedShapedLyric {
    struct Word {
        let range:NSRange
        let timing:LyricWord
    }
    struct Segment {
        let line:CTLine
        let range:NSRange
        let width:CGFloat
        let baseline:CGFloat
        let height:CGFloat
    }
    let words:[Word]
    let segments:[Segment]
    let height:CGFloat
    let fontSize:CGFloat
    init(line:LyricLine,width:CGFloat,size:CGFloat){
        fontSize=size
        var text="",ranges:[Word]=[]
        if let timed=line.words,!timed.isEmpty{
            var remaining=1800
            for word in timed.prefix(200) where remaining>0{
                let fragment=String(word.text.prefix(min(500,remaining)))
                let start=text.utf16.count;let length=fragment.utf16.count
                text+=fragment;remaining-=fragment.count
                if length>0{ranges.append(Word(range:NSRange(location:start,length:length),timing:word))}
            }
        }else{text=String((line.text.isEmpty ? "♪":line.text).prefix(1800))}
        if text.isEmpty{text="♪"}
        words=ranges
        let font=NSFont.systemFont(ofSize:size,weight:.bold)
        let attrs:[NSAttributedString.Key:Any]=[
            .font:font,
            NSAttributedString.Key(rawValue:kCTForegroundColorFromContextAttributeName as String):true
        ]
        let attributed=NSAttributedString(string:text,attributes:attrs)
        let typesetter=CTTypesetterCreateWithAttributedString(attributed as CFAttributedString)
        var shaped:[Segment]=[],offset=0,y:CGFloat=0
        let length=attributed.length,limit=max(1,width)
        while offset<length && shaped.count<40{
            let count=max(1,min(length-offset,CTTypesetterSuggestLineBreak(typesetter,offset,Double(limit))))
            let ctLine=CTTypesetterCreateLine(typesetter,CFRange(location:offset,length:count))
            var ascent:CGFloat=0,descent:CGFloat=0,leading:CGFloat=0
            let measured=CGFloat(CTLineGetTypographicBounds(ctLine,&ascent,&descent,&leading))
            let rowHeight=max(size*1.18,ceil(ascent+descent+leading+3))
            shaped.append(Segment(line:ctLine,range:NSRange(location:offset,length:count),width:max(0,measured),baseline:y+ascent,height:rowHeight))
            y+=rowHeight;offset+=count
        }
        segments=shaped;height=max(size*1.18,y)
    }
    /// Render the dim text once, then redraw the exact same glyphs through a
    /// union of horizontal clips. The currently sung word fills continuously
    /// from its own start to end; completed words are fully opaque.
    func draw(in context:CGContext,origin:NSPoint,width:CGFloat,canvasHeight:CGFloat,centered:Bool,right:Bool,active:Bool,wordSync:Bool,position:Double,opacity:CGFloat,ink:NSColor){
        guard opacity>0 else{return}
        for part in segments{
            let x=origin.x+(centered ? max(0,(width-part.width)/2):right ? max(0,width-part.width):0)
            let baseline=canvasHeight-origin.y-part.baseline
            guard baseline>=(-part.height),baseline<=canvasHeight+part.height else{continue}
            let karaoke=active && wordSync && !words.isEmpty
            context.setFillColor(ink.withAlphaComponent(opacity*(karaoke ? 0.40:1)).cgColor)
            context.textMatrix = .identity;context.textPosition=CGPoint(x:x,y:baseline)
            CTLineDraw(part.line,context)
            guard karaoke else{continue}
            let clip=CGMutablePath()
            var used=false
            let segmentEnd=part.range.location+part.range.length
            for word in words{
                let overlap=NSIntersectionRange(part.range,word.range)
                guard overlap.length>0 else{continue}
                let progress=word.timing.progress(at:position)
                guard progress.isFinite,progress>0 else{continue}
                let from=overlap.location
                let end=overlap.location+overlap.length
                let a=CTLineGetOffsetForStringIndex(part.line,from,nil)
                let b=CTLineGetOffsetForStringIndex(part.line,min(end,segmentEnd),nil)
                // A word that wraps carries its fill across its actual character
                // range; offsets come from CoreText, including ligatures/RTL.
                let fraction=max(0,min(1,(CGFloat(progress)*CGFloat(word.range.length)-CGFloat(from-word.range.location))/CGFloat(overlap.length)))
                let filled=a+(b-a)*fraction
                let span=abs(filled-a)
                if span>0.01{
                    clip.addRect(CGRect(x:x+min(a,filled),y:baseline-fontSize*0.7,width:span,height:fontSize*2))
                    used=true
                }
            }
            if used{
                context.saveGState()
                context.addPath(clip);context.clip()
                context.setFillColor(ink.withAlphaComponent(opacity).cgColor)
                context.textPosition=CGPoint(x:x,y:baseline)
                CTLineDraw(part.line,context)
                context.restoreGState()
            }
        }
    }
}

/// A single drawing view with bounded line shaping and a moving anchor. The
/// active lyric is vertically centered on every window size, not pinned to
/// an arbitrary third row. Each backing voice keeps its own provider clock.
@MainActor
final class ExpandedNativeLyricView:NSView {
    private var page:ExpandedLyricPage?
    private var message="Buscando letra…"
    private var position=0.0
    private var activeIndex:Int?
    private var visibleVoices:[LyricLine]=[]
    private var anchor:Double?
    private var browse:Int?
    private var browseUntil:TimeInterval=0
    private var scrollDelta:CGFloat=0
    private var lastClock:TimeInterval=0
    private var targets:[(NSRect,Double)]=[]
    private var layouts:[String:ExpandedShapedLyric]=[:]
    private var layoutOrder:[String]=[]
    private var lastBounds:NSSize = .zero
    var seek:((Double)->Void)?
    var reduceMotion=false
    var ink=NSColor.white{didSet{if ink != oldValue{needsDisplay=true}}}
    var compact=false{didSet{if compact != oldValue{clearLayouts();needsDisplay=true}}}
    var hasPage:Bool{page != nil}
    override var isFlipped:Bool{true}

    func reset(message:String){
        page=nil;self.message=message;activeIndex=nil;visibleVoices=[];anchor=nil;browse=nil
        targets=[];lastClock=0;scrollDelta=0;clearLayouts();needsDisplay=true
    }
    func install(_ value:ExpandedLyricPage){
        let replacing=page != nil
        page=value;activeIndex=LyricPresentation.active(value.rows,position:position)
        let primary=activeIndex.map{value.rows[$0]}
        visibleVoices=Array(value.voices.active(at:position,excluding:primary).prefix(4))
        if !replacing{anchor=Double(activeIndex ?? 0);browse=nil}
        else if let anchor{self.anchor=min(Double(max(0,value.rows.count-1)),anchor)}
        clearLayouts();needsDisplay=true
    }
    override func layout(){
        super.layout()
        if lastBounds != bounds.size{lastBounds=bounds.size;clearLayouts();needsDisplay=true}
    }
    private func clearLayouts(){layouts.removeAll(keepingCapacity:true);layoutOrder.removeAll(keepingCapacity:true)}
    func advance(to value:Double,clock:TimeInterval){
        guard value.isFinite else{return}
        let dt=lastClock>0 ? max(0,min(0.10,clock-lastClock)):1.0/30
        lastClock=clock
        let oldPosition=position
        position=value
        guard let page,!page.rows.isEmpty else{return}
        if value==oldPosition,browse==nil,let anchor,abs(anchor-Double(activeIndex ?? 0))<0.002{return}
        let oldIndex=activeIndex
        activeIndex=LyricPresentation.active(page.rows,position:value)
        let primary=activeIndex.map{page.rows[$0]}
        let voices=Array(page.voices.active(at:value,excluding:primary).prefix(4))
        let voicesChanged=voices != visibleVoices
        if voicesChanged{visibleVoices=voices}
        if browse != nil,clock>=browseUntil{browse=nil;scrollDelta=0}
        let target=Double(browse ?? activeIndex ?? 0)
        let previous=anchor ?? target
        let distance=target-previous
        if reduceMotion || abs(distance)>7 || abs(value-oldPosition)>2.5{
            anchor=target
        }else if abs(distance)>0.002{
            // Smoothly approach the new centered lyric using elapsed time;
            // animation is independent of the playback notification rate.
            anchor=previous+distance*(1-exp(-dt*12))
        }else{anchor=target}
        let moved=anchor != previous
        let timed=page.wordSync && (primary?.words?.isEmpty==false || voices.contains{$0.words?.isEmpty==false})
        if moved || oldIndex != activeIndex || voicesChanged || (timed && value != oldPosition){needsDisplay=true}
    }
    override func scrollWheel(with event:NSEvent){
        guard let page else{return}
        let count=page.rows.isEmpty ? page.plain.count:page.rows.count
        guard count>0 else{return}
        let amount=event.scrollingDeltaY
        guard abs(amount)>0.25 else{return}
        scrollDelta+=amount
        let threshold:CGFloat=event.hasPreciseScrollingDeltas ? max(18,baseSize*1.4):3
        let steps=Int(scrollDelta/threshold)
        guard steps != 0 else{return}
        scrollDelta-=CGFloat(steps)*threshold
        browse=min(count-1,max(0,(browse ?? activeIndex ?? 0)-steps))
        browseUntil=ProcessInfo.processInfo.systemUptime+5
        if page.rows.isEmpty{needsDisplay=true}
        else if reduceMotion{anchor=Double(browse ?? 0);needsDisplay=true}
    }
    override func mouseDown(with event:NSEvent){
        let point=convert(event.locationInWindow,from:nil)
        if let target=targets.first(where:{$0.0.contains(point)}){
            browse=nil;scrollDelta=0;seek?(target.1)
        }
    }
    private var baseSize:CGFloat{compact ? max(17,min(25,bounds.width*0.075)):max(16,min(39,min(bounds.width*0.062,bounds.height*0.052)))}
    private func shaped(_ line:LyricLine,width:CGFloat,size:CGFloat,key:String)->ExpandedShapedLyric{
        let token=key+"|"+String(Int(width.rounded()))+"|"+String(Int((size*10).rounded()))
        if let layout=layouts[token]{return layout}
        let layout=ExpandedShapedLyric(line:line,width:width,size:size)
        if layoutOrder.count>=56,let oldest=layoutOrder.first{layouts.removeValue(forKey:oldest);layoutOrder.removeFirst()}
        layouts[token]=layout;layoutOrder.append(token);return layout
    }
    override func draw(_ dirtyRect:NSRect){
        targets=[]
        guard bounds.width>10,bounds.height>10 else{return}
        guard let page else{drawMessage(message);return}
        if page.instrumental{drawMessage("Instrumental");return}
        guard let context=NSGraphicsContext.current?.cgContext else{return}
        let padding=max(8,bounds.width*0.025),width=max(1,bounds.width-padding*2)
        let size=baseSize,gap=size*0.70
        if page.rows.isEmpty{
            let start=browse ?? 0
            var y=max(12,bounds.height*0.12)
            for (i,text) in page.plain.dropFirst(start).prefix(14).enumerated(){
                let line=LyricLine(id:start+i,time:0,text:text)
                let shape=shaped(line,width:width,size:size*0.88,key:"plain|\(start+i)")
                context.saveGState()
                context.translateBy(x:0,y:bounds.height);context.scaleBy(x:1,y:-1)
                shape.draw(in:context,origin:NSPoint(x:padding,y:y),width:width,canvasHeight:bounds.height,centered:true,right:false,active:false,wordSync:false,position:position,opacity:0.82,ink:ink)
                context.restoreGState()
                y+=shape.height+gap*0.65
                if y>=bounds.height{break}
            }
            return
        }
        let current=max(0,min(Double(page.rows.count-1),anchor ?? Double(activeIndex ?? 0)))
        let base=Int(current.rounded(.down)),fraction=CGFloat(current-Double(base))
        func row(_ index:Int)->ExpandedShapedLyric{shaped(page.rows[index],width:width,size:size,key:"row|\(index)")}
        let voiceSize=size*0.73,voiceGap=size*0.20
        let voiceShapes=visibleVoices.enumerated().map{i,voice in
            shaped(voice,width:width*0.94,size:voiceSize,key:"voice|\(voice.id)|\(voice.time)|\(voice.vocalist ?? "")|\(voice.text)")
        }
        let voiceHeight=voiceShapes.reduce(CGFloat(0)){$0+$1.height+voiceGap}
        func rowHeight(_ i:Int)->CGFloat{row(i).height+(i==activeIndex ? voiceHeight:0)}
        let centerY=bounds.midY
        let nextIndex=min(page.rows.count-1,base+1)
        let rowStride=rowHeight(base)-row(base).height/2+gap+row(nextIndex).height/2
        let baseY=centerY-row(base).height/2-fraction*rowStride
        var indices:[(Int,CGFloat)]=[(base,baseY)]
        var y=baseY
        if base>0{
            // Shape only the rows around the viewport. No entire-song layout.
            for i in stride(from:base-1,through:max(0,base-8),by:-1){
                y-=rowHeight(i)+gap
                if y+rowHeight(i)<0{break}
                indices.insert((i,y),at:0)
            }
        }
        y=baseY+rowHeight(base)+gap
        if base+1<page.rows.count{
            for i in (base+1)..<min(page.rows.count,base+9){
                if y>bounds.height{break}
                indices.append((i,y));y+=rowHeight(i)+gap
            }
        }
        context.saveGState()
        context.translateBy(x:0,y:bounds.height);context.scaleBy(x:1,y:-1)
        for (i,top) in indices{
            let line=page.rows[i],shape=row(i),isActive=i==activeIndex
            let distance=abs((top+shape.height/2)-centerY)/max(1,bounds.height*0.50)
            let edge=max(0,min(1,(1.04-distance)/0.22))
            let alpha:CGFloat=isActive ? 1 : max(0.15,0.62-abs(CGFloat(i)-CGFloat(current))*0.12)
            let duet=line.vocalRight==true
            shape.draw(in:context,origin:NSPoint(x:padding,y:top),width:width,canvasHeight:bounds.height,centered:!duet,right:duet,active:isActive,wordSync:page.wordSync,position:position,opacity:alpha*(isActive ? 1:edge),ink:ink)
            targets.append((NSRect(x:padding,y:top,width:width,height:shape.height),line.time))
            if isActive{
                var voiceY=top+shape.height+voiceGap
                for (n,voice) in visibleVoices.enumerated(){
                    let shaped=voiceShapes[n]
                    shaped.draw(in:context,origin:NSPoint(x:padding+width*0.03,y:voiceY),width:width*0.94,canvasHeight:bounds.height,centered:voice.vocalRight != true,right:voice.vocalRight==true,active:true,wordSync:page.wordSync,position:position,opacity:0.89,ink:ink)
                    targets.append((NSRect(x:padding,y:voiceY,width:width,height:shaped.height),voice.time))
                    voiceY+=shaped.height+voiceGap
                }
            }
        }
        context.restoreGState()
    }
    private func drawMessage(_ text:String){
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center
        let value=NSAttributedString(string:text,attributes:[.font:NSFont.systemFont(ofSize:16,weight:.medium),.foregroundColor:ink.withAlphaComponent(0.72),.paragraphStyle:paragraph])
        value.draw(in:NSRect(x:0,y:max(0,bounds.midY-20),width:bounds.width,height:40))
    }
}
