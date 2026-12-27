#if canImport(SwiftUI)
import SwiftUI

/// A responsive, native 20-page annual recap; parent supplies cached artwork and library action.
public struct AnnualStoryDeck<Artwork:View>:View{
    public let summary:AnnualWrapped
    private let artwork:(String)->Artwork
    private let close:()->Void
    private let capsule:()->Void
    @State private var index=0
    @State private var elapsed=0.0
    @State private var paused=false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    public init(summary:AnnualWrapped,@ViewBuilder artwork:@escaping (String)->Artwork,close:@escaping ()->Void,capsule:@escaping ()->Void){
        self.summary=summary;self.artwork=artwork;self.close=close;self.capsule=capsule
    }
    private var recap:WrappedSummary{summary.recap}
    public var body:some View{
        VStack(spacing:12){
            HStack(spacing:3){
                ForEach(AnnualWrapped.durations.indices,id:\.self){i in
                    GeometryReader{g in Capsule().fill(.white.opacity(0.2)).overlay(alignment:.leading){Capsule().fill(.white).frame(width:g.size.width*CGFloat(i<index ? 1:i==index ? min(1,elapsed/AnnualWrapped.durations[index]):0))}}.frame(height:3)
                }
            }
            HStack{Text("NØISE / WRAPPED ANUAL").font(.caption.bold()).tracking(1.4);Spacer();Button{paused.toggle()}label:{Image(systemName:paused ? "play.fill":"pause.fill")}.accessibilityLabel(paused ? "Continuar":"Pausar");Button(action:close){Image(systemName:"xmark")}.accessibilityLabel("Cerrar")}
            ScrollView{page.frame(maxWidth:500).padding(.vertical,24).frame(maxWidth:.infinity)}.id(index).transition(.opacity)
            HStack{Button{move(-1)}label:{Image(systemName:"chevron.left").frame(width:44,height:44)}.disabled(index==0);Spacer();Text("\(index+1) / 20").monospacedDigit().font(.caption);Spacer();Button{if index==19{close()}else{move(1)}}label:{Image(systemName:"chevron.right").frame(width:44,height:44)}}
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity)
            .foregroundStyle(.white).tint(.white)
            .background(LinearGradient(colors:[Color(red:0.08,green:0.05,blue:0.18),Color(red:0.16,green:0.09,blue:0.28),.black],startPoint:.topLeading,endPoint:.bottomTrailing).ignoresSafeArea())
            .task(id:index){while !Task.isCancelled{
                do{try await Task.sleep(for:.milliseconds(100))}catch{return}
                if !paused && phase == .active{elapsed=min(AnnualWrapped.durations[index],elapsed+0.1);if elapsed>=AnnualWrapped.durations[index] && index<19{move(1);return}}
            }}
    }
    private func move(_ delta:Int){withAnimation(reduced ? nil:.easeInOut(duration:0.24)){index=min(19,max(0,index+delta));elapsed=0}}
    private func metric(_ title:String,_ value:String,_ subtitle:String,_ symbol:String)->some View{
        VStack(spacing:18){Text(title).font(.headline).foregroundStyle(.white.opacity(0.7));ZStack{ForEach(0..<4){ring in Circle().stroke(.purple.opacity(0.6-Double(ring)*0.10),lineWidth:2).frame(width:CGFloat(100+ring*25))};Image(systemName:symbol).font(.system(size:54,weight:.light))}.frame(height:190);Text(value).font(.system(size:42,weight:.heavy)).minimumScaleFactor(0.4).multilineTextAlignment(.center);Text(subtitle).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.72))}
    }
    private func picture(_ title:String,_ rank:WrappedSummary.Rank?,_ subtitle:String)->some View{
        VStack(spacing:16){Text(title).font(.headline);if let rank{artwork(rank.trackID).aspectRatio(1,contentMode:.fit).frame(maxWidth:210).clipShape(RoundedRectangle(cornerRadius:18));Text(rank.name).font(.largeTitle.bold()).multilineTextAlignment(.center);Text(subtitle).foregroundStyle(.white.opacity(0.7))}else{Text("Sin datos").font(.title)}}
    }
    private func ranking(_ title:String,_ ranks:[WrappedSummary.Rank],arts:Bool=true)->some View{
        VStack(alignment:.leading,spacing:14){Text(title).font(.largeTitle.bold());ForEach(Array(ranks.enumerated()),id:\.offset){i,r in HStack{Text(String(i+1)).monospacedDigit();if arts{artwork(r.trackID).frame(width:45,height:45).clipShape(RoundedRectangle(cornerRadius:8))};Text(r.name).lineLimit(2);Spacer();Text("\(Int(r.seconds/60)) min").font(.caption)}}}
    }
    private func bars(discovery:Bool)->some View{
        let maxValue=max(1,summary.months.map{discovery ? Double($0.newSongs):$0.seconds}.max() ?? 1)
        return VStack(alignment:.leading,spacing:10){Text(discovery ? "Primeras escuchas":"Mes a mes").font(.largeTitle.bold());ForEach(summary.months){m in HStack{Text(m.name).font(.caption).frame(width:32);GeometryReader{g in Capsule().fill(.white.opacity(0.1)).overlay(alignment:.leading){Capsule().fill(.purple.gradient).frame(width:g.size.width*CGFloat((discovery ? Double(m.newSongs):m.seconds)/maxValue))}}.frame(height:11);Text(discovery ? String(m.newSongs):String(Int(m.seconds/60))).font(.caption.monospacedDigit()).frame(width:50,alignment:.trailing)}}}
    }
    @ViewBuilder private var page:some View{
        if index==0{metric("Un año. Tu universo.",String(summary.window.year),summary.window.start+" — "+summary.window.through+(summary.window.preview ? " · Vista previa":""),"sparkles")}
        else if recap.seconds<=0{metric("Tu año","Sin escuchas","No se inventan datos que no se registraron.","music.note")}
        else{switch index{
        case 1:metric("El tiempo que fue tuyo","\(Int(recap.seconds/60)) min","\(recap.plays) reproducciones","hourglass")
        case 2:VStack(spacing:16){Text("Cada día cuenta").font(.headline);Text("\(summary.activeDays.count) días").font(.largeTitle.bold());LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:21),spacing:3){ForEach(0..<366,id:\.self){i in let start=AnnualWindow.calendar.date(from:DateComponents(year:summary.window.year-1,month:12,day:1)) ?? Date();let day=AnnualWindow.calendar.date(byAdding:.day,value:i,to:start) ?? start;let key=ListeningDay.key(day,calendar:AnnualWindow.calendar);if key<=summary.window.end{RoundedRectangle(cornerRadius:2).fill(summary.activeDays.contains(key) ? .purple:.white.opacity(0.12)).aspectRatio(1,contentMode:.fit).accessibilityLabel(key)}}};Text("\(Int(summary.average/60)) minutos por día activo").font(.caption)}
        case 3:bars(discovery:false)
        case 4:metric("El mes más musical",summary.bestMonth?.name ?? "Sin datos","\(Int((summary.bestMonth?.seconds ?? 0)/60)) minutos","calendar")
        case 5:picture("Tu artista del año",recap.topArtists.first,"\(Int((recap.topArtists.first?.seconds ?? 0)/60)) minutos")
        case 6:ranking("Tus 5 artistas",recap.topArtists)
        case 7:VStack(alignment:.leading,spacing:10){Text("Tus distintas eras").font(.largeTitle.bold());ForEach(summary.months){m in HStack{Text(m.name).foregroundStyle(.secondary);Spacer();Text(m.leader.isEmpty ? "—":m.leader).lineLimit(2)}}}
        case 8:picture("La canción del año",recap.topSongs.first,"\(recap.topSongs.first?.plays ?? 0) reproducciones")
        case 9:ranking("Tus 5 canciones",recap.topSongs)
        case 10:metric("Tu universo sonoro","\(recap.songCount) canciones","\(recap.artistCount) artistas · \(recap.plays) reproducciones","globe.americas")
        case 11:ranking("El sonido que te acompañó",recap.topGenres,arts:false)
        case 12:bars(discovery:true)
        case 13:metric("Tu día más musical",recap.bestDay?.id ?? "—","\(Int((recap.bestDay?.seconds ?? 0)/60)) minutos","sun.max")
        case 14:metric("Música sin interrupción","\(recap.longest) días","Tu racha más larga","flame")
        case 15:picture("Tu obsesión del año",recap.obsession,"\(recap.obsession?.days ?? 0) días distintos")
        case 16:metric("Música donde sea","\(summary.offlineShare)% local","\(Int(summary.local/60)) minutos desde archivos locales","arrow.down.circle")
        case 17:metric("Tu identidad musical",recap.personality.name,recap.personality.detail.replacingOccurrences(of:"mes",with:"año"),"sparkle")
        case 18:VStack(spacing:18){Text("Tu año, en una imagen").font(.title.bold());HStack{if let a=recap.topArtists.first{VStack{artwork(a.trackID).aspectRatio(1,contentMode:.fit);Text(a.name).lineLimit(2)}};if let s=recap.topSongs.first{VStack{artwork(s.trackID).aspectRatio(1,contentMode:.fit);Text(s.name).lineLimit(2)}}};Text("\(Int(recap.seconds/60)) minutos").font(.largeTitle.bold());Text("\(summary.activeDays.count) días")}
        default:VStack(spacing:18){metric("NØISE CAPSULE",String(summary.window.year),"\(recap.capsule.count) canciones que definieron tu ciclo","waveform");Button("Ver playlist",action:capsule).buttonStyle(.borderedProminent).disabled(recap.capsule.isEmpty)}
        }}
    }
}
#endif
