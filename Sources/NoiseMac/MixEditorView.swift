import SwiftUI
import AVFoundation
import Combine
import NoiseCore

@MainActor
struct MixTrackList: View {
    @ObservedObject var model:AppModel
    let playlist:Playlist
    let rows:[Track]
    @State private var selected: Pair?
    struct Pair: Identifiable {let id:String;let index:Int}
    var body:some View {
        let mix=playlist.mix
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
                                Text(mix.pairs[pair] == nil ? "Auto" : "Personalizada")
                                Text(String(format:"%.1f s",mix.plan(song.id,rows[index+1].id).duration)).monospacedDigit()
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
    private var previewDuration=1.0
    var progress:Double{
        guard playing,let player,let time=player.lastRenderTime,let clock=player.playerTime(forNodeTime:time),clock.sampleRate>0 else{return 0}
        return MixPlan.clamp(Double(clock.sampleTime)/clock.sampleRate/max(0.001,previewDuration),0,1)
    }
    @Published var playing=false
    @Published var preparing=false
    @Published var error:String?
    func stop() {
        guard flight != nil || engine != nil || playing || preparing else{return}
        generation=UUID();flight?.cancel();flight=nil
        player?.stop();engine?.stop();player=nil;engine=nil;preparing=false;playing=false
    }
    func start(outgoing:URL,incoming:URL,plan:MixPlan) {
        stop();preparing=true;error=nil
        let epoch=generation
        flight=Task { [weak self] in
            do {
                let work=Task.detached(priority:.userInitiated){
                    // The renderer reads only the transition and rate recovery.
                    try PCMTransitionRenderer.prepare(outgoing:outgoing,incoming:incoming,plan:plan)
                }
                let prepared=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled,let self,self.generation==epoch else{return}
                let engine=AVAudioEngine(),node=AVAudioPlayerNode()
                engine.attach(node);engine.connect(node,to:engine.mainMixerNode,format:prepared.audio.format)
                try engine.start()
                self.engine=engine;self.player=node;self.previewDuration=Double(prepared.boundaryFrame)/prepared.audio.format.sampleRate;self.preparing=false;self.playing=true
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
    let model:AppModel
    let playlistID:String
    let rows:[Track]
    let index:Int
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview=MixPreview()
    @State private var plan=MixPlan()
    @State private var lane:MixPlan.Lane = .outVolume
    @State private var chosenLane:Bool?
    @State private var modeSelected=false
    @State private var pending=false
    @State private var dragOriginal:MixPlan?
    @State private var preparingFiles=true
    @State private var workRoot=FileManager.default.temporaryDirectory.appendingPathComponent("noise-mix-"+UUID().uuidString,isDirectory:true)
    @State private var waveStatus:String?
    @State private var pointTime=0.5
    @State private var pointValue=0.5
    @State private var selectedTime:Double?
    @State private var outgoingMark=""
    @State private var incomingMark=""
    @State private var error:String?
    @State private var waveA:[WaveformBin]=[]
    @State private var waveB:[WaveformBin]=[]
    @State private var realDurationA:Double?
    @State private var realDurationB:Double?
    @State private var fileA:URL?
    @State private var fileB:URL?
    @State private var confirmCopy=false
    @State private var confirmReset=false
    @State private var accountID:String?
    init(model:AppModel,playlistID:String,rows:[Track],index:Int){self.model=model;self.playlistID=playlistID;self.rows=rows;self.index=index}
    private var a:Track {rows[index]}
    private var b:Track {rows[index+1]}
    private var outDuration:Double{realDurationA ?? a.duration}
    private var inDuration:Double{realDurationB ?? b.duration}
    private var outColor:Color{Color(hex:0xff9284)}
    private var inColor:Color{Color(hex:0x9b92ff)}
    private var pairKey:String {PlaylistMix.key(a.id,b.id)}
    private var currentMix:PlaylistMix?{model.playlist(playlistID)?.mix}
    private var floor:Double {
        guard index>0,let m=currentMix else{return 0}
        let p=m.plan(rows[index-1].id,a.id)
        return p.incomingFloor(p.window(outDuration:rows[index-1].duration,inDuration:outDuration))
    }
    private var ceiling:Double {
        guard index+2<rows.count,let m=currentMix else{return .infinity}
        let p=m.plan(b.id,rows[index+2].id)
        return p.window(outDuration:inDuration,inDuration:rows[index+2].duration).outStart
    }
    private var window:MixPlan.Window{plan.window(outDuration:outDuration,inDuration:inDuration)}
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Button{preview.stop();dismiss()}label:{Image(systemName:"xmark").font(.headline)}.buttonStyle(.plain).help("Cerrar")
                Spacer()
                Text("Mezclas").font(.title2.bold())
                Text("BETA").font(.caption2.bold()).foregroundStyle(.secondary)
                Spacer()
                Button{confirmReset=true}label:{Image(systemName:"trash")}.buttonStyle(.plain).help("Eliminar todos los puntos")
                Button("Guardar"){save()}.buttonStyle(.borderedProminent)
            }.padding(18)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    songRow(a,outgoing:true)
                    VStack(spacing:8){
                        graphLane(outgoing:true,bins:waveA)
                        Button{
                            if preview.playing || preview.preparing{preview.stop()}
                            else if let fileA,let fileB{preview.start(outgoing:fileA,incoming:fileB,plan:plan)}
                        }label:{
                            Label(preview.playing ? "Pausar muestra":"Previsualizar mezcla",systemImage:preview.playing ? "pause.fill":"play.fill")
                            if preview.preparing{ProgressView().controlSize(.small)}
                        }.buttonStyle(.borderedProminent).disabled(fileA==nil || fileB==nil)
                        graphLane(outgoing:false,bins:waveB)
                        HStack{
                            Text("Salida · "+MixPlan.label(window.outStart)).foregroundStyle(outColor)
                            Spacer()
                            Text("Entrada · "+signedLabel(window.inOffset)).foregroundStyle(inColor)
                        }.font(.caption.monospacedDigit())
                        Picker(selection:Binding(get:{plan.duration},set:{resize($0)})){
                            ForEach(durationOptions,id:\.self){v in Text(String(format:"%g s",v)).tag(v)}
                        }label:{Label("Duración de transición",systemImage:"clock")}.frame(maxWidth:300)
                    }.padding(12).background(.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:16))
                    songRow(b,outgoing:false)
                    VStack(alignment:.leading,spacing:9){
                        markControl(outgoing:true)
                        markControl(outgoing:false)
                        if floor>0 || ceiling.isFinite{
                            Text("Las marcas respetan los límites de las mezclas anterior y siguiente.").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(12).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                    if let waveStatus{Text(waveStatus).font(.caption).foregroundStyle(.secondary)}
                    if let error{Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)}
                    if let error=preview.error{Text(error).font(.caption).foregroundStyle(.red)}
                    HStack(spacing:10){
                        ForEach(["Auto","Fade","Crescendo"],id:\.self){name in
                            Button{applyPreset(name)}label:{Label(name,systemImage:name=="Auto" ? "sparkles":name=="Fade" ? "shuffle":"waveform").frame(maxWidth:.infinity)}.buttonStyle(.bordered)
                        }
                    }
                    VStack(alignment:.leading,spacing:12){
                        if let outgoing=chosenLane{
                            Text(outgoing ? "Audio 1 · Saliente":"Audio 2 · Entrante").font(.caption.bold()).foregroundStyle(outgoing ? outColor:inColor)
                            HStack{
                                Button{chooseMode(bass:false)}label:{Label("Volumen",systemImage:"speaker.wave.2").frame(maxWidth:.infinity)}.buttonStyle(.bordered).tint(modeSelected && !lane.bass ? (outgoing ? outColor:inColor):.secondary)
                                Button{chooseMode(bass:true)}label:{Label("Bajos",systemImage:"waveform").frame(maxWidth:.infinity)}.buttonStyle(.bordered).tint(modeSelected && lane.bass ? .orange:.secondary)
                            }
                            if modeSelected{pointControls}
                            Text("Velocidad durante transición").font(.headline)
                            rateSlider(outgoing:outgoing)
                            Text("Recupera 1× progresivamente después de la transición.").font(.caption).foregroundStyle(.secondary)
                        }else{Text("Presiona una barra para comenzar").foregroundStyle(.secondary).frame(maxWidth:.infinity)}
                    }.padding(14).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                }.padding(18)
            }
        }.frame(minWidth:540,idealWidth:700,maxWidth:760,minHeight:480,idealHeight:760,maxHeight:820)
        .task {
            accountID=model.account?.id
            plan=currentMix?.plan(a.id,b.id) ?? MixPlan()
            updateLabels()
            model.player.pauseForPreview()
            let cache=OfflineStore(root:workRoot)
            fileA=model.localAudio(a);fileB=model.localAudio(b)
            if fileA==nil{fileA=try? await model.mixEditorAudio(a,cache:cache)}
            if !Task.isCancelled,fileB==nil{fileB=try? await model.mixEditorAudio(b,cache:cache)}
            if Task.isCancelled {try? FileManager.default.removeItem(at:cache.root);return}
            let first=fileA,second=fileB
            let measures=Task.detached(priority:.utility){()->(Double?,Double?) in
                func duration(_ url:URL?)->Double?{
                    guard let url,let file=try? AVAudioFile(forReading:url),file.processingFormat.sampleRate>0 else{return nil}
                    return Double(file.length)/file.processingFormat.sampleRate
                }
                return (duration(first),duration(second))
            }
            let durations=await measures.value
            guard !Task.isCancelled else{try? FileManager.default.removeItem(at:cache.root);return}
            realDurationA=durations.0;realDurationB=durations.1;updateLabels()
            preparingFiles=false
            if fileA==nil || fileB==nil{waveStatus="No se pudo preparar el audio. Puedes editar y guardar las curvas."}
        }
        .task(id:waveRequest(outgoing:true)){await readWave(outgoing:true)}
        .task(id:waveRequest(outgoing:false)){await readWave(outgoing:false)}
        .onReceive(model.$account){member in if let accountID,member?.id != accountID{preview.stop();dismiss()}}
        .onDisappear{preview.stop();let root=workRoot;Task.detached(priority:.utility){try? FileManager.default.removeItem(at:root)}}
        .confirmationDialog("¿Copiar layout en bajos?",isPresented:$confirmCopy,titleVisibility:.visible){
            Button("Copiar"){preview.stop();plan.copyVolumeToBass(outgoing:lane.outgoing);pending=false;selectedTime=nil}
        }
        .confirmationDialog("¿Eliminar todos los puntos?",isPresented:$confirmReset,titleVisibility:.visible){
            Button("Eliminar",role:.destructive){applyPreset("Auto")}
        }message:{Text("Se restaurarán las curvas originales de ambos audios. Se conservarán la duración, los desplazamientos y las velocidades.")}
    }
    private var durationOptions:[Double]{
        let values=(0..<49).map{1+Double($0)*0.5}
        return values.contains(plan.duration) ? values:(values+[plan.duration]).sorted()
    }
    private func signedLabel(_ value:Double)->String{(value<0 ? "-":"")+MixPlan.label(abs(value))}
    private func songRow(_ track:Track,outgoing:Bool)->some View{
        HStack(spacing:10){
            SongArt(model:model,track:track,radius:8).frame(width:48,height:48)
            VStack(alignment:.leading,spacing:3){
                Text(track.title).font(.headline).lineLimit(1)
                Text(track.artistLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(outgoing ? "Audio 1 · Saliente":"Audio 2 · Entrante").font(.caption2.bold()).foregroundStyle(outgoing ? outColor:inColor)
            }
            Spacer();Text(durationLabel(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
    private struct WaveRequest:Equatable{
        let url:URL?
        let start:Double
        let length:Double
        let delay:Double
    }
    private func waveRequest(outgoing:Bool)->WaveRequest{
        WaveRequest(url:outgoing ? fileA:fileB,start:outgoing ? window.outStart:window.inStart,
                    length:outgoing ? window.outLength*plan.outRate:max(0,window.duration-window.inDelay)*plan.inRate,
                    delay:outgoing ? 0:window.inDelay)
    }
    private func readWave(outgoing:Bool)async{
        let request=waveRequest(outgoing:outgoing)
        guard let file=request.url else{return}
        do{try await Task.sleep(for:.milliseconds(120))}catch{return}
        let job=Task.detached(priority:.utility){(try? AudioWaveform.read(file,count:180,start:request.start,length:request.length)) ?? []}
        let result=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
        guard !Task.isCancelled,request==waveRequest(outgoing:outgoing) else{return}
        if outgoing{waveA=result}else{waveB=result}
    }
    private func graphLane(outgoing:Bool,bins:[WaveformBin])->some View{
        let color=outgoing ? outColor:inColor
        let volume:MixPlan.Lane=outgoing ? .outVolume:.inVolume
        let bass:MixPlan.Lane=outgoing ? .outBass:.inBass
        return GeometryReader{geo in
            let w=max(1,geo.size.width-16),h=max(1,geo.size.height-16)
            ZStack(alignment:.topLeading){
                RoundedRectangle(cornerRadius:10).fill(color.opacity(0.08))
                Canvas{context,size in
                    let width=size.width,height=size.height
                    for i in 0...4{
                        let y=height*CGFloat(i)/4
                        var path=Path();path.move(to:CGPoint(x:0,y:y));path.addLine(to:CGPoint(x:width,y:y))
                        context.stroke(path,with:.color(.secondary.opacity(0.15)),lineWidth:1)
                    }
                    let delay=outgoing ? 0:CGFloat(window.inDelay/max(0.001,window.duration))
                    let length=outgoing ? CGFloat(window.outLength/max(0.001,window.duration)):1-delay
                    let step=width*length/CGFloat(max(1,bins.count))
                    for (i,bin) in bins.enumerated(){
                        let amplitude=max(1,min(height,CGFloat(bin.peak*0.65+bin.rms)*height))
                        let rect=CGRect(x:width*delay+CGFloat(i)*step,y:(height-amplitude)/2,width:max(0.6,step*0.72),height:amplitude)
                        context.fill(Path(rect),with:.color(color.opacity(0.38)))
                    }
                }.padding(8)
                if bins.isEmpty{
                    Text(preparingFiles ? "Cargando ondas…":"Ondas no disponibles").font(.caption2).foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                ForEach([volume,bass]){curve in
                    let curveColor=curve.bass ? Color.orange:color
                    let points=displayPoints(curve)
                    Path{path in
                        for (i,p) in points.enumerated(){
                            let pt=graphPoint(p,lane:curve,w:w,h:h)
                            if i==0{path.move(to:pt)}else{path.addLine(to:pt)}
                        }
                    }.stroke(curveColor,style:StrokeStyle(lineWidth:lane==curve && modeSelected ? 2.8:1.6,dash:curve.bass ? [5,3]:[])).allowsHitTesting(false)
                    ForEach(points,id:\.t){p in
                        Button{
                            chooseLane(outgoing);lane=curve;modeSelected=true;selectedTime=p.t;pointTime=p.t;pointValue=p.v;pending=false
                        }label:{Circle().fill(curveColor).overlay(Circle().strokeBorder(.white.opacity(0.8),lineWidth:1)).frame(width:10,height:10)}
                        .buttonStyle(.plain).position(graphPoint(p,lane:curve,w:w,h:h))
                    }
                }
                if preview.playing{
                    TimelineView(.animation(minimumInterval:1.0/30)){
                        _ in Rectangle().fill(.white.opacity(0.9)).frame(width:1.5,height:h).position(x:8+w*CGFloat(preview.progress),y:8+h/2)
                    }.allowsHitTesting(false)
                }
                RoundedRectangle(cornerRadius:10).strokeBorder(chosenLane==outgoing ? color:color.opacity(0.25),lineWidth:1).allowsHitTesting(false)
            }.contentShape(Rectangle()).simultaneousGesture(
                DragGesture(minimumDistance:6).onChanged{v in
                    if dragOriginal==nil{chooseLane(outgoing);dragOriginal=plan}
                    guard let original=dragOriginal,abs(v.translation.width)>=abs(v.translation.height) else{return}
                    var draft=original
                    let delta=Double(v.translation.width/max(1,geo.size.width))*original.duration*(outgoing ? original.outRate:original.inRate)
                    if outgoing{draft.outOffset=original.outOffset+delta}else{draft.inOffset=original.inOffset-delta}
                    accept(draft)
                }.onEnded{_ in dragOriginal=nil}
            ).onTapGesture{chooseLane(outgoing)}
        }.frame(height:146)
    }
    private func graphPoint(_ p:MixPoint,lane:MixPlan.Lane,w:CGFloat,h:CGFloat)->CGPoint{
        let normalized=lane.bass ? (p.v+18)/24:p.v
        return CGPoint(x:8+CGFloat(p.t)*w,y:8+(1-CGFloat(normalized))*h)
    }
    private func displayPoints(_ curve:MixPlan.Lane)->[MixPoint]{
        guard pending,modeSelected,lane==curve else{return plan.points(curve)}
        var copy=plan
        _=copy.setPoint(curve,time:pointTime,value:pointValue,old:selectedTime)
        return copy.points(curve)
    }
    private func chooseLane(_ outgoing:Bool){
        guard chosenLane != outgoing else{return}
        chosenLane=outgoing;modeSelected=false;pending=false;selectedTime=nil
        lane=outgoing ? .outVolume:.inVolume
    }
    private func chooseMode(bass:Bool){
        guard let outgoing=chosenLane else{return}
        lane=outgoing ? (bass ? .outBass:.outVolume):(bass ? .inBass:.inVolume)
        modeSelected=true;selectedTime=nil;pending=false;pointTime=0.5;pointValue=MixPlan.curveValue(plan.points(lane),at:pointTime)
    }
    private var pointControls:some View{
        VStack(alignment:.leading,spacing:8){
            if !lane.bass{
                HStack{
                    Button("Inicio"){selectEndpoint(0)};Button("Final"){selectEndpoint(1)}
                }
            }
            HStack{Text("Tiempo del marcador");Spacer();Text(MixPlan.label(pointTime*plan.duration)).monospacedDigit()}
            HStack{
                Button("−"){changePointTime(pointTime-0.01/plan.duration)}
                Slider(value:Binding(get:{pointTime},set:{changePointTime($0)}),in:0...1,step:0.01/plan.duration).disabled(selectedTime==0 || selectedTime==1)
                Button("+"){changePointTime(pointTime+0.01/plan.duration)}
            }
            HStack{Text("Nivel");Spacer();Text(String(format:lane.bass ? "%.1f dB":"%.0f %%",lane.bass ? pointValue:pointValue*100)).monospacedDigit()}
            HStack{
                Button("−"){changePointValue(pointValue-(lane.bass ? 0.1:0.01))}
                Slider(value:Binding(get:{pointValue},set:{changePointValue($0)}),in:lane.bass ? -18...6:0...1,step:lane.bass ? 0.1:0.01)
                Button("+"){changePointValue(pointValue+(lane.bass ? 0.1:0.01))}
            }
            HStack{
                Button("Fijar punto"){_ = commitPoint()}.buttonStyle(.borderedProminent)
                Button("Eliminar punto"){if let selectedTime{preview.stop();plan.removePoint(lane,time:selectedTime);self.selectedTime=nil;pending=false}}.disabled(selectedTime==nil || selectedTime==0 || selectedTime==1)
            }
            if !lane.bass{Button("Copiar layout en bajos"){confirmCopy=true}}
            Button("Eliminar todos los puntos",role:.destructive){confirmReset=true}
        }
    }
    private func selectEndpoint(_ time:Double){selectedTime=time;pointTime=time;pointValue=MixPlan.curveValue(plan.points(lane),at:time);pending=false}
    private func changePointTime(_ value:Double){guard selectedTime != 0,selectedTime != 1 else{return};preview.stop();pointTime=MixPlan.clamp(value,0,1);pending=true}
    private func changePointValue(_ value:Double){preview.stop();pointValue=MixPlan.clamp(value,lane.bass ? -18:0,lane.bass ? 6:1);pending=true}
    private func commitPoint()->Bool{
        preview.stop()
        guard plan.setPoint(lane,time:pointTime,value:pointValue,old:selectedTime) else{error="Máximo 24 puntos por curva.";return false}
        selectedTime=pointTime;pending=false;error=nil;return true
    }
    private func applyPreset(_ name:String){
        preview.stop()
        var fresh=MixPlan();fresh.duration=plan.duration;fresh.outOffset=plan.outOffset;fresh.inOffset=plan.inOffset;fresh.outRate=plan.outRate;fresh.inRate=plan.inRate
        if name=="Crescendo"{fresh.outVolume=[.init(t:0,v:1),.init(t:0.55,v:0.8),.init(t:1,v:0)];fresh.inVolume=[.init(t:0,v:0),.init(t:0.55,v:0.12),.init(t:1,v:1)]}
        plan=fresh;pending=false;selectedTime=nil;pointTime=0.5;pointValue=MixPlan.curveValue(plan.points(lane),at:pointTime);error=nil;updateLabels()
    }
    private func markControl(outgoing:Bool)->some View{
        let minimum=outgoing ? min(floor,window.outStart):(-max(0,window.duration-0.25))
        let release=plan.inRate==1 ? 0:plan.inRate+1
        let latestEntry=max(0,min(inDuration-window.duration*plan.inRate-release,ceiling-max(5,window.duration*plan.inRate+release)))
        let maximum=outgoing ? max(minimum,outDuration-min(0.25,window.duration)*plan.outRate):max(latestEntry,window.inOffset)
        let current=outgoing ? window.outStart:window.inOffset
        return VStack(alignment:.leading,spacing:5){
            HStack{Text(outgoing ? "Marca de salida":"Marca de entrada");Spacer()
                TextField("0:00.00",text:outgoing ? $outgoingMark:$incomingMark).textFieldStyle(.roundedBorder).frame(width:95).onSubmit{applyMarks()}
                Button("−"){shift(out:outgoing,by:-0.01)};Button("+"){shift(out:outgoing,by:0.01)}
            }
            Slider(value:Binding(get:{MixPlan.clamp(current,minimum,max(minimum+0.01,maximum))},set:{value in
                if outgoing{outgoingMark=MixPlan.label(value)}else{incomingMark=signedLabel(value)}
                applyMarks()
            }),in:minimum...max(minimum+0.01,maximum),step:0.01)
        }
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
        if outgoing{next.outRate=MixPlan.clamp(rate,0.75,1.25);next.outOffset=outDuration-window.outStart-next.duration*next.outRate}
        else{next.inRate=MixPlan.clamp(rate,0.75,1.25)}
        let before=window,after=next.window(outDuration:outDuration,inDuration:inDuration)
        guard abs(before.outStart-after.outStart)<1e-5,abs(before.inOffset-after.inOffset)<1e-5,
              abs(after.duration-next.duration)<1e-5 else{error=MixPlan.ConstraintError.movesSourceMark.localizedDescription;return}
        accept(next,strict:true)
    }
    private func applyMarks(){
        guard let out=MixPlan.parseTime(outgoingMark),
              let entered=MixPlan.parseTime(incomingMark.hasPrefix("-") ? String(incomingMark.dropFirst()) : incomingMark) else{error="Marca de tiempo inválida.";return}
        var next=plan;next.outOffset=outDuration-next.duration*next.outRate-out
        next.inOffset=incomingMark.hasPrefix("-") ? -entered:entered
        accept(next)
    }
    private func shift(out:Bool,by:Double){
        if out{outgoingMark=MixPlan.label(max(0,window.outStart+by))}
        else{let value=window.inOffset+by;incomingMark=(value<0 ? "-":"")+MixPlan.label(abs(value))}
        applyMarks()
    }
    private func accept(_ proposed:MixPlan,strict:Bool=false){
        preview.stop()
        do{
            let candidate=try proposed.constrained(outDuration:outDuration,inDuration:inDuration,outgoingFloor:floor,followingStart:ceiling)
            if strict && (abs(candidate.outOffset-proposed.outOffset)>1e-5 || abs(candidate.inOffset-proposed.inOffset)>1e-5){throw MixPlan.ConstraintError.movesSourceMark}
            plan=candidate;error=nil
        }
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func resize(_ value:Double){
        preview.stop()
        do{plan=try plan.resized(to:value,outDuration:outDuration,inDuration:inDuration,outgoingFloor:floor,followingStart:ceiling);error=nil}
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func updateLabels(){
        outgoingMark=MixPlan.label(window.outStart)
        incomingMark=(window.inOffset<0 ? "-":"")+MixPlan.label(abs(window.inOffset))
    }
    private var valid:Bool{
        guard model.account?.id==accountID,let p=model.playlist(playlistID),p.mix.enabled else{return false}
        return zip(p.trackIDs,p.trackIDs.dropFirst()).contains{ $0.0==a.id && $0.1==b.id }
    }
    private func save(){
        guard valid else{error="La playlist o la cuenta cambió.";return}
        if outgoingMark != MixPlan.label(window.outStart) || incomingMark != signedLabel(window.inOffset) {
            applyMarks();guard error==nil else{return}
        }
        if pending && !commitPoint(){return}
        do{
            let final=try plan.constrained(outDuration:outDuration,inDuration:inDuration,outgoingFloor:floor,followingStart:ceiling)
            model.edit(LibraryOperation(.mixPair,target:playlistID,text:pairKey,mixPlan:final))
            guard model.playlist(playlistID)?.mix.pairs[pairKey] == final else{error="No se pudo guardar la mezcla localmente.";return}
            preview.stop();dismiss()
        }catch{self.error=error.localizedDescription}
    }
}
