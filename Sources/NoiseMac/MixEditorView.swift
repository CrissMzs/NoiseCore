import SwiftUI
import AVFoundation
import NoiseCore

@MainActor
struct MixTrackList: View {
    @ObservedObject var model:AppModel
    let playlist:Playlist
    let rows:[Track]
    @State private var selected: Pair?
    struct Pair: Identifiable {let id:String;let index:Int}
    var body:some View {
        LazyVStack(spacing:2) {
            ForEach(Array(rows.enumerated()),id:\.offset) { index, song in
                TrackRow(model:model,player:model.player,song:song,context:rows,removableFrom:playlist.id)
                if index+1<rows.count {
                    let pair=PlaylistMix.key(song.id,rows[index+1].id)
                    HStack(spacing:10) {
                        Rectangle().fill(model.color.opacity(0.5)).frame(width:1,height:24).padding(.leading,21)
                        Button {
                            selected=Pair(id:pair,index:index)
                        } label: {
                            HStack(spacing:7){
                                Image(systemName:"record.circle")
                                Text(playlist.mix.pairs[pair] == nil ? "Auto" : "Personalizada")
                                Text(String(format:"%.1f s",playlist.mix.plan(song.id,rows[index+1].id).duration)).monospacedDigit()
                                Image(systemName:"chevron.right").font(.caption2)
                            }.font(.caption.weight(.medium)).foregroundStyle(model.color).padding(.vertical,5).padding(.horizontal,9)
                                .background(model.color.opacity(0.09),in:Capsule())
                        }.buttonStyle(.plain).help("Editar transición")
                        Spacer()
                    }
                }
            }
        }.sheet(item:$selected){ item in
            if rows.indices.contains(item.index+1) {
                MixEditorView(model:model,playlistID:playlist.id,rows:rows,index:item.index)
            }
        }
    }
}

@MainActor
private final class MixPreview:ObservableObject {
    private var engine:AVAudioEngine?
    private var player:AVAudioPlayerNode?
    private var flight:Task<Void,Never>?
    private var generation=UUID()
    @Published var playing=false
    @Published var preparing=false
    @Published var error:String?
    func stop() {
        generation=UUID();flight?.cancel();flight=nil
        player?.stop();engine?.stop();player=nil;engine=nil;preparing=false;playing=false
    }
    func start(outgoing:URL,incoming:URL,plan:MixPlan) {
        stop();preparing=true;error=nil
        let epoch=generation
        flight=Task { [weak self] in
            do {
                let prepared=try await Task.detached(priority:.userInitiated){
                    // The renderer reads only the transition and rate recovery.
                    try PCMTransitionRenderer.prepare(outgoing:outgoing,incoming:incoming,plan:plan)
                }.value
                guard !Task.isCancelled,let self,self.generation==epoch else{return}
                let engine=AVAudioEngine(),node=AVAudioPlayerNode()
                engine.attach(node);engine.connect(node,to:engine.mainMixerNode,format:prepared.audio.format)
                try engine.start()
                self.engine=engine;self.player=node;self.preparing=false;self.playing=true
                node.scheduleBuffer(prepared.audio,at:nil,options:[],completionCallbackType:.dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in if self?.generation==epoch {self?.stop()} }
                }
                node.play()
            } catch {
                guard !Task.isCancelled,let self,self.generation==epoch else{return}
                self.stop();self.error=error.localizedDescription
            }
        }
    }
}

