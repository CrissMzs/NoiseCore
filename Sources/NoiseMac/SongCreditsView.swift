import SwiftUI
import NoiseCore

@MainActor
struct SongCreditsView:View {
    @ObservedObject var model:AppModel
    let song:Track
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var credits:SongCredits?
    @State private var revision=0
    @State private var status=""
    @State private var busy=false
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                NoiseMark().frame(width:28,height:26).foregroundStyle(model.color)
                Text("Song DNA").font(.title2.bold())
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else if !model.isOffline && !song.isLocal {
                    Button { revision+=1 } label: { Image(systemName:"arrow.clockwise") }.accessibilityLabel("Actualizar créditos")
                }
            }
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    HStack {
                        SongArt(model:model,track:song,radius:10).frame(width:48,height:48)
                        Text(song.title).font(.headline).lineLimit(2)
                    }
                    ForEach(CreditRole.allCases,id:\.self) { role in
                        let names=(credits ?? SongCredits(track:song))[role]
                        HStack(alignment:.top,spacing:12) {
                            Rectangle().fill(model.color.opacity(0.35)).frame(width:1)
                            VStack(alignment:.leading,spacing:4) {
                                Label(role.title,systemImage:"circle.fill").font(.callout.bold()).foregroundStyle(model.color)
                                Text(names.isEmpty ? "Sin créditos disponibles" : names.joined(separator:" · ")).font(.callout).textSelection(.enabled)
                            }.padding(.vertical,11)
                        }.padding(.leading,23)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(status).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width:345,height:410)
        .task(id:SongCredits.cacheKey(song)+String(revision)+String(model.isOffline)) {
            let key=SongCredits.cacheKey(song),store=model.store
            busy=false
            credits=try? store.read(SongCredits.self,name:key)
            status=credits==nil ? "Metadatos locales" : "Deezer · Guardado en este Mac"
            guard !song.isLocal,!model.isOffline,let client=model.socialClient,credits==nil || revision>0 else { return }
            busy=true
            do {
                let data=try await client.songCredits(song)
                try Task.checkCancellation()
                guard store.root==model.store.root else { return }
                try store.write(data,name:key)
                withAnimation(reduce ? nil : .easeInOut(duration:0.3)) { credits=data }
                status="Deezer · Guardado en este Mac"
            } catch { if !Task.isCancelled { status="No se pudieron verificar los créditos en Deezer." } }
            if !Task.isCancelled { busy=false }
        }
    }
}
