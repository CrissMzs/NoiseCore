import SwiftUI
import Combine
import NoiseCore

@MainActor
struct CollectionCover: View {
    let model: AppModel
    let tracks:[Track]
    let cover:String?
    var radius:CGFloat=10
    var body:some View {
        CollectionMosaic(model:model,tracks:tracks,cover:cover)
            .aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:radius))
    }
}

@MainActor
struct StorageUsageView:View {
    let model:AppModel
    @State private var root:URL?
    @State private var markColor:Color = .secondary
    @State private var report:StorageReport?
    @State private var revision=0
    @State private var measuredRoot:URL?
    @State private var measuring=false
    private func size(_ value:Int64)->String {ByteCountFormatter.string(fromByteCount:value,countStyle:.file)}
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("Almacenamiento en este Mac").font(.headline)
                Spacer()
                if let report{Text(size(report.total)).monospacedDigit()}
                if measuring,report != nil{ProgressView().controlSize(.small)}
                Button{revision+=1}label:{Image(systemName:"arrow.clockwise")}.help("Volver a calcular").disabled(measuring)
            }
            if let report {
                let rows:[(String,Int64,Color)]=[("Descargas",report.audio,markColor),("Portadas",report.artwork,.teal),("Portadas animadas",report.animation,.indigo),("Precarga de audio",report.playback,.orange),("Biblioteca, letras guardadas y ajustes",report.state,.secondary),("Subidas pendientes",report.imports,.pink),("Nøise K",report.karaoke,.purple),("Caché de letras",report.lyricsCache,.mint)]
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
        }.onAppear{root=model.store.root;markColor=model.color}
        .onReceive(model.$account.receive(on:RunLoop.main)){_ in root=model.store.root}
        .onReceive(model.$theme.removeDuplicates().receive(on:RunLoop.main)){_ in markColor=model.color}
        .onReceive(model.$paletteID.removeDuplicates().receive(on:RunLoop.main)){_ in markColor=model.color}
        .task(id:(root?.path ?? "")+"|"+String(revision)){
            guard root != nil else{return}
            let store=model.store
            if measuredRoot != store.root {report=nil;measuredRoot=store.root}
            // Measure once per account/explicit refresh instead of walking
            // thousands of files after every completed download.
            measuring=true
            let job=Task.detached(priority:.utility){try await StorageReport.measure(store)}
            let result=await withTaskCancellationHandler(operation:{try? await job.value},onCancel:{job.cancel()})
            guard !Task.isCancelled,measuredRoot==store.root else{return}
            measuring=false
            if let result{report=result}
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

/// The local Música screen has its own search and automatic-download control,
/// like the PWA; the global search/sidebar and current transport stay intact.
@MainActor
struct MusicLibraryPage:View{
    let model:AppModel
    let revision:Int
    @State private var query=""
    @State private var appliedQuery=""
    var body:some View{
        let _=revision
        let all=model.searchableTracks
        let rows=appliedQuery.isEmpty ? all:all.filter{[$0.title,$0.artistLabel,$0.albumLabel].contains{ $0.localizedCaseInsensitiveContains(appliedQuery) }}
        VStack(alignment:.leading,spacing:15){
            Text("Música").font(.system(size:31,weight:.bold))
            Text("\(all.count) canciones"+(model.isOffline ? " descargadas":" en tu biblioteca")).foregroundStyle(.secondary)
            HStack{
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar en Música",text:$query).textFieldStyle(.plain)
                if !query.isEmpty{Button{query="";appliedQuery=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
            }.padding(10).background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:9))
            if model.account != nil{
                Toggle(isOn:Binding(get:{model.automaticEnabled},set:{model.setAutomaticAll($0)})){
                    VStack(alignment:.leading,spacing:4){
                        Text("Descargar toda la música").font(.headline)
                        Text("Incluye las canciones que agregues en el futuro.").font(.caption).foregroundStyle(.secondary)
                        if model.automaticEnabled{Text(model.automaticStatus).font(.caption).foregroundStyle(.secondary)}
                    }
                }.toggleStyle(.switch).padding(13).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
            }
            HStack{
                Button{
                    if let first=rows.first{model.player.shuffle=false;model.play(first,in:rows,wholeCollection:true)}
                }label:{Label("Reproducir todo",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(rows.isEmpty)
                Button{
                    if let first=rows.randomElement(){model.player.shuffle=true;model.play(first,in:rows,wholeCollection:true)}
                }label:{Label("Aleatorio",systemImage:"shuffle")}.disabled(rows.isEmpty)
                Spacer()
                if !appliedQuery.isEmpty{Text("\(rows.count) coincidencias").font(.caption).foregroundStyle(.secondary)}
            }.controlSize(.large)
            TrackList(model:model,tracks:rows)
        }.task(id:query){
            do{try await Task.sleep(for:.milliseconds(150))}catch{return}
            appliedQuery=query.trimmingCharacters(in:.whitespacesAndNewlines)
        }
    }
}
