import SwiftUI
import AVFoundation
import Combine
import NoiseCore

struct MixEditorContext:Identifiable,Sendable {
    let id=UUID()
    let playlistID:String
    let accountID:String?
    let a:Track,b:Track
    let pairKey:String
    let initial:MixPlan
    let previous:MixPlan?,following:MixPlan?
    let previousDuration:Double,followingDuration:Double
}

@MainActor
struct MixTrackList: View {
    let model:AppModel
    let playlist:Playlist
    let rows:[Track]
    @State private var visibleLimit=80
    var body:some View {
        let mix=model.mixIndex(playlist)
        LazyVStack(spacing:2) {
            ForEach(Array(rows.prefix(visibleLimit).enumerated()),id:\.offset) { index, song in
                TrackRow(model:model,player:model.player,song:song,context:rows,removableFrom:playlist.id).id(song.id)
                if index+1<rows.count {
                    let next=rows[index+1]
                    let pair=PlaylistMix.key(song.id,next.id)
                    let saved=mix.storedPlan(key:pair)
                    HStack(spacing:10) {
                        Rectangle().fill(model.color.opacity(0.5)).frame(width:1,height:24).padding(.leading,21)
                        Button {
                            model.presentation.mix=MixEditorContext(playlistID:playlist.id,accountID:model.account?.id,a:song,b:next,pairKey:pair,initial:saved ?? MixPlan(),
                                previous:index>0 ? mix.plan(rows[index-1].id,song.id):nil,
                                following:index+2<rows.count ? mix.plan(next.id,rows[index+2].id):nil,
                                previousDuration:index>0 ? rows[index-1].duration:0,followingDuration:index+2<rows.count ? rows[index+2].duration:0)
                        } label: {
                            HStack(spacing:7){
                                Image(systemName:"record.circle")
                                Text(saved == nil ? "Auto" : "Personalizada")
                                Text(String(format:"%.1f s",(saved ?? MixPlan()).duration)).monospacedDigit()
                                Image(systemName:"chevron.right").font(.caption2)
                            }.font(.caption.weight(.medium)).foregroundStyle(model.color).padding(.vertical,5).padding(.horizontal,9)
                                .background(model.color.opacity(0.09),in:Capsule())
                        }.buttonStyle(.plain).help("Editar transición")
                        Spacer()
                    }
                }
            }
            if rows.count>visibleLimit{
                Button("Mostrar más · \(rows.count-visibleLimit) restantes"){visibleLimit+=80}.buttonStyle(.bordered)
            }
        }
    }
}

/// Serialize AVAudioEngine lifecycle away from the UI. Generation tokens
/// prevent a delayed stop or completion from interrupting a newer preview.
private actor MixPreviewOutput {
    private var engine:AVAudioEngine?
    private var player:AVAudioPlayerNode?
    private var revision=0
    private func clear(){player?.stop();engine?.stop();player=nil;engine=nil}
    func stop(_ token:Int){guard token>=revision else{return};revision=token;clear()}
    func play(_ prepared:PCMTransitionRenderer.Prepared,token:Int,finished:@escaping @Sendable ()->Void)throws->Bool{
        guard token>=revision else{return false}
        revision=token;clear()
        let graph=AVAudioEngine(),node=AVAudioPlayerNode()
        graph.attach(node);graph.connect(node,to:graph.mainMixerNode,format:prepared.audio.format)
        try graph.start();engine=graph;player=node
        node.scheduleBuffer(prepared.audio,at:nil,options:[],completionCallbackType:.dataPlayedBack){_ in finished()}
        node.play();return true
    }
}

