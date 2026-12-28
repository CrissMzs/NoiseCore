import SwiftUI
import Combine
import NoiseCore

@MainActor
struct WrappedEntry:View{
    let model:AppModel
    @Environment(\.noiseVisualsActive) private var visualsActive
    @State private var shown:WrappedSummary?
    @State private var current:WrappedSummary?
    @State private var weeks:[[WrappedSummary.Day?]]=[]
    @State private var revision=0
    @State private var loadedAccount:String?
    private var accountKey:String{model.account?.id ?? "local"}
    var body:some View{
        VStack(alignment:.leading,spacing:11){
            if loadedAccount==accountKey,let current{
                header(current)
                SectionTitle(title:"Mapa de actividad")
                HeatmapGrid(weeks:weeks,accent:model.color)
            }else{ProgressView("Calculando racha…")}
        }.padding(15).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
            .onReceive(model.$listening.dropFirst().throttle(for:.seconds(3),scheduler:RunLoop.main,latest:true)){_ in revision+=1}
            .onReceive(model.$account.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in revision+=1}
            .task(id:accountKey+"|"+String(revision)+"|"+String(visualsActive)){
                guard visualsActive else{return}
                let rows=model.listening.rows,account=accountKey
                let job=Task.detached(priority:.utility){(WrappedSummary(rows:rows),WrappedSummary.heatmapCalendar(rows:rows))}
                let result=await withTaskCancellationHandler(operation:{await job.value},onCancel:{job.cancel()})
                guard !Task.isCancelled,account==accountKey else{return}
                current=result.0;weeks=result.1;loadedAccount=account
            }
            .sheet(item:$shown){summary in
                WrappedStoryView(model:model,summary:summary,close:{shown=nil},capsule:{shown=nil;model.openCapsule(summary)})
            }
    }
    private func header(_ summary:WrappedSummary)->some View{
        let color:Color=summary.current>50 ? Color.purple:summary.current>=3 ? Color.orange:Color.secondary
        return HStack{
            Image(systemName:summary.current>=3 ? "flame.fill":"flame").foregroundStyle(color).font(.title2)
            Text("\(summary.current) días de racha este mes").font(.headline)
            Spacer()
            if summary.available{
                Button{model.flushListening();shown=summary}label:{Label("Ver Wrapped mensual",systemImage:"sparkles")}.buttonStyle(.borderedProminent).tint(model.color)
            }
        }
    }
}
private struct HeatmapGrid:View{
    let weeks:[[WrappedSummary.Day?]]
    let accent:Color
    var body:some View{
        HStack(spacing:4){
            ForEach(weeks.indices,id:\.self){i in
                VStack(spacing:4){
                    ForEach(weeks[i].indices,id:\.self){j in
                        cell(weeks[i][j])
                    }
                }.frame(maxWidth:CGFloat.infinity)
            }
        }
    }
    @ViewBuilder private func cell(_ day:WrappedSummary.Day?)->some View{
        if let day{
            let opacity=day.level==0 ? 0.07:Double(day.level)*0.23
            let minutes=String(Int(day.seconds/60))
            RoundedRectangle(cornerRadius:3).fill(accent.opacity(opacity)).frame(height:14)
                .help(day.id+" · "+minutes+" min")
                .accessibilityLabel(day.id+", "+minutes+" minutos")
        }else{Color.clear.frame(height:14).accessibilityHidden(true)}
    }
}
@MainActor
struct WrappedStoryView:View{
    @ObservedObject var model:AppModel
    let summary:WrappedSummary,close:()->Void,capsule:()->Void
    @State private var index=0
    @State private var elapsed=0.0
    @State private var paused=false
    @StateObject private var recap=RecapPlayback()
    @State private var retry=0
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View{
        VStack(spacing:18){
            HStack(spacing:4){
                ForEach(0..<WrappedSummary.durations.count,id:\.self){i in
                    GeometryReader{g in
                        Capsule().fill(.white.opacity(0.22))
                            .overlay(alignment:.leading){
                                Capsule().fill(.white.opacity(0.9)).frame(width:g.size.width*(i<index ? 1:i==index ? min(1,elapsed/WrappedSummary.durations[index]):0))
                            }
                    }.frame(height:4)
                }
            }
            HStack{
                Text(summary.monthLabel+" "+String(summary.monthKey.prefix(4))).font(.subheadline.weight(.semibold))
                Spacer()
                IconButton(symbol:recap.muted ? "speaker.slash.fill":"speaker.wave.2.fill",label:recap.muted ? "Activar audio":"Silenciar",color:.white){recap.toggleMute()}
                IconButton(symbol:paused ? "play.fill":"pause.fill",label:paused ? "Continuar historia":"Pausar historia",color:.white){paused.toggle()}
                IconButton(symbol:"xmark",label:"Cerrar Wrapped",color:.white,action:close).keyboardShortcut(.cancelAction)
            }
            if !recap.message.isEmpty{HStack{Text(recap.message).font(.caption);Button("Reintentar"){retry+=1}}}
            Group{
                if summary.songCount==0 && index<11{
                    VStack(spacing:10){NoiseMark().frame(width:100,height:80);Text("Aún no hay suficientes escuchas").font(.title2.bold());Text("Escucha música para descubrir tu resumen.").foregroundStyle(.white.opacity(0.7))}
                }else{story}
            }.frame(maxWidth:.infinity,maxHeight:.infinity).id(index).transition(reduceMotion ? .identity:.opacity.combined(with:.scale(scale:0.96)))
            HStack{
                IconButton(symbol:"chevron.left",label:"Historia anterior",color:.white){move(-1)}.disabled(index==0).keyboardShortcut(.leftArrow,modifiers:[])
                Spacer()
                Text("\(index+1) / 12").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                Spacer()
                IconButton(symbol:"chevron.right",label:"Historia siguiente",color:.white){if index==11{close()}else{move(1)}}.keyboardShortcut(.rightArrow,modifiers:[])
            }
        }.padding(24).frame(width:480,height:630)
            .background(LinearGradient(colors:[Color(hex:0x28213d),Color(hex:0x17131e),Color(hex:0x3f244f)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .foregroundStyle(.white).environment(\.colorScheme,.dark)
            .task(id:retry){
                recap.setPaused(paused || phase != .active)
                await recap.begin(model:model,summary:summary)
            }
            .onChange(of:paused || phase != .active){_,value in recap.setPaused(value)}
            .onDisappear{recap.stop()}
            .task(id:index){
                while !Task.isCancelled{
                    do{try await Task.sleep(for:.milliseconds(100))}catch{return}
                    if paused || phase != .active{continue}
                    elapsed=min(WrappedSummary.durations[index],elapsed+0.1)
                    if elapsed>=WrappedSummary.durations[index] && index<11{move(1);return}
                }
            }
    }
    private func move(_ step:Int){withAnimation(reduceMotion ? nil:.easeInOut(duration:0.24)){index=max(0,min(11,index+step));elapsed=0}}
    @ViewBuilder private var story:some View{
        switch index{
        case 0: if let rank=summary.topArtists.first{hero("Tu artista más escuchado",rank:rank,description:minutes(rank.seconds)+" minutos escuchados")}
        case 1: ranking("Tus artistas más escuchados",ranks:summary.topArtists)
        case 2: if let rank=summary.topSongs.first{hero("Tu canción del mes",rank:rank,description:"\(rank.plays) reproducciones · \(minutes(rank.seconds)) min")}
        case 3: ranking("Tus cinco canciones",ranks:summary.topSongs)
        case 4: metric("Tu día más musical",icon:"music.note",value:summary.bestDay?.id ?? "Sin datos",description:minutes(summary.bestDay?.seconds ?? 0)+" minutos escuchados")
        case 5: metric("Tu personalidad musical",icon:"sparkles",value:summary.personality.name,description:summary.personality.detail)
        case 6: metric("Tu racha musical del mes",icon:"flame.fill",value:"\(summary.longest) días",description:"Días consecutivos con música durante "+summary.monthLabel)
        case 7: if let rank=summary.loop{hero("En bucle",rank:rank,description:"\(rank.plays) reproducciones consecutivas")}else{metric("En bucle",icon:"repeat",value:"Por descubrir",description:"Aún no hay repeticiones consecutivas registradas.")}
        case 8: if let rank=summary.obsession{hero("Obsesión del mes",rank:rank,description:"\(rank.days) días distintos · \(rank.plays) reproducciones")}
        case 9: ranking("El sonido de "+summary.monthLabel,ranks:summary.topGenres,art:false)
        case 10:
            VStack(spacing:18){Text("Tu resumen de "+summary.monthLabel).font(.title.bold());HStack(spacing:12){SongArt(model:model,track:summary.topArtists.first.flatMap{model.track($0.trackID)}).frame(width:115,height:115);SongArt(model:model,track:summary.topSongs.first.flatMap{model.track($0.trackID)}).frame(width:115,height:115)}
                Text(minutes(summary.seconds)).font(.system(size:52,weight:.bold,design:.rounded));Text("minutos de música").foregroundStyle(.white.opacity(0.7));Text("\(summary.songCount) canciones · \(summary.artistCount) artistas")
            }
        default:
            VStack(spacing:16){CapsuleGraphic().frame(height:150);Text("Nøise Capsule").font(.system(size:38,weight:.bold));Text("Tu música. Tu momento.").foregroundStyle(.white.opacity(0.8));Text("\(summary.capsule.count) canciones que definieron tu mes.")
                Button("Ver playlist",action:capsule).buttonStyle(.borderedProminent).tint(.purple).disabled(summary.capsule.isEmpty)}
        }
    }
    private func minutes(_ value:Double)->String{String(Int(value/60).formatted())}
    private func hero(_ title:String,rank:WrappedSummary.Rank,description:String)->some View{
        VStack(spacing:15){Text(title).font(.headline).foregroundStyle(.white.opacity(0.75))
            SongArt(model:model,track:model.track(rank.trackID),radius:20).frame(width:230,height:230)
            Text(rank.name).font(.system(size:31,weight:.bold)).lineLimit(2).multilineTextAlignment(.center)
            if !rank.artist.isEmpty{Text(rank.artist).font(.callout).foregroundStyle(.white.opacity(0.65))}
            Text(description).font(.headline).multilineTextAlignment(.center)}
    }
    private func metric(_ title:String,icon:String,value:String,description:String)->some View{
        VStack(spacing:20){Text(title).font(.headline).foregroundStyle(.white.opacity(0.7));Image(systemName:icon).font(.system(size:96,weight:.thin)).foregroundStyle(.mint);Text(value).font(.system(size:38,weight:.bold)).multilineTextAlignment(.center);Text(description).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)}
    }
    private func ranking(_ title:String,ranks:[WrappedSummary.Rank],art:Bool=true)->some View{
        VStack(alignment:.leading,spacing:13){
            Text(title).font(.title.bold())
            if ranks.isEmpty{Text("Aún no hay datos").foregroundStyle(.white.opacity(0.6))}
            ForEach(Array(ranks.enumerated()),id:\.offset){n,rank in
                HStack(spacing:9){Text(String(n+1)).monospacedDigit().foregroundStyle(.white.opacity(0.55));if art{SongArt(model:model,track:model.track(rank.trackID),radius:6).frame(width:47,height:47)}
                    VStack(alignment:.leading){Text(rank.name).font(.headline).lineLimit(1);if !rank.artist.isEmpty{Text(rank.artist).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.6))}}
                    Spacer();Text(minutes(rank.seconds)+" min").font(.caption)
                }
            }
        }
    }
}
struct CapsuleGraphic:View{
    var body:some View{
        Canvas{context,size in
            let scale=min(size.width/320,size.height/124),origin=CGPoint(x:(size.width-320*scale)/2,y:(size.height-124*scale)/2)
            func point(_ x:CGFloat,_ y:CGFloat)->CGPoint{CGPoint(x:origin.x+x*scale,y:origin.y+y*scale)}
            for i in 0..<38{
                let h=8+abs(sin(Double(i)*1.7)*cos(Double(i)*0.23))*39,x=CGFloat(8+i*4)
                var path=Path();path.move(to:point(x,62-h/2));path.addLine(to:point(x,62+h/2));context.stroke(path,with:.color(.purple.opacity(0.35+Double(i)/70)),style:StrokeStyle(lineWidth:2.2*scale,lineCap:.round))
            }
            for r in [48.0,40,32,24,16]{let p=point(256-r,62-r);context.stroke(Path(ellipseIn:CGRect(x:p.x,y:p.y,width:r*2*scale,height:r*2*scale)),with:.color(.purple.opacity(0.8)),lineWidth:scale)}
            let p=point(249,55);context.fill(Path(ellipseIn:CGRect(x:p.x,y:p.y,width:14*scale,height:14*scale)),with:.color(.purple))
        }.accessibilityHidden(true)
    }
}
@MainActor
struct CapsuleView:View{
    @ObservedObject var model:AppModel
    let month:String
    var body:some View{
        if let summary=model.capsule,summary.monthKey==month{
            let tracks=summary.capsule.compactMap{model.track($0.id)}
            VStack(alignment:.leading,spacing:18){
                HStack(spacing:20){
                    VStack{Text(summary.monthLabel.uppercased()).font(.caption.weight(.semibold));CapsuleGraphic();Text("Nøise Capsule").font(.headline)}.padding(12).frame(width:165,height:165).foregroundStyle(.white).background(Color(hex:0x19171f),in:RoundedRectangle(cornerRadius:12))
                    VStack(alignment:.leading,spacing:9){
                        Text(summary.capsuleName).font(.largeTitle.bold());Text("\(tracks.count) canciones · Tu música. Tu momento.").foregroundStyle(.secondary)
                        HStack{
                            Button{if let song=tracks.first{model.play(song,in:tracks)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(tracks.isEmpty)
                            Button{model.saveCapsule(summary)}label:{Label("Guardar",systemImage:"plus")}.buttonStyle(.bordered)
                        }
                    }
                }
                TrackList(model:model,tracks:tracks)
            }
        }else{EmptyMessage(icon:"clock",title:"Cápsula no disponible",detail:"Abre tu Wrapped para volver a crearla.")}
    }
}
