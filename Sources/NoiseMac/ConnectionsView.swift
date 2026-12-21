import SwiftUI
import NoiseCore

@MainActor
struct ConnectionsView:View{
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    @State private var tree:ConnectionTree?
    @State private var universe=false
    @State private var focus:Track?
    @State private var visibleLevel=0
    @AppStorage("noiseDisableMotion") private var disableMotion=false
    @AppStorage("noiseDisableWaves") private var disableWaves=false
    @AppStorage("connectionsMotion") private var motion=true
    @AppStorage("connectionsSpace") private var spacing=1.0
    private var animate:Bool{motion && !reduceMotion && !disableMotion}
    private var queryKey:String{
        let id=focus?.id ?? player.track?.id ?? ""
        return [id,String(universe),String(model.isOffline),model.graphVersion.uuidString].joined(separator:"|")
    }
    @State private var loading=false
    @State private var selected:ConnectionTree.Node?
    @State private var zoom:CGFloat=1
    @State private var pan:CGSize = .zero
    @GestureState private var drag:CGSize = .zero
    @GestureState private var magnification:CGFloat=1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var scale:CGFloat{min(4,max(0.08,zoom*magnification))}
    var body:some View{
        ZStack{
            space
            GeometryReader{g in
                if let tree{
                    let points=positions(tree,size:g.size)
                    ZStack{
                        Canvas{context,_ in
                            for node in tree.nodes where node.level<=visibleLevel{
                                guard let a=points[node.parent],let b=points[node.id]else{continue}
                                var line=Path();line.move(to:a)
                                let mid=CGPoint(x:(a.x+b.x)/2+(b.y-a.y)*0.10,y:(a.y+b.y)/2-(b.x-a.x)*0.10)
                                line.addQuadCurve(to:b,control:mid)
                                let opacity=[0.0,0.44,0.22,0.10][min(3,max(0,node.level))]
                                context.stroke(line,with:.color(Color(hex:0xc3d9fb).opacity(opacity)),lineWidth:node.level==1 ? 1.25:0.8)
                            }
                        }.allowsHitTesting(false)
                        if let center=points[tree.rootID]{
                            planet(track:tree.root,label:tree.root.artist,size:90,root:true,level:0)
                                .position(center).accessibilityLabel("Artista actual: "+tree.root.artist)
                        }
                        ForEach(tree.nodes){node in
                            if node.level<=visibleLevel,let point=points[node.id],isVisible(point,size:g.size){
                                Button{selected=node}label:{
                                    if scale < 0.48 && node.level>1 {
                                        Circle().fill(.cyan.opacity(0.65)).frame(width:18,height:18)
                                    }else{
                                        planet(track:node.connection.track,label:node.connection.label,size:node.level==1 ? 59:node.level==2 ? 43:32,root:false,level:node.level)
                                    }
                                }.buttonStyle(.plain)
                                    .position(point)
                                    .transition(.opacity.combined(with:.scale(scale:0.82)))
                                    .accessibilityLabel(node.connection.label)
                            }
                        }
                    }.frame(width:g.size.width,height:g.size.height)
                        .scaleEffect(scale).offset(x:pan.width+drag.width,y:pan.height+drag.height)
                }
            }.clipped().allowsHitTesting(!loading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:5).updating($drag){value,state,_ in state=value.translation}.onEnded{value in pan.width+=value.translation.width;pan.height+=value.translation.height;selected=nil})
                .simultaneousGesture(MagnifyGesture().updating($magnification){value,state,_ in state=value.magnification}.onEnded{value in zoom=min(4,max(0.08,zoom*value.magnification))})
            VStack{
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text(universe ? "Nøise Universe":"Nøise Connections").font(.title2.bold())
                        if let song=player.track{Text(song.artistLabel).font(.callout).foregroundStyle(.white.opacity(0.65))}
                    }
                    Spacer()
                    if focus != nil{Button("Volver a la canción"){focus=nil;selected=nil}}
                    Menu {
                        Toggle("Movimiento",isOn:$motion)
                        Button("Separar artistas"){spacing=min(2,spacing+0.15)}
                        Button("Acercar artistas"){spacing=max(0.75,spacing-0.15)}
                        Button("Restablecer"){spacing=1;zoom=1;pan = .zero}
                    }label:{Image(systemName:"slider.horizontal.3")}.menuStyle(.borderlessButton).fixedSize().help("Ajustar mapa")
                    Toggle("Universe",isOn:$universe).toggleStyle(.switch).controlSize(.small)
                    IconButton(symbol:"minus.magnifyingglass",label:"Alejar",color:.white){zoom=max(0.08,zoom/1.2)}
                    IconButton(symbol:"plus.magnifyingglass",label:"Acercar",color:.white){zoom=min(4,zoom*1.2)}
                    IconButton(symbol:"scope",label:"Centrar mapa",color:.white){zoom=1;pan = .zero;selected=nil}
                    IconButton(symbol:"xmark",label:"Cerrar Connections",color:.white){model.back()}
                }
                if loading{ProgressView().progressViewStyle(.linear).tint(.white).accessibilityLabel("Preparando conexiones")}
                Spacer()
                if let node=selected{details(node)}
                else if let tree,tree.nodes.isEmpty,!loading{
                    Text("No hay conexiones musicales comprobadas en tu catálogo.").font(.callout).foregroundStyle(.white.opacity(0.7)).padding()
                }else if player.track==nil{
                    Text("Reproduce una canción para explorar conexiones.").font(.callout).foregroundStyle(.white.opacity(0.7)).padding()
                }
            }.padding(16)
        }.foregroundStyle(.white).background(.black)
            .onAppear { player.useVisualMeter(animate && !disableWaves && !model.expandedPlayer) }
            .onDisappear { player.useVisualMeter(false) }
            .onChange(of:animate) { _,active in player.useVisualMeter(active && !disableWaves && !model.expandedPlayer) }
            .onChange(of:model.expandedPlayer) { _,expanded in player.useVisualMeter(animate && !disableWaves && !expanded) }
            .onChange(of:disableWaves) { _,value in player.useVisualMeter(animate && !value && !model.expandedPlayer) }
            .onChange(of:player.track?.id){_,_ in focus=nil}
            .onChange(of:model.isOffline){_,_ in focus=nil}
            .task(id:queryKey){
                selected=nil
                guard let track=focus ?? player.track else{tree=nil;loading=false;return}
                loading=true
                let next=await model.connectionTree(anchor:track,universe:universe)
                guard !Task.isCancelled else{return}
                let levels=universe ? 3:2
                tree=next;visibleLevel=animate ? 0:levels
                withAnimation(animate ? .easeInOut(duration:0.5):nil){
                    pan = .zero
                    let outer=next?.nodes.filter{$0.level==levels}.count ?? 0
                    zoom=universe ? max(0.08,min(1,13/CGFloat(max(1,outer)))):max(0.3,min(1,23/CGFloat(max(1,outer))))
                }
                if animate {
                    for level in 1...levels {
                        do{try await Task.sleep(for:.milliseconds(level==1 ? 220:360))}catch{return}
                        withAnimation(.easeOut(duration:0.55)){visibleLevel=level}
                    }
                }
                loading=false
            }
    }
    private var space:some View{
        ZStack{
            LinearGradient(colors:[Color(hex:0x09050e),.black,Color(hex:0x12081b)],startPoint:.topLeading,endPoint:.bottomTrailing)
            NebulaField()
            Canvas{context,size in
                for i in 0..<230{
                    let x=CGFloat((i*7919+367)%1009)/1009*size.width
                    let y=CGFloat((i*5471+59)%1021)/1021*size.height
                    let r:CGFloat = i%17==0 ? 2.2:0.9
                    context.fill(Path(ellipseIn:CGRect(x:x,y:y,width:r,height:r)),with:.color(.white.opacity(i%17==0 ? 0.55:0.23)))
                }
            }
        }.onTapGesture{selected=nil}
    }
    private func positions(_ tree:ConnectionTree,size:CGSize)->[String:CGPoint]{
        let center=CGPoint(x:size.width/2,y:size.height/2),radius=max(80,min(size.width,size.height)*0.37)
        let groups=Dictionary(grouping:tree.nodes,by:\.parent)
        let counts=Dictionary(grouping:tree.nodes,by:\.level).mapValues(\.count)
        var result=[tree.rootID:center]
        // Reserve a contiguous angular sector for each parent so descendants
        // stay beside their real branch rather than crossing unrelated artists.
        func layout(parent:String,start:Double,end:Double,level:Int){
            guard level<=3,let children=groups[parent],!children.isEmpty else{return}
            let sector=(end-start)/Double(children.count)
            let count=counts[level] ?? 0
            let base=radius*(level==1 ? 0.64:level==2 ? 1.31:2.18)
            let separation:CGFloat=level==1 ? 105:level==2 ? 74:51
            let distance=max(base,CGFloat(count)*separation/(2*CGFloat.pi))*CGFloat(spacing)
            for (index,node) in children.enumerated(){
                let left=start+Double(index)*sector,right=left+sector,angle=(left+right)/2
                result[node.id]=CGPoint(x:center.x+CGFloat(cos(angle))*distance,y:center.y+CGFloat(sin(angle))*distance)
                layout(parent:node.id,start:left,end:right,level:level+1)
            }
        }
        layout(parent:tree.rootID,start:-Double.pi/2,end:3*Double.pi/2,level:1)
        return result
    }
    private func isVisible(_ point:CGPoint,size:CGSize)->Bool {
        let center=CGPoint(x:size.width/2,y:size.height/2)
        let screen=CGPoint(x:center.x+(point.x-center.x)*scale+pan.width+drag.width,y:center.y+(point.y-center.y)*scale+pan.height+drag.height)
        return CGRect(origin:.zero,size:size).insetBy(dx:-125,dy:-125).contains(screen)
    }
    private func planet(track:Track,label:String,size:CGFloat,root:Bool,level:Int)->some View{
        VStack(spacing:4){
            ZStack{
                if root{
                    AudioOrbit(player:player,animate:animate && !disableWaves && !model.expandedPlayer)
                        .frame(width:size+40,height:size+40).allowsHitTesting(false)
                }
                ArtistPortrait(model:model,name:label,fallback:track,radius:size/2).frame(width:size,height:size)
                    .clipShape(Circle()).overlay(Circle().stroke(.white.opacity(0.18),lineWidth:1))
                    .shadow(color:root ? .cyan.opacity(0.35):.white.opacity(0.14),radius:root ? 17:7)
                    .opacity(root ? 1 : level==1 ? 0.90 : level==2 ? 0.50 : 0.20)
            }
            Text(label).font(.system(size:root ? 14:level==1 ? 11:9,weight:root ? .bold:.medium))
                .foregroundStyle(.white.opacity(level>=2 ? 0.65:0.95)).lineLimit(1).frame(maxWidth:root ? 150:100)
        }
    }
    private func details(_ node:ConnectionTree.Node)->some View{
        VStack(alignment:.leading,spacing:8){
            HStack{
                ArtistPortrait(model:model,name:node.connection.label,fallback:node.connection.track,radius:8).frame(width:46,height:46)
                VStack(alignment:.leading){Text(node.connection.label).font(.headline);Text(node.connection.track.title).font(.callout).foregroundStyle(.secondary)}
                Spacer()
                IconButton(symbol:"xmark",label:"Cerrar detalle",color:.white){selected=nil}
            }
            if node.connection.shared>0{Text("\(node.connection.shared) colaboraciones en el catálogo").font(.caption)}
            if !node.connection.genres.isEmpty{Text(node.connection.genres.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}
            HStack{
                Button("Explorar"){focus=node.connection.track;selected=nil}.buttonStyle(.bordered)
                Button{model.navigate(.artist(node.connection.track.artist.folded));selected=nil}label:{Label("Ver artista",systemImage:"person.crop.circle")}.buttonStyle(.bordered)
                Spacer()
                Button{let song=node.connection.track;selected=nil;model.play(song,in:[song])}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).tint(.indigo)
            }
        }.padding(13).frame(maxWidth:425).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).environment(\.colorScheme,.dark)
    }
}
