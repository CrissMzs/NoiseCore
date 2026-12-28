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
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var sampledAt=Date()
    var body:some View{
        let right=line.vocalRight==true
        if visualsActive,active,wordSync,let words=line.words,!words.isEmpty{
            TimelineView(.animation(minimumInterval:1.0/30,paused:!playing || !visualsActive)){clock in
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
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    var colors:NoiseColors
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var voiceTimeline=LyricVoiceTimeline([])
    var body:some View{
        let rows=model.lyricsDisplay
        let activeIndex=LyricPresentation.active(rows,position:player.position)
        let primary=activeIndex.flatMap{rows.indices.contains($0) ? rows[$0]:nil}
        let active=primary?.id
        let voices=voiceTimeline.active(at:player.position,excluding:primary)
        ScrollViewReader{proxy in
            ScrollView{
                LazyVStack(alignment:.leading,spacing:20){
                    ForEach(rows){line in
                        VStack(alignment:.leading,spacing:8){
                            Button{player.seek(line.time)}label:{
                                TimedLyricText(line:line,position:line.id==active ? player.position:0,active:line.id==active,wordSync:model.lyricPrefs.wordSync,foreground:colors.text,muted:colors.muted.opacity(line.id==active ? 0.65:0.5),size:line.role == .background ? 18:25,playing:line.id==active && player.playing && !player.loading)
                            }.buttonStyle(.plain).help("Ir a "+durationLabel(line.time))
                            if line.id==active{
                                ForEach(voices){voice in
                                    TimedLyricText(line:voice,position:player.position,active:true,wordSync:model.lyricPrefs.wordSync,foreground:colors.text.opacity(0.88),muted:colors.muted.opacity(0.6),size:voice.role == .background ? 15:20,playing:player.playing && !player.loading)
                                        .padding(.horizontal,voice.role == .background ? 10:0)
                                }
                            }
                        }.id(line.id)
                    }
                }.padding(.vertical,55).padding(.horizontal,5)
            }
            .mask{VStack(spacing:0){
                LinearGradient(colors:[.clear,.black],startPoint:.top,endPoint:.bottom).frame(height:28)
                Rectangle().fill(.black)
                LinearGradient(colors:[.black,.clear],startPoint:.top,endPoint:.bottom).frame(height:28)
            }}
            .onChange(of:active){_,new in if let new{withAnimation(systemReduceMotion || disableMotion ? nil:.easeInOut(duration:0.35)){proxy.scrollTo(new,anchor:.center)}}}
            .onChange(of:model.lyricsDisplay){_,new in voiceTimeline=LyricVoiceTimeline(new);if let active{proxy.scrollTo(active,anchor:.center)}}
            .onAppear{voiceTimeline=LyricVoiceTimeline(rows);if let active{proxy.scrollTo(active,anchor:.center)}}
        }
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