@MainActor
struct MixEditorView: View {
    @ObservedObject var model:AppModel
    let playlistID:String
    let rows:[Track]
    let index:Int
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview=MixPreview()
    @State private var plan=MixPlan()
    @State private var lane:MixPlan.Lane = .outVolume
    @State private var pointTime=0.5
    @State private var pointValue=0.5
    @State private var selectedTime:Double?
    @State private var outgoingMark=""
    @State private var incomingMark=""
    @State private var length=6.0
    @State private var error:String?
    @State private var waveA:[WaveformBin]=[]
    @State private var waveB:[WaveformBin]=[]
    @State private var fileA:URL?
    @State private var fileB:URL?
    @State private var confirmCopy=false
    @State private var confirmReset=false
    @State private var accountID:String?
    init(model:AppModel,playlistID:String,rows:[Track],index:Int){self.model=model;self.playlistID=playlistID;self.rows=rows;self.index=index}
    private var a:Track {rows[index]}
    private var b:Track {rows[index+1]}
    private var pairKey:String {PlaylistMix.key(a.id,b.id)}
    private var currentMix:PlaylistMix?{model.playlist(playlistID)?.mix}
    private var floor:Double {
        guard index>0,let m=currentMix else{return 0}
        let p=m.plan(rows[index-1].id,a.id)
        return p.incomingFloor(p.window(outDuration:rows[index-1].duration,inDuration:a.duration))
    }
    private var ceiling:Double {
        guard index+2<rows.count,let m=currentMix else{return .infinity}
        let p=m.plan(b.id,rows[index+2].id)
        return p.window(outDuration:b.duration,inDuration:rows[index+2].duration).outStart
    }
    private var window:MixPlan.Window{plan.window(outDuration:a.duration,inDuration:b.duration)}
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Mezclas").font(.title.bold())
                Spacer()
                Button("Cerrar"){preview.stop();dismiss()}.buttonStyle(.plain)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:15) {
                    songLane(a, title:"Salida", bins:waveA, mark:window.outStart, duration:a.duration, color:model.color)
                    songLane(b, title:"Entrada", bins:waveB, mark:window.inStart, duration:b.duration,color:.indigo)
                    VStack(alignment:.leading,spacing:8) {
                        HStack{
                            Text("Marca de salida");Spacer()
                            TextField("2:32.00",text:$outgoingMark).textFieldStyle(.roundedBorder).frame(width:100).onSubmit{applyMarks()}
                            Button("−"){shift(out:true,by:-0.1)};Button("+"){shift(out:true,by:0.1)}
                        }
                        HStack{
                            Text(window.inDelay>0 ? "Retraso de entrada" : "Marca de entrada");Spacer()
                            TextField("0:00.00",text:$incomingMark).textFieldStyle(.roundedBorder).frame(width:100).onSubmit{applyMarks()}
                            Button("−"){shift(out:false,by:-0.1)};Button("+"){shift(out:false,by:0.1)}
                            Button("Aplicar"){applyMarks()}
                        }
                        Text("Una marca de entrada negativa retrasa el inicio de la siguiente canción.").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Duración de transición")
                        Spacer()
                        Button("−"){resize(length-0.1)}
                        Text(String(format:"%.1f s",length)).monospacedDigit().frame(width:65)
                        Button("+"){resize(length+0.1)}
                    }
                    Slider(value:Binding(get:{length},set:{length=$0}),in:1...25,step:0.1,onEditingChanged:{editing in if !editing {resize(length)}})
                    HStack {
                        Text("Velocidad durante transición").font(.headline)
                        Spacer()
                    }
                    rateSlider(outgoing:true);rateSlider(outgoing:false)
                    Divider()
                    Picker("Automatización",selection:$lane){ForEach(MixPlan.Lane.allCases){Text($0.label).tag($0)}}.pickerStyle(.segmented)
                        .onChange(of:lane){_,_ in selectedTime=nil;pointValue=MixPlan.curveValue(plan.points(lane),at:pointTime)}
                    curveGraph
                    HStack {
                        Text("Punto · "+MixPlan.label(pointTime*plan.duration)).monospacedDigit()
                        Slider(value:$pointTime,in:0...1,step:0.001)
                        Text(String(format:lane.bass ? "%.1f dB" : "%.0f %%",lane.bass ? pointValue:pointValue*100)).monospacedDigit().frame(width:75)
                        Slider(value:$pointValue,in:lane.bass ? -18...6:0...1,step:lane.bass ? 0.1:0.01)
                    }
                    HStack {
                        Button("Fijar punto"){
                            preview.stop();if plan.setPoint(lane,time:pointTime,value:pointValue,old:selectedTime){selectedTime=nil;error=nil}else{error="Máximo 24 puntos por curva."}
                        }.buttonStyle(.borderedProminent)
                        Button("Eliminar punto"){if let selectedTime{plan.removePoint(lane,time:selectedTime);self.selectedTime=nil}}.disabled(selectedTime==nil || selectedTime==0 || selectedTime==1)
                        Button("Eliminar puntos"){plan.clearInterior(lane);selectedTime=nil}
                        if !lane.bass{Button("Copiar layout en bajos"){confirmCopy=true}}
                    }
                    if let error { Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                    if let error=preview.error{Text(error).font(.caption).foregroundStyle(.red)}
                }.padding(.horizontal,2)
            }
            Divider()
            HStack {
                if preview.preparing{ProgressView().controlSize(.small)}
                Button(preview.playing ? "Pausar muestra" : "Escuchar transición"){
                    if preview.playing || preview.preparing{preview.stop()}
                    else if let fileA,let fileB{model.player.pauseForPreview();preview.start(outgoing:fileA,incoming:fileB,plan:plan)}
                }.disabled(fileA==nil || fileB==nil)
                if fileA==nil || fileB==nil{Text("Descarga los dos audios para previsualizar.").font(.caption).foregroundStyle(.secondary)}
                Spacer()
                Button("Restaurar Auto",role:.destructive){confirmReset=true}
                Button("Guardar mezcla"){save()}.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width:760,height:760)
        .task {
            accountID=model.account?.id
            plan=currentMix?.plan(a.id,b.id) ?? MixPlan()
            updateLabels()
            fileA=model.localAudio(a);fileB=model.localAudio(b)
            if let fileA {let task=Task.detached(priority:.utility){try AudioWaveform.read(fileA)}; if let rows=try? await task.value,!Task.isCancelled{waveA=rows}}
            if let fileB {let task=Task.detached(priority:.utility){try AudioWaveform.read(fileB)};if let rows=try? await task.value,!Task.isCancelled{waveB=rows}}
        }.onDisappear{preview.stop()}
        .confirmationDialog("¿Copiar la curva de volumen a bajos?",isPresented:$confirmCopy,titleVisibility:.visible){
            Button("Copiar"){plan.copyVolumeToBass(outgoing:lane.outgoing)}
        }.confirmationDialog("¿Restaurar la transición automática?",isPresented:$confirmReset,titleVisibility:.visible){
            Button("Restaurar",role:.destructive){
                guard valid else{error="La playlist cambió.";return}
                model.edit(LibraryOperation(.removeMixPair,target:playlistID,text:pairKey));dismiss()
            }
        }
    }
    private func songLane(_ track:Track,title:String,bins:[WaveformBin],mark:Double,duration:Double,color:Color)->some View{
        VStack(alignment:.leading,spacing:7){
            HStack(spacing:8){
                SongArt(model:model,track:track,radius:6).frame(width:38,height:38)
                VStack(alignment:.leading){Text(track.title).font(.headline).lineLimit(1);Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                Spacer();Text(title+" · "+MixPlan.label(mark)).font(.caption.monospacedDigit()).foregroundStyle(color)
            }
            GeometryReader {g in
                ZStack(alignment:.leading) {
                    RoundedRectangle(cornerRadius:8).fill(color.opacity(0.07))
                    Canvas {context,size in
                        guard !bins.isEmpty else{return}
                        let step=size.width/CGFloat(bins.count)
                        for (i,bin) in bins.enumerated(){
                            let h=max(1,min(size.height,CGFloat(bin.peak)*size.height))
                            let rect=CGRect(x:CGFloat(i)*step,y:(size.height-h)/2,width:max(1,step-1),height:h)
                            context.fill(Path(rect),with:.color(color.opacity(0.65)))
                        }
                    }
                    if bins.isEmpty{Text("Forma de onda no disponible localmente").font(.caption2).foregroundStyle(.secondary).frame(maxWidth:.infinity)}
                    Rectangle().fill(color).frame(width:2).offset(x:max(0,min(g.size.width-2,CGFloat(mark/max(1,duration))*g.size.width)))
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onEnded{v in
                    let time=Double(max(0,min(1,v.location.x/max(1,g.size.width))))*duration
                    if title=="Salida"{outgoingMark=MixPlan.label(time)}else{incomingMark=MixPlan.label(time)}
                    applyMarks()
                })
            }.frame(height:46)
        }
    }
    private var curveGraph:some View{
        GeometryReader{g in
            let points=plan.points(lane)
            let lo:Double=lane.bass ? -18:0,span:Double=lane.bass ? 24:1
            ZStack(alignment:.topLeading){
                RoundedRectangle(cornerRadius:10).fill(model.color.opacity(0.07))
                Path{p in
                    for (i,row) in points.enumerated(){
                        let pt=CGPoint(x:CGFloat(row.t)*g.size.width,y:(1-CGFloat((row.v-lo)/span))*g.size.height)
                        if i==0{p.move(to:pt)}else{p.addLine(to:pt)}
                    }
                }.stroke(model.color,lineWidth:2)
                ForEach(points,id:\.t){row in
                    Button{
                        selectedTime=row.t;pointTime=row.t;pointValue=row.v
                    }label:{Circle().fill(selectedTime==row.t ? Color.primary:model.color).frame(width:11,height:11)}
                        .buttonStyle(.plain).position(x:CGFloat(row.t)*g.size.width,y:(1-CGFloat((row.v-lo)/span))*g.size.height)
                }
            }.padding(6)
        }.frame(height:110)
    }
    private func rateSlider(outgoing:Bool)->some View{
        let value=outgoing ? plan.outRate:plan.inRate
        return HStack{
            Text(outgoing ? "Salida":"Entrada").frame(width:64,alignment:.leading)
            Button("−"){changeRate(outgoing,value-0.01)}
            Slider(value:Binding(get:{outgoing ? plan.outRate:plan.inRate},set:{changeRate(outgoing,$0)}),in:0.75...1.25,step:0.01)
            Button("+"){changeRate(outgoing,value+0.01)}
            Text(String(format:"%.2f×",value)).frame(width:60).monospacedDigit()
        }
    }
    private func changeRate(_ outgoing:Bool,_ rate:Double){
        var next=plan
        if outgoing{next.outRate=MixPlan.clamp(rate,0.75,1.25);next.outOffset=a.duration-window.outStart-next.duration*next.outRate}
        else{next.inRate=MixPlan.clamp(rate,0.75,1.25)}
        accept(next)
    }
    private func applyMarks(){
        guard let out=MixPlan.parseTime(outgoingMark),
              let entered=MixPlan.parseTime(incomingMark.hasPrefix("-") ? String(incomingMark.dropFirst()) : incomingMark) else{error="Marca de tiempo inválida.";return}
        var next=plan;next.outOffset=a.duration-next.duration*next.outRate-out
        next.inOffset=incomingMark.hasPrefix("-") ? -entered:entered
        accept(next)
    }
    private func shift(out:Bool,by:Double){
        if out{outgoingMark=MixPlan.label(max(0,window.outStart+by))}
        else{let value=window.inOffset+by;incomingMark=(value<0 ? "-":"")+MixPlan.label(abs(value))}
        applyMarks()
    }
    private func accept(_ proposed:MixPlan){
        preview.stop()
        do{plan=try proposed.constrained(outDuration:a.duration,inDuration:b.duration,outgoingFloor:floor,followingStart:ceiling);error=nil}
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func resize(_ value:Double){
        preview.stop()
        do{plan=try plan.resized(to:value,outDuration:a.duration,inDuration:b.duration,outgoingFloor:floor,followingStart:ceiling);error=nil}
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func updateLabels(){
        length=plan.duration;outgoingMark=MixPlan.label(window.outStart)
        incomingMark=(window.inOffset<0 ? "-":"")+MixPlan.label(abs(window.inOffset))
    }
    private var valid:Bool{
        guard model.account?.id==accountID,let p=model.playlist(playlistID),p.mix.enabled else{return false}
        return zip(p.trackIDs,p.trackIDs.dropFirst()).contains{ $0.0==a.id && $0.1==b.id }
    }
    private func save(){
        guard valid else{error="La playlist o la cuenta cambió.";return}
        do{
            let final=try plan.constrained(outDuration:a.duration,inDuration:b.duration,outgoingFloor:floor,followingStart:ceiling)
            model.edit(LibraryOperation(.mixPair,target:playlistID,text:pairKey,mixPlan:final))
            guard model.playlist(playlistID)?.mix.pairs[pairKey] == final else{error="No se pudo guardar la mezcla localmente.";return}
            preview.stop();dismiss()
        }catch{self.error=error.localizedDescription}
    }
}