@MainActor
private final class MixPreview:ObservableObject {
    private let output=MixPreviewOutput()
    private var flight:Task<Void,Never>?
    private var generation=0
    private var previewDuration=1.0
    private var started=0.0
    var progress:Double{playing ? MixPlan.clamp((ProcessInfo.processInfo.systemUptime-started)/max(0.001,previewDuration),0,1):0}
    @Published var playing=false
    @Published var preparing=false
    @Published var error:String?
    func stop() {
        guard flight != nil || playing || preparing else{return}
        generation+=1;flight?.cancel();flight=nil
        let token=generation,output=output
        Task{await output.stop(token)}
        if preparing{preparing=false};if playing{playing=false}
    }
    func start(outgoing:URL,incoming:URL,plan:MixPlan) {
        stop();generation+=1;preparing=true;error=nil
        let epoch=generation
        flight=Task { [weak self] in
            do {
                let work=Task.detached(priority:.userInitiated){try PCMTransitionRenderer.prepare(outgoing:outgoing,incoming:incoming,plan:plan)}
                let prepared=try await withTaskCancellationHandler(operation:{try await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled,let self,self.generation==epoch else{return}
                let played=try await self.output.play(prepared,token:epoch){[weak self] in
                    Task{@MainActor in if self?.generation==epoch{self?.stop()}}
                }
                guard played,!Task.isCancelled,self.generation==epoch else{return}
                self.previewDuration=Double(prepared.boundaryFrame)/prepared.audio.format.sampleRate
                self.started=ProcessInfo.processInfo.systemUptime;self.preparing=false;self.playing=true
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
    let context:MixEditorContext
    @Environment(\.dismiss) private var dismiss
    @StateObject private var preview=MixPreview()
    @State private var plan:MixPlan
    @State private var basePlan:MixPlan
    @State private var lane:MixPlan.Lane = .outVolume
    @State private var chosenLane:Bool?=true
    @State private var modeSelected=true
    @State private var pending=false
    @State private var dragOriginal:MixPlan?
    @State private var previewRequest:UUID?
    @State private var previewFiles:(URL,URL)?
    @State private var workRoot=FileManager.default.temporaryDirectory.appendingPathComponent("noise-mix-"+UUID().uuidString,isDirectory:true)
    @State private var pointTime=0.5
    @State private var pointValue=0.5
    @State private var selectedTime:Double?
    @State private var outgoingMark=""
    @State private var incomingMark=""
    @State private var error:String?
    @State private var confirmCopy=false
    @State private var confirmReset=false
    @State private var saving=false
    init(model:AppModel,context:MixEditorContext){
        self.model=model;self.context=context
        _plan=State(initialValue:context.initial)
        _basePlan=State(initialValue:context.initial)
        _pointValue=State(initialValue:MixPlan.curveValue(context.initial.outVolume,at:0.5))
        let w=context.initial.window(outDuration:context.a.duration,inDuration:context.b.duration)
        _outgoingMark=State(initialValue:MixPlan.label(w.outStart))
        _incomingMark=State(initialValue:(w.inOffset<0 ? "-":"")+MixPlan.label(abs(w.inOffset)))
    }
    private var a:Track{context.a}
    private var b:Track{context.b}
    private var outDuration:Double{a.duration}
    private var inDuration:Double{b.duration}
    private var outColor:Color{Color(hex:0xff9284)}
    private var inColor:Color{Color(hex:0x9b92ff)}
    private var floor:Double{
        guard let p=context.previous else{return 0}
        return p.incomingFloor(p.window(outDuration:context.previousDuration,inDuration:outDuration))
    }
    private var ceiling:Double{
        guard let p=context.following else{return .infinity}
        return p.window(outDuration:inDuration,inDuration:context.followingDuration).outStart
    }
    private var window:MixPlan.Window{plan.window(outDuration:outDuration,inDuration:inDuration)}
    var body:some View {
        VStack(spacing:0) {
            editorHeader
            Divider()
            HStack(alignment:.top,spacing:0){
                timelinePanel
                Divider()
                inspectorPanel
            }
        }.disabled(saving).frame(minWidth:850,idealWidth:1060,maxWidth:1250,minHeight:560,idealHeight:740,maxHeight:900)
        // Opening, dragging, saving and closing are metadata-only. Resolve the
        // actual audio exclusively when the user explicitly requests a sample.
        .task(id:previewRequest){
            guard let request=previewRequest else{return}
            let cache=OfflineStore(root:workRoot.appendingPathComponent(request.uuidString,isDirectory:true))
            var transferred=false
            defer{if !transferred{let root=cache.root;Task.detached(priority:.utility){try? FileManager.default.removeItem(at:root)}}}
            do{
                let first=try await model.mixEditorAudio(a,cache:cache)
                try Task.checkCancellation()
                let second=try await model.mixEditorAudio(b,cache:cache)
                try Task.checkCancellation()
                guard previewRequest==request else{return}
                model.player.pauseForPreview()
                preview.start(outgoing:first,incoming:second,plan:plan)
                previewFiles=(first,second);transferred=true;previewRequest=nil
            }catch{
                guard !Task.isCancelled,previewRequest==request else{return}
                previewRequest=nil;preview.error="No se pudo preparar la muestra. Puedes editar y guardar la mezcla."
            }
        }
        .onReceive(model.$account){member in if member?.id != context.accountID{stopPreview();dismiss()}}
        .onReceive(model.$libraryRevision.dropFirst().receive(on:RunLoop.main)){_ in
            guard !saving,let p=model.playlist(context.playlistID)else{return}
            let latest=model.mixIndex(p).storedPlan(key:context.pairKey) ?? MixPlan()
            guard latest != basePlan else{return}
            if plan==basePlan,!pending{
                stopPreview();plan=latest;basePlan=latest;selectedTime=nil;updateLabels();pointValue=MixPlan.curveValue(plan.points(lane),at:pointTime)
            }else{error="La transición cambió en otro dispositivo. Cierra y abre para revisar la versión nueva antes de guardar."}
        }
        .onDisappear{stopPreview();let root=workRoot;Task.detached(priority:.utility){try? FileManager.default.removeItem(at:root)}}
        .confirmationDialog("¿Copiar layout en bajos?",isPresented:$confirmCopy,titleVisibility:.visible){
            Button("Copiar"){stopPreview();plan.copyVolumeToBass(outgoing:lane.outgoing);pending=false;selectedTime=nil}
        }
        .confirmationDialog("¿Eliminar todos los puntos?",isPresented:$confirmReset,titleVisibility:.visible){
            Button("Eliminar",role:.destructive){applyPreset("Auto")}
        }message:{Text("Se restaurarán las curvas originales de ambos audios. Se conservarán la duración, los desplazamientos y las velocidades.")}
    }
    private var editorHeader:some View{
        HStack(spacing:14) {
            Button{stopPreview();dismiss()}label:{Image(systemName:"xmark").font(.headline)}.buttonStyle(.plain).help("Cerrar")
            VStack(alignment:.leading,spacing:3){
                Text("Editor de mezclas").font(.title2.bold())
                Text("Transición entre dos canciones").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button{togglePreview()}label:{
                Label(preview.playing || preview.preparing || previewRequest != nil ? "Detener muestra":"Previsualizar mezcla",systemImage:preview.playing || preview.preparing || previewRequest != nil ? "stop.fill":"play.fill")
                if preview.preparing || previewRequest != nil{ProgressView().controlSize(.small)}
            }.buttonStyle(.bordered)
            Button(saving ? "Guardando…":"Guardar"){save()}.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(saving)
        }.padding(18)
    }
    private var timelinePanel:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text("Línea de tiempo").font(.headline)
                        Text("Ondas ilustrativas · arrastra para ajustar las marcas").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Duración",selection:Binding(get:{plan.duration},set:{resize($0)})){
                        ForEach(durationOptions,id:\.self){v in Text(String(format:"%g s",v)).tag(v)}
                    }.frame(width:168)
                }
                songRow(a,outgoing:true)
                graphLane(outgoing:true)
                markControl(outgoing:true)
                Divider()
                songRow(b,outgoing:false)
                graphLane(outgoing:false)
                markControl(outgoing:false)
                if floor>0 || ceiling.isFinite{
                    Text("Las marcas respetan las mezclas anterior y siguiente.").font(.caption).foregroundStyle(.secondary)
                }
                if let error{Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)}
                if let error=preview.error{Text(error).font(.caption).foregroundStyle(.red)}
            }.padding(20)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private var inspectorPanel:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                Text("Ajustes de transición").font(.headline)
                HStack(spacing:6){
                    ForEach(["Auto","Fade","Crescendo"],id:\.self){name in
                        Button(name){applyPreset(name)}.buttonStyle(.bordered).frame(maxWidth:.infinity)
                    }
                }
                Divider()
                Picker("Pista",selection:Binding(get:{chosenLane ?? true},set:{chooseLane($0)})){
                    Text("Saliente").tag(true)
                    Text("Entrante").tag(false)
                }.pickerStyle(.segmented)
                if let outgoing=chosenLane{
                    Text(outgoing ? "Audio 1 · Saliente":"Audio 2 · Entrante").font(.subheadline.bold()).foregroundStyle(outgoing ? outColor:inColor)
                    Picker("Curva",selection:Binding(get:{lane.bass},set:{chooseMode(bass:$0)})){
                        Text("Volumen").tag(false);Text("Bajos").tag(true)
                    }.pickerStyle(.segmented)
                    if modeSelected{pointControls}
                    else{Button("Editar puntos"){chooseMode(bass:false)}.buttonStyle(.bordered)}
                    Divider()
                    Text("Velocidad durante transición").font(.headline)
                    rateSlider(outgoing:outgoing)
                    Text("Recupera 1× progresivamente después de la transición.").font(.caption).foregroundStyle(.secondary)
                }else{
                    Text("Selecciona una pista o un punto en la línea de tiempo.").font(.callout).foregroundStyle(.secondary)
                    Button("Editar pista saliente"){chooseLane(true);chooseMode(bass:false)}.buttonStyle(.bordered)
                }
                Divider()
                Button("Restaurar curvas",role:.destructive){confirmReset=true}.buttonStyle(.bordered)
            }.padding(18)
        }.frame(width:320)
    }
    private func togglePreview(){
        if previewRequest != nil || preview.playing || preview.preparing{stopPreview()}
        else if let files=previewFiles,FileManager.default.fileExists(atPath:files.0.path),FileManager.default.fileExists(atPath:files.1.path){
            model.player.pauseForPreview();preview.start(outgoing:files.0,incoming:files.1,plan:plan)
        }else{previewFiles=nil;preview.error=nil;previewRequest=UUID()}
    }
    private func stopPreview(){previewRequest=nil;preview.stop()}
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
    private func graphLane(outgoing:Bool)->some View{
        let w=window
        let bins=IllustrativeMixWave.bars
        let delay=outgoing ? 0:CGFloat(w.inDelay/max(0.001,w.duration))
        let length=outgoing ? CGFloat(w.outLength/max(0.001,w.duration)):1-delay
        let color=outgoing ? outColor:inColor
        let volume:MixPlan.Lane=outgoing ? .outVolume:.inVolume
        let bass:MixPlan.Lane=outgoing ? .outBass:.inBass
        return GeometryReader{geo in
            let w=max(1,geo.size.width-16),h=max(1,geo.size.height-16)
            ZStack(alignment:.topLeading){
                RoundedRectangle(cornerRadius:10).fill(color.opacity(0.08))
                Canvas(rendersAsynchronously:true){context,size in
                    let width=size.width,height=size.height
                    for i in 0...4{
                        let y=height*CGFloat(i)/4
                        var path=Path();path.move(to:CGPoint(x:0,y:y));path.addLine(to:CGPoint(x:width,y:y))
                        context.stroke(path,with:.color(.secondary.opacity(0.15)),lineWidth:1)
                    }
                    let step=width*length/CGFloat(max(1,bins.count))
                    var bars=Path()
                    for (i,bin) in bins.enumerated(){
                        let amplitude=max(1,min(height,bin*height))
                        let rect=CGRect(x:width*delay+CGFloat(i)*step,y:(height-amplitude)/2,width:max(0.6,step*0.72),height:amplitude)
                        bars.addRect(rect)
                    }
                    context.fill(bars,with:.color(color.opacity(0.38)))
                }.padding(8)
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
                    TimelineView(.animation(minimumInterval:1.0/12)){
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
        }.frame(height:132)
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
        chosenLane=outgoing;modeSelected=true;pending=false;selectedTime=nil
        lane=outgoing ? .outVolume:.inVolume
        pointTime=0.5;pointValue=MixPlan.curveValue(plan.points(lane),at:pointTime)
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
                Button("Eliminar punto"){if let selectedTime{stopPreview();plan.removePoint(lane,time:selectedTime);self.selectedTime=nil;pending=false}}.disabled(selectedTime==nil || selectedTime==0 || selectedTime==1)
            }
            if !lane.bass{Button("Copiar layout en bajos"){confirmCopy=true}}
            Button("Eliminar todos los puntos",role:.destructive){confirmReset=true}
        }
    }
    private func selectEndpoint(_ time:Double){selectedTime=time;pointTime=time;pointValue=MixPlan.curveValue(plan.points(lane),at:time);pending=false}
    private func changePointTime(_ value:Double){guard selectedTime != 0,selectedTime != 1 else{return};stopPreview();pointTime=MixPlan.clamp(value,0,1);pending=true}
    private func changePointValue(_ value:Double){stopPreview();pointValue=MixPlan.clamp(value,lane.bass ? -18:0,lane.bass ? 6:1);pending=true}
    private func commitPoint()->Bool{
        stopPreview()
        guard plan.setPoint(lane,time:pointTime,value:pointValue,old:selectedTime) else{error="Máximo 24 puntos por curva.";return false}
        selectedTime=pointTime;pending=false;error=nil;return true
    }
    private func applyPreset(_ name:String){
        stopPreview()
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
                setMark(outgoing,value)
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
    private func setMark(_ outgoing:Bool,_ value:Double){
        var next=plan
        if outgoing{next.outOffset=outDuration-next.duration*next.outRate-value}else{next.inOffset=value}
        accept(next)
    }
    private func shift(out:Bool,by:Double){setMark(out,out ? max(0,window.outStart+by):window.inOffset+by)}
    private func accept(_ proposed:MixPlan,strict:Bool=false){
        stopPreview()
        do{
            let candidate=try proposed.constrainedMarks(outDuration:outDuration,inDuration:inDuration,outgoingFloor:floor,followingStart:ceiling)
            if strict && (abs(candidate.outOffset-proposed.outOffset)>1e-5 || abs(candidate.inOffset-proposed.inOffset)>1e-5){throw MixPlan.ConstraintError.movesSourceMark}
            if candidate != plan{plan=candidate};if error != nil{error=nil}
        }
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func resize(_ value:Double){
        stopPreview()
        do{plan=try plan.resized(to:value,outDuration:outDuration,inDuration:inDuration,outgoingFloor:floor,followingStart:ceiling);error=nil}
        catch{self.error=error.localizedDescription}
        updateLabels()
    }
    private func updateLabels(){
        let out=MixPlan.label(window.outStart),incoming=signedLabel(window.inOffset)
        if outgoingMark != out{outgoingMark=out}
        if incomingMark != incoming{incomingMark=incoming}
    }
    private var valid:Bool{
        guard model.account?.id==context.accountID,let p=model.playlist(context.playlistID),p.mixEnabled else{return false}
        return zip(p.trackIDs,p.trackIDs.dropFirst()).contains{ $0.0==a.id && $0.1==b.id }
    }
    private func save(){
        guard valid else{error="La playlist o la cuenta cambió.";return}
        if outgoingMark != MixPlan.label(window.outStart) || incomingMark != signedLabel(window.inOffset) {
            applyMarks();guard error==nil else{return}
        }
        if pending && !commitPoint(){return}
        do{
            guard let playlist=model.playlist(context.playlistID),
                  let index=playlist.trackIDs.firstIndex(of:a.id),playlist.trackIDs.indices.contains(index+1),
                  playlist.trackIDs[index+1]==b.id else{error="La playlist cambió.";return}
            let ids=playlist.trackIDs,mix=model.mixIndex(playlist)
            guard (mix.storedPlan(key:context.pairKey) ?? MixPlan())==basePlan else{error="La transición cambió en otro dispositivo. Cierra y abre antes de guardar.";return}
            var currentFloor=floor,currentCeiling=ceiling
            if index>0,let previous=model.track(ids[index-1]){
                let p=mix.plan(previous.id,a.id);currentFloor=p.incomingFloor(p.window(outDuration:previous.duration,inDuration:outDuration))
            }else if index==0{currentFloor=0}
            if index+2<ids.count,let following=model.track(ids[index+2]){
                currentCeiling=mix.plan(b.id,following.id).window(outDuration:inDuration,inDuration:following.duration).outStart
            }else if index+2>=ids.count{currentCeiling = .infinity}
            let final=try plan.constrained(outDuration:outDuration,inDuration:inDuration,outgoingFloor:currentFloor,followingStart:currentCeiling)
            saving=true;stopPreview()
            model.edit(LibraryOperation(.mixPair,target:context.playlistID,text:context.pairKey,mixPlan:final)){ok in
                saving=false
                if ok{dismiss()}else{error="No se pudo guardar la mezcla localmente. Inténtalo otra vez."}
            }
        }catch{self.error=error.localizedDescription}
    }
}

/// Fixed visual guide, independent of every audio file and playback position.
private enum IllustrativeMixWave {
    static let bars:[CGFloat]=(0..<96).map{i in
        let x=Double(i)
        return CGFloat(0.11+0.77*abs(sin(x*0.79)*cos(x*0.31)+0.22*sin(x*0.15))/1.22)
    }
}
