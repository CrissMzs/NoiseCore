import SwiftUI
import Combine
import NoiseCore

// A single worker owns each calculation, even while the journal receives
// fresh playback ticks. New input replaces only the pending snapshot, not
// the calculation already in flight.
@MainActor
final class ListeningStatsPresentation:ObservableObject {
    struct Snapshot:Sendable {
        let account:String
        let summaries:[ListeningSummary.Period:ListeningSummary]
        let wrapped:WrappedSummary
        let weeks:[[WrappedSummary.Day?]]

        nonisolated init(account:String,rows:[ListeningStat],now:Date=Date()){
            self.account=account
            var summaries:[ListeningSummary.Period:ListeningSummary]=[:]
            for period in ListeningSummary.Period.allCases{
                summaries[period]=ListeningSummary(rows:rows,period:period,now:now)
            }
            self.summaries=summaries
            wrapped=WrappedSummary(rows:rows,now:now)
            weeks=WrappedSummary.heatmapCalendar(rows:rows,now:now)
        }
    }
    @Published private(set) var snapshot:Snapshot?
    private var account:String?
    private var pending:(account:String,rows:[ListeningStat])?
    private var worker:Task<Void,Never>?
    private var generation=0

    func request(account:String,rows:[ListeningStat]){
        if self.account != account{
            self.account=account
            generation &+= 1
            snapshot=nil
        }
        pending=(account,rows)
        start()
    }
    func stop(){
        account=nil;pending=nil;generation &+= 1
        snapshot=nil
        // Let an existing calculation finish; never create a second worker
        // just because SwiftUI temporarily remounts this view.
    }
    private func start(){
        guard worker==nil,let input=pending else{return}
        pending=nil
        let token=generation
        worker=Task.detached(priority:.utility){[weak self] in
            let result=Snapshot(account:input.account,rows:input.rows)
            await self?.complete(result,generation:token)
        }
    }
    private func complete(_ result:Snapshot,generation token:Int){
        worker=nil
        if generation==token,account==result.account{snapshot=result}
        start()
    }
}

