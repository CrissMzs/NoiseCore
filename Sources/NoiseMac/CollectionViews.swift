import SwiftUI
import NoiseCore

@MainActor
struct CollectionCover: View {
    @ObservedObject var model: AppModel
    let tracks:[Track]
    let cover:String?
    var radius:CGFloat=10
    var body:some View {
        let tiles=cover == nil ? CollectionArtwork.tiles(tracks):[]
        Group {
            if tiles.count==4 {
                VStack(spacing:0) {
                    ForEach(0..<2,id:\.self){row in
                        HStack(spacing:0) {
                            ForEach(0..<2,id:\.self){col in
                                SongArt(model:model,track:tiles[row*2+col],radius:0)
                            }
                        }
                    }
                }
            }else{
                SongArt(model:model,track:tiles.first ?? tracks.first,radius:radius,personalCover:cover)
            }
        }.aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:radius))
    }
}

@MainActor
struct StorageUsageView:View {
    @ObservedObject var model:AppModel
    @State private var report:StorageReport?
    @State private var revision=0
    private func size(_ value:Int64)->String {ByteCountFormatter.string(fromByteCount:value,countStyle:.file)}
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("Almacenamiento en este Mac").font(.headline)
                Spacer()
                if let report{Text(size(report.total)).monospacedDigit()}
                Button{revision+=1}label:{Image(systemName:"arrow.clockwise")}.help("Volver a calcular")
            }
            if let report {
                let rows:[(String,Int64,Color)]=[("Descargas",report.audio,model.color),("Portadas",report.artwork,.teal),("Portadas animadas",report.animation,.indigo),("Precarga de audio",report.playback,.orange),("Biblioteca, letras guardadas y ajustes",report.state,.secondary),("Subidas pendientes",report.imports,.pink),("Nøise K",report.karaoke,.purple),("Caché de letras",report.lyricsCache,.mint)]
                GeometryReader{g in
                    HStack(spacing:0){
                        ForEach(rows.indices,id:\.self){i in
                            Rectangle().fill(rows[i].2).frame(width:g.size.width*CGFloat(rows[i].1)/CGFloat(max(1,report.total)))
                        }
                    }
                }.frame(height:8).clipShape(Capsule())
                ForEach(rows.indices,id:\.self){i in
                    HStack{Circle().fill(rows[i].2).frame(width:8,height:8);Text(rows[i].0);Spacer();Text(size(rows[i].1)).monospacedDigit()}
                }.font(.callout)
                Text("Solo incluye datos de esta cuenta. Los archivos de tu carpeta de música quedan fuera del cálculo.").font(.caption).foregroundStyle(.secondary)
            } else {ProgressView().controlSize(.small)}
        }.task(id:model.store.root.path+"|"+String(revision)+"|"+String(model.downloadIDs.count)){
            report=nil
            let result=try? await StorageReport.measure(model.store)
            if !Task.isCancelled{report=result}
        }
    }
}

@MainActor
struct BlendArtwork:View {
    @ObservedObject var model:AppModel
    let peer:String
    let tracks:[String]
    let ready:Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    private var reduceMotion:Bool{systemReduceMotion || disableMotion}
    @State private var merged=false
    @State private var reveal=false
    var body:some View {
        ZStack {
            ForEach(0..<2,id:\.self){i in
                let person=i==0 ? model.socialDirectory?.profile:model.socialDirectory?.people.first{$0.id==peer}
                let color=i==0 ? model.color:Color.indigo
                ZStack {
                    Circle().fill(color.gradient)
                    if let person {Avatar(model:model,person:person,size:86)}
                    else{NoiseMark().foregroundStyle(.white).padding(21)}
                    Circle().stroke(color.opacity(0.45),lineWidth:2).padding(-6)
                }.frame(width:98,height:98)
                    .offset(x:merged ? 0:(i==0 ? -60:60))
                    .scaleEffect(reveal ? 0.68:1).opacity(reveal ? 0:1)
            }
            if reveal {
                CollectionCover(model:model,tracks:tracks.compactMap{model.track($0)},cover:nil,radius:18)
                    .frame(width:126,height:126).shadow(color:model.color.opacity(0.3),radius:14,y:5)
                    .transition(reduceMotion ? .identity:.scale(scale:0.72).combined(with:.opacity))
            }
        }.frame(height:150)
        .task(id:ready){
            merged=false;reveal=false
            guard ready else{return}
            if reduceMotion {merged=true;reveal=true;return}
            do {
                try await Task.sleep(for:.milliseconds(150))
                withAnimation(.easeInOut(duration:0.72)){merged=true}
                try await Task.sleep(for:.milliseconds(680))
                withAnimation(.spring(response:0.52,dampingFraction:0.78)){reveal=true}
            }catch{}
        }
    }
}
