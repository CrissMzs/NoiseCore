import SwiftUI
import Combine
import NoiseCore

/// Word wrapping uses the provider's exact spacing. The highlight is a clipped
/// copy of each word, never synthetic word timings derived from text length.
private struct LyricWordWrap:Layout{
    var right:Bool
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize{
        let width=max(1,proposal.width ?? subviews.reduce(0){$0+$1.sizeThatFits(.unspecified).width})
        let rows=arrange(subviews,width:width)
        return CGSize(width:width,height:rows.reduce(0){$0+$1.height}+CGFloat(max(0,rows.count-1))*3)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()){
        var y=bounds.minY
        for row in arrange(subviews,width:bounds.width){
            var x=right ? bounds.maxX-row.width:bounds.minX
            for (index,size) in row.parts{
                subviews[index].place(at:CGPoint(x:x,y:y),anchor:.topLeading,proposal:ProposedViewSize(width:size.width,height:size.height))
                x+=size.width
            }
            y+=row.height+3
        }
    }
    private struct Row{
        var parts:[(Int,CGSize)]=[],width:CGFloat=0,height:CGFloat=0
    }
    private func arrange(_ subviews:Subviews,width:CGFloat)->[Row]{
        var rows:[Row]=[],row=Row()
        for i in subviews.indices{
            let intrinsic=subviews[i].sizeThatFits(.unspecified),size=CGSize(width:min(max(1,width),intrinsic.width),height:intrinsic.height)
            if !row.parts.isEmpty,row.width+size.width>width{rows.append(row);row=Row()}
            row.parts.append((i,size));row.width+=size.width;row.height=max(row.height,size.height)
        }
        if !row.parts.isEmpty{rows.append(row)}
        return rows
    }
}
struct TimedLyricText:View{
    var line:LyricLine
    var position:Double
    var active:Bool
    var wordSync:Bool
    var foreground:Color
    var muted:Color
    var size:CGFloat=24
    var playing=false
    var lightweight=false
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var sampledAt=Date()
    var body:some View{
        let right=line.vocalRight==true
        if visualsActive,active,wordSync,let words=line.words,!words.isEmpty{
            TimelineView(.animation(minimumInterval:lightweight ? 1.0/15:1.0/30,paused:!playing || !visualsActive)){clock in
                let time=position+(playing ? min(0.25,max(0,clock.date.timeIntervalSince(sampledAt))):0)
                LyricWordWrap(right:right){
                ForEach(Array(words.enumerated()),id:\.offset){_,word in
                    Text(word.text).font(.system(size:size,weight:.bold)).foregroundStyle(muted)
                        .overlay(alignment:.leading){
                            GeometryReader{g in
                                Text(word.text).font(.system(size:size,weight:.bold)).foregroundStyle(foreground)
                                    .fixedSize(horizontal:true,vertical:false)
                                    .mask(alignment:.leading){Rectangle().frame(width:g.size.width*word.progress(at:time))}
                            }
                        }.lineLimit(1)
                }
                }.frame(maxWidth:.infinity,alignment:right ? .trailing:.leading)
            }.onAppear{sampledAt=Date()}.onChange(of:position){_,_ in sampledAt=Date()}.onChange(of:playing){_,_ in sampledAt=Date()}
        }else{
            Text(line.words?.map(\.text).joined() ?? (line.text.isEmpty ? "♪":line.text))
                .font(.system(size:size,weight:.bold))
                .foregroundStyle(active ? foreground:muted)
                .multilineTextAlignment(right ? .trailing:.leading)
                .frame(maxWidth:.infinity,alignment:right ? .trailing:.leading)
        }
    }
}
@MainActor
struct SyncedLyricsView:View{
    let model:AppModel
    let player:NativePlayer
    let colors:NoiseColors
    let lightweight:Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var rows:[LyricLine]
    @State private var voiceTimeline:LyricVoiceTimeline
    @State private var activeID:Int?
    @State private var voices:[LyricLine]
    @State private var wordSync:Bool
    init(model:AppModel,player:NativePlayer,colors:NoiseColors,lightweight:Bool=false){
        self.model=model;self.player=player;self.colors=colors;self.lightweight=lightweight
        let rows=model.lyricsDisplay,timeline=model.lyricsVoices
        let current=LyricPresentation.active(rows,position:player.position).map{rows[$0]}
        _rows=State(initialValue:rows);_voiceTimeline=State(initialValue:timeline)
        _activeID=State(initialValue:current?.id)
        _voices=State(initialValue:timeline.active(at:player.position,excluding:current))
        _wordSync=State(initialValue:model.lyricPrefs.wordSync)
    }
    var body:some View{
        ScrollViewReader{proxy in
            ScrollView{
                LazyVStack(alignment:.leading,spacing:20){
                    ForEach(rows){line in
                        if line.id==activeID{
                            ActiveLyricRow(player:player,line:line,voices:voices,colors:colors,wordSync:wordSync,lightweight:lightweight).id(line.id)
                        }else{
                            Button{player.seek(line.time)}label:{
                                TimedLyricText(line:line,position:0,active:false,wordSync:false,foreground:colors.text,muted:colors.muted.opacity(0.5),size:line.role == .background ? 18:25)
                            }.buttonStyle(.plain).help("Ir a "+durationLabel(line.time)).id(line.id)
                        }
                    }
                }.padding(.vertical,55).padding(.horizontal,5)
            }
            .task(id:activeID){
                // Defer scroll until the new lazy layout has its row IDs.
                guard let activeID else{return}
                await Task.yield()
                guard !Task.isCancelled else{return}
                withAnimation(lightweight || systemReduceMotion || disableMotion ? nil:.easeInOut(duration:0.35)){
                    proxy.scrollTo(activeID,anchor:.center)
                }
            }
        }
        // The list changes only when the lead or active secondary vocal
        // changes, not at every playback-position notification.
        .onReceive(player.$position.removeDuplicates()){position in update(position:position,rows:rows,timeline:voiceTimeline)}
        .onReceive(model.$lyricsDisplay){new in
            rows=new;voiceTimeline=model.lyricsVoices
            update(position:player.position,rows:new,timeline:model.lyricsVoices)
        }
        .onReceive(model.$lyricPrefs.map{$0.wordSync}.removeDuplicates()){wordSync=$0}
    }
    private func update(position:Double,rows:[LyricLine],timeline:LyricVoiceTimeline){
        let primary=LyricPresentation.active(rows,position:position).map{rows[$0]}
        let next=timeline.active(at:position,excluding:primary)
        if activeID != primary?.id{activeID=primary?.id}
        if voices != next{voices=next}
    }
}
@MainActor
private struct ActiveLyricRow:View{
    let player:NativePlayer
    let line:LyricLine
    let voices:[LyricLine]
    let colors:NoiseColors
    let wordSync:Bool
    let lightweight:Bool
    @State private var position:Double
    @State private var playing:Bool
    init(player:NativePlayer,line:LyricLine,voices:[LyricLine],colors:NoiseColors,wordSync:Bool,lightweight:Bool){
        self.player=player;self.line=line;self.voices=voices;self.colors=colors;self.wordSync=wordSync;self.lightweight=lightweight
        _position=State(initialValue:player.position)
        _playing=State(initialValue:player.playing && !player.loading)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Button{player.seek(line.time)}label:{
                TimedLyricText(line:line,position:position,active:true,wordSync:wordSync,foreground:colors.text,muted:colors.muted.opacity(0.65),size:line.role == .background ? 18:25,playing:playing,lightweight:lightweight)
            }.buttonStyle(.plain).help("Ir a "+durationLabel(line.time))
            ForEach(voices){voice in
                TimedLyricText(line:voice,position:position,active:true,wordSync:wordSync,foreground:colors.text.opacity(0.88),muted:colors.muted.opacity(0.6),size:voice.role == .background ? 15:20,playing:playing,lightweight:lightweight)
                    .padding(.horizontal,voice.role == .background ? 10:0)
            }
        }
        .onReceive(player.$position.removeDuplicates()){position=$0}
        .onReceive(player.$playing.combineLatest(player.$loading).map{$0.0 && !$0.1}.removeDuplicates()){playing=$0}
    }
}
@MainActor
struct LyricSettingsPanel:View{
    let model:AppModel
    @State private var prefs:LyricPreferences
    init(model:AppModel){self.model=model;_prefs=State(initialValue:model.lyricPrefs)}
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            Text("Letras").font(.headline)
            Toggle("Lyrics Kanji",isOn:binding(\.preferKanji))
            Toggle("Lyrics Sync",isOn:binding(\.wordSync))
            Picker("Proveedor",selection:binding(\.provider)){
                ForEach(LyricProvider.allCases){Text($0.label).tag($0)}
            }.disabled(!prefs.wordSync)
        }.onReceive(model.$lyricPrefs.removeDuplicates()){prefs=$0}
    }
    private func binding<Value>(_ key:WritableKeyPath<LyricPreferences,Value>)->Binding<Value>{
        Binding(get:{prefs[keyPath:key]},set:{value in var prefs=model.lyricPrefs;prefs[keyPath:key]=value;model.setLyricsPreferences(prefs)})
    }
}
