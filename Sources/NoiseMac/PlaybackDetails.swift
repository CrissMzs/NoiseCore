import SwiftUI
import NoiseCore

@MainActor
struct PlaybackWaveform: View {
    let file: URL?
    let progress: Double
    let accent: Color
    var sourceFraction:Double=1
    @State private var bins: [WaveformBin] = []
    @State private var source: URL?
    var body: some View {
        Canvas { context, size in
            guard source == file, !bins.isEmpty else { return }
            let visible=Array(bins.prefix(max(1,min(bins.count,Int(ceil(Double(bins.count)*max(0,min(1,sourceFraction))))))))
            let step = size.width / CGFloat(visible.count)
            for (i, bin) in visible.enumerated() {
                let height = max(2, size.height * CGFloat(min(1, bin.peak * 0.55 + bin.rms * 1.5)))
                let rect = CGRect(x:CGFloat(i)*step, y:(size.height-height)/2, width:max(1,step*0.68), height:height)
                let color = Double(i)/Double(visible.count) < progress ? accent : Color.secondary.opacity(0.42)
                context.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(color))
            }
        }
        .frame(height:bins.isEmpty ? 0:24)
        .accessibilityHidden(true)
        .task(id:file) {
            bins=[];source=nil
            guard let file else {return}
            let job=Task.detached(priority:.utility) { (try? AudioWaveform.read(file,count:96)) ?? [] }
            let result=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
            guard !Task.isCancelled else{return}
            source=file;bins=result
        }
    }
}

@MainActor
struct LyricExcerpt: View {
    let track: Track
    let document: LyricsDocument
    @Environment(\.dismiss) private var dismiss
    @State private var selected=Set<Int>()
    private var lines:[String] {
        let source=document.lines.isEmpty ? document.plain.components(separatedBy:.newlines):document.lines.map(\.text)
        return source.filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    }
    var body:some View {
        let rows=lines
        let excerpt=selected.sorted().compactMap{rows.indices.contains($0) ? rows[$0]:nil}.joined(separator:"\n")
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(track.title).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("Cerrar"){dismiss()}.keyboardShortcut(.cancelAction)
            }
            Text(track.artistLabel).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:6) {
                    ForEach(rows.indices,id:\.self){i in
                        Button {
                            if selected.contains(i){selected.remove(i)}else{selected.insert(i)}
                        }label:{
                            HStack(alignment:.firstTextBaseline){
                                Image(systemName:selected.contains(i) ? "checkmark.circle.fill":"circle").foregroundStyle(Color.accentColor)
                                Text(rows[i]).multilineTextAlignment(.leading)
                                Spacer()
                            }.padding(8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Button("Limpiar"){selected.removeAll()}.disabled(selected.isEmpty)
                Spacer()
                ShareLink(item:excerpt+"\n\n"+track.title+" · "+track.artistLabel){Label("Compartir fragmento",systemImage:"square.and.arrow.up")}
                    .disabled(excerpt.isEmpty)
            }
        }.padding(22).frame(width:420,height:460)
    }
}
