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
                SongCreditTree(model:model,song:song,credits:credits ?? SongCredits(track:song))
            }.defaultScrollAnchor(.top)
            Text(status).font(.caption).foregroundStyle(.secondary)
        }.padding(18).frame(width:385,height:510)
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

/// Native port of the PWA's vertically connected credits tree. No invented
/// credits: every person is identified as catalogue data or verified Deezer.
@MainActor
private struct SongCreditTree:View {
    @ObservedObject var model:AppModel
    let song:Track
    let credits:SongCredits
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @State private var revealed=0
    private var motion:Bool{!reduceMotion && !disableMotion}
    private var known:SongCredits{SongCredits(track:song)}
    var body:some View {
        VStack(spacing:0) {
            VStack(spacing:7) {
                SongArt(model:model,track:song,radius:27).frame(width:54,height:54)
                    .overlay(Circle().strokeBorder(model.color.opacity(0.8),lineWidth:1))
                    .shadow(color:model.color.opacity(0.30),radius:9)
                Text(song.title).font(.headline).multilineTextAlignment(.center).lineLimit(2)
            }.padding(.bottom,8)
            ForEach(Array(CreditRole.allCases.enumerated()),id:\.offset){index,role in
                creditLevel(role:role,index:index)
                    .opacity(revealed>index || !motion ? 1:0)
                    .scaleEffect(revealed>index || !motion ? 1:0.93,anchor:.top)
            }
        }.padding(.horizontal,4).padding(.vertical,12).frame(maxWidth:.infinity)
        .task(id:song.id+"|"+String(credits.hashValue)+"|"+String(motion)) {
            revealed=motion ? 0:CreditRole.allCases.count
            guard motion else{return}
            for i in 1...CreditRole.allCases.count {
                do{try await Task.sleep(for:.milliseconds(i==1 ? 80:170))}catch{return}
                withAnimation(.spring(response:0.46,dampingFraction:0.85)){revealed=i}
            }
        }
    }
    private func creditLevel(role:CreditRole,index:Int)->some View {
        let names=credits[role]
        return VStack(spacing:6) {
            Rectangle().fill(model.color.opacity(0.47)).frame(width:1,height:16)
            Text(role.title).font(.callout.bold()).foregroundStyle(model.color)
            if names.isEmpty {
                Rectangle().fill(model.color.opacity(0.32)).frame(width:1,height:13)
                Text("Sin créditos disponibles").font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
            }else{
                ForEach(Array(stride(from:0,to:names.count,by:3)),id:\.self){start in
                    let row=Array(names[start..<min(start+3,names.count)])
                    VStack(spacing:0){
                        Canvas{context,size in
                            let trunk=CGPoint(x:size.width/2,y:0)
                            for column in row.indices {
                                let end=CGPoint(x:size.width*(CGFloat(column)+0.5)/CGFloat(row.count),y:size.height)
                                var line=Path();line.move(to:trunk);line.addQuadCurve(to:end,control:CGPoint(x:end.x,y:size.height*0.38))
                                context.stroke(line,with:.color(model.color.opacity(0.55)),lineWidth:1)
                            }
                        }.frame(height:24).accessibilityHidden(true)
                        HStack(alignment:.top,spacing:5){
                            ForEach(Array(row.enumerated()),id:\.offset){_,person in
                                personNode(person,role:role)
                            }
                        }.frame(maxWidth:.infinity)
                    }
                }
            }
        }.padding(.bottom,10)
    }
    private func personNode(_ name:String,role:CreditRole)->some View {
        let initials=name.split(separator:" ").prefix(2).compactMap(\.first).map{String($0).uppercased()}.joined()
        let fromCatalog=known[role].contains{$0.folded==name.folded}
        return VStack(spacing:4) {
            ZStack{
                Circle().fill(model.color.opacity(0.12));Circle().strokeBorder(model.color.opacity(0.46),lineWidth:1)
                Text(initials).font(.system(size:14,weight:.semibold)).foregroundStyle(model.color)
            }.frame(width:44,height:44).shadow(color:model.color.opacity(0.19),radius:6)
            Text(name).font(.system(size:11,weight:.medium)).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            Text(fromCatalog ? "Catálogo":"Deezer").font(.system(size:9)).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.top)
    }
}