@MainActor
struct ListeningStatsView:View {
    let model:AppModel
    @StateObject private var presentation=ListeningStatsPresentation()
    @State private var visible=false
    @State private var displayRevision=0
    @State private var period:ListeningSummary.Period = .week
    @State private var tab="Actividad"
    private var accountKey:String{model.account?.id ?? "local"}
    private func requestCurrent(){
        guard visible else{return}
        presentation.request(account:accountKey,rows:model.listening.rows)
    }
    var body:some View {
        let _=displayRevision
        VStack(alignment:.leading,spacing:20){
            HStack{
                VStack(alignment:.leading,spacing:4){Text("Estadísticas").font(.system(size:31,weight:.bold));Text(model.statsStatus).font(.caption).foregroundStyle(.secondary)}
                Spacer();IconButton(symbol:"arrow.clockwise",label:"Sincronizar estadísticas"){model.flushListening();model.syncStats()}
            }
            Picker("Periodo",selection:$period){ForEach(ListeningSummary.Period.allCases){Text($0.label).tag($0)}}.pickerStyle(.segmented)
            Picker("Estadísticas",selection:$tab){ForEach(["Actividad","Artistas","Canciones","Géneros"],id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented)
            if let snapshot=presentation.snapshot,snapshot.account==accountKey,let data=snapshot.summaries[period]{
            if tab=="Actividad"{
                WrappedEntry(model:model,summary:snapshot.wrapped,weeks:snapshot.weeks)
                LazyVGrid(columns:[GridItem(.adaptive(minimum:160))],spacing:10){
                    metric("Tiempo escuchado",value:time(data.seconds),icon:"clock")
                    metric("Reproducciones",value:String(data.plays),icon:"play.fill")
                    metric("Artistas",value:String(data.artists),icon:"person.2")
                    metric("Sin conexión",value:"\(data.offline)%",icon:"arrow.down.circle")
                }
                VStack(alignment:.leading,spacing:10){
                    SectionTitle(title:"Actividad diaria")
                    let peak=max(1,data.daily.map(\.seconds).max() ?? 1)
                    HStack(alignment:.bottom,spacing:4){
                        ForEach(data.daily){day in
                            VStack(spacing:5){
                                Capsule().fill(model.color.opacity(day.seconds>0 ? 0.85:0.10)).frame(height:max(3,110*day.seconds/peak))
                                Text(String(day.id.suffix(2))).font(.system(size:9,design:.monospaced)).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity).help(day.id+" · "+time(day.seconds))
                        }
                    }.frame(height:140,alignment:.bottom)
                }.padding(16).background(.secondary.opacity(0.06),in:RoundedRectangle(cornerRadius:15))
                ranks(data.topSongs,title:"En bucle",song:true)
            }else if tab=="Artistas"{ranks(data.topArtists,title:"Artistas más escuchados")}
            else if tab=="Canciones"{ranks(data.topSongs,title:"Canciones más escuchadas",song:true)}
            else{ranks(data.topGenres,title:"Géneros más escuchados")}
            }else{ProgressView("Calculando estadísticas…").frame(maxWidth:.infinity,minHeight:150)}
        }
            .onAppear{visible=true;presentation.request(account:accountKey,rows:model.listening.rows);model.syncStats()}
            .onDisappear{visible=false;presentation.stop()}
            .onReceive(model.$listening.dropFirst().throttle(for:.seconds(3),scheduler:RunLoop.main,latest:true)){_ in requestCurrent()}
            .onReceive(model.$account.map{$0?.id}.removeDuplicates().receive(on:RunLoop.main)){_ in requestCurrent()}
            .onReceive(model.$statsStatus.removeDuplicates().receive(on:RunLoop.main)){_ in displayRevision+=1}
            .onReceive(model.artworkChanges){_ in displayRevision+=1}
    }

    private func metric(_ label:String,value:String,icon:String)->some View {
        VStack(alignment:.leading,spacing:9){
            Image(systemName:icon).font(.title3).foregroundStyle(model.color)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background(.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:14))
    }
    private func ranks(_ rows:[ListeningSummary.Rank],title:String,song:Bool=false)->some View{
        VStack(alignment:.leading,spacing:10){
            SectionTitle(title:title)
            if rows.isEmpty{EmptyMessage(icon:"chart.bar",title:"Aún no hay actividad",detail:"Escucha música para comenzar tu resumen.")}
            ForEach(Array(rows.enumerated()),id:\.offset){index,row in
                HStack(spacing:10){
                    Text(String(index+1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width:22)
                    if song {SongArt(model:model,track:model.track(row.id),radius:7).frame(width:42,height:42)}
                    VStack(alignment:.leading,spacing:4){Text(row.name).font(.headline).lineLimit(1);if !row.subtitle.isEmpty{Text(row.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)}}
                    Spacer();Text(time(row.seconds)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    if song,let track=model.track(row.id){IconButton(symbol:"play.fill",label:"Reproducir"){model.play(track,in:[track])}}
                }.padding(7)
            }
        }
    }
    private func time(_ seconds:Double)->String{
        let n=Int(max(0,min(seconds,Double(Int32.max))))/60
        return n>=60 ? "\(n/60) h \(n%60) min":"\(n) min"
    }
}

@MainActor
struct SessionStrip:View {
    @ObservedObject var model:AppModel
    private var sessions:[ListeningSession]{model.sessions.visible()}
    var body:some View{
        if !sessions.isEmpty {
            VStack(alignment:.leading,spacing:10){
                SectionTitle(title:"Nøise Sessions")
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:12){
                        ForEach(Array(sessions.prefix(14))){session in
                            Button{model.navigate(.session(session.id))}label:{
                                VStack(alignment:.leading,spacing:9){
                                    HStack(spacing:3){
                                        ForEach(Array(session.trackIDs.prefix(3)),id:\.self){id in SongArt(model:model,track:model.track(id),radius:6).frame(width:35,height:35)}
                                    }
                                    Text(session.day).font(.headline)
                                    Text("\(Int(session.seconds/60)) min · \(session.trackIDs.count) canciones").font(.caption).foregroundStyle(.secondary)
                                }.padding(13).frame(width:170,alignment:.leading).background(model.color.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

@MainActor
struct ListeningSessionView:View {
    @ObservedObject var model:AppModel
    var id:String
    var body:some View{
        if let session=model.sessions.visible().first(where:{$0.id==id}){
            let tracks=session.trackIDs.compactMap{model.track($0)}
            VStack(alignment:.leading,spacing:16){
                Text("Nøise Session").font(.system(size:31,weight:.bold))
                Text(session.day+" · \(Int(session.seconds/60)) min").foregroundStyle(.secondary)
                Button{
                    if let first=tracks.first{model.play(first,in:tracks)}
                }label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(tracks.isEmpty)
                TrackList(model:model,tracks:tracks)
            }
        }else{EmptyMessage(icon:"moon.stars",title:"Sesión no disponible",detail:"Las sesiones del día están disponibles después de las 20:00.")}
    }
}
