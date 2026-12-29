import SwiftUI
import Combine
import NoiseCore

@MainActor
struct MonthlyHighlight:View {
    @ObservedObject var model:AppModel
    @State private var presented:WrappedSummary?
    @State private var current:WrappedSummary?
    @Environment(\.noiseVisualsActive) private var visualsActive
    @Environment(\.noiseWindowVisible) private var windowVisible
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var refreshKey:String { [model.account?.id ?? "",String(windowVisible),String(visualsActive)].joined(separator:"|") }
    private var highlight:some View {
        Group {
            if let month=current,month.available {
                Button {
                    model.flushListening()
                    presented=WrappedSummary(rows:model.listening.rows)
                } label: {
                    HStack(spacing:18) {
                        Image(systemName:"sparkles").font(.largeTitle)
                        VStack(alignment:.leading,spacing:4) {
                            Text("Nøise / "+month.monthLabel.uppercased()).font(.caption.bold()).tracking(1.4)
                            Text("Tu resumen mensual").font(.title2.bold())
                            Text("\(month.songCount) canciones · \(month.artistCount) artistas").font(.callout)
                        }
                        Spacer()
                        Image(systemName:"play.circle.fill").font(.largeTitle)
                    }.padding(22).foregroundStyle(.white)
                        .background(LinearGradient(colors:[model.color,Color(hex:0x43366b),.black],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain).transition(.opacity)
            }
        }
    }
    var body:some View {
        highlight.task(id:refreshKey) {
          guard windowVisible else{return}
          while !Task.isCancelled {
            let rows=model.listening.rows
            let summary=await Task.detached(priority:.utility) { WrappedSummary(rows:rows) }.value
            if !Task.isCancelled { withAnimation(reduceMotion || !visualsActive ? nil : .easeOut(duration:0.2)) { current=summary } }
          do{try await Task.sleep(for:.seconds(visualsActive ? 60:180))}catch{return}
          }
        }
        .sheet(item:$presented) { month in
            WrappedStoryView(model:model,summary:month,close:{presented=nil},capsule:{presented=nil;model.openCapsule(month)})
        }
    }
}

struct ReleaseStrip:View {
    var permanent=false
    @AppStorage("native-news-dismissed") private var dismissed=""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var version:String { Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "" }
    var body:some View {
        if permanent || (!version.isEmpty && version != dismissed) {
            HStack(alignment:.top,spacing:14) {
                Image(systemName:"sparkles").foregroundStyle(Color.accentColor)
                VStack(alignment:.leading,spacing:4) {
                    Text("Novedades de Nøise "+version).font(.headline)
                    Text("Personaliza Inicio en Apariencia, prepara instrumentales en Audio y conecta Spotify en Servicios. Las pistas disponibles en este Mac se reproducen sin conexión.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if !permanent {
                    Button { withAnimation(reduceMotion ? nil : .easeOut(duration:0.18)) { dismissed=version } } label: {
                        Image(systemName:"xmark")
                    }.buttonStyle(.plain).accessibilityLabel("Ocultar novedades")
                }
            }.padding(15).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:16))
        }
    }
}

@MainActor
struct StatusBanner:View {
    let model:AppModel
    @State private var message:String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var voiceOver:Bool { NSWorkspace.shared.isVoiceOverEnabled }
    @State private var hover=false
    var body:some View {
        VStack {
            if let text=message {
                HStack(spacing:12) {
                    NoiseMark().frame(width:26,height:24).foregroundStyle(model.color)
                    Text(text).font(.callout).textSelection(.enabled)
                    Button { model.notification=nil } label: { Image(systemName:"xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Cerrar aviso")
                }.padding(15).frame(maxWidth:490)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:17))
                    .shadow(color:.black.opacity(0.16),radius:12,y:6)
                    .onHover { hover=$0 }
                    .task(id:text+String(hover)+String(voiceOver)) {
                        guard !hover,!voiceOver else { return }
                        do { try await Task.sleep(for:.seconds(text.count>80 ? 10:5)) } catch { return }
                        if model.notification==text { model.notification=nil }
                    }.transition(reduceMotion ? .identity : .move(edge:.bottom).combined(with:.opacity))
            }
        }.padding(.bottom,18).animation(reduceMotion ? nil : .easeOut(duration:0.22),value:message)
            .onReceive(model.$notification.removeDuplicates().receive(on:RunLoop.main)){message=$0}
    }
}

@MainActor
struct AnnualHighlight:View{
    @ObservedObject var model:AppModel
    @State private var shown:AnnualWrapped?
    var body:some View{
        TimelineView(.periodic(from:Date(),by:60)){clock in
            let preview=model.annualPreview && model.annualPreviewOwner
            if AnnualWindow.visible(clock.date,preview:preview){
                let window=AnnualWindow(now:clock.date,forcePreview:preview)
                Button{model.flushListening();shown=AnnualWrapped(rows:model.listening.rows,now:clock.date,preview:preview)}label:{
                    HStack(spacing:22){
                        ZStack{ForEach(0..<3){i in Circle().stroke(.white.opacity(0.3),lineWidth:1.5).frame(width:CGFloat(75+i*20))};Text(String(window.year)).font(.title.bold())}.frame(width:130,height:130)
                        VStack(alignment:.leading,spacing:5){Text("NØISE / WRAPPED ANUAL").font(.caption.bold()).tracking(2);Text("Un año. Tu universo.").font(.largeTitle.bold());Text(window.preview ? "Vista previa":"Tu historia en música").font(.callout)}
                        Spacer();Image(systemName:"arrow.right").font(.title2)
                    }.padding(22).foregroundStyle(.white).background(LinearGradient(colors:[.indigo,.purple.opacity(0.8),.black],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain)
            }
        }.sheet(item:$shown){annual in
            AnnualStoryDeck(summary:annual,artwork:{id in SongArt(model:model,track:model.track(id))},close:{shown=nil},capsule:{shown=nil;model.openCapsule(annual.recap)}).frame(width:540,height:700)
        }
    }
}
