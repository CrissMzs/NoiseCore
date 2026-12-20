import SwiftUI
import NoiseCore

@MainActor
struct ConnectionsView:View{
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    @State private var tree:ConnectionTree?
    @State private var universe=false
    @State private var loading=false
    @State private var selected:ConnectionTree.Node?
    @State private var zoom:CGFloat=1
    @State private var pan:CGSize = .zero
    @GestureState private var drag:CGSize = .zero
    @GestureState private var magnification:CGFloat=1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var scale:CGFloat{min(4,max(0.35,zoom*magnification))}
    var body:some View{
        ZStack{
            space
            GeometryReader{g in
                if let tree{
                    let points=positions(tree,size:g.size)
                    ZStack{
                        Canvas{context,_ in
                            for node in tree.nodes{
                                guard let a=points[node.parent],let b=points[node.id]else{continue}
                                var line=Path();line.move(to:a)
                                let mid=CGPoint(x:(a.x+b.x)/2+(b.y-a.y)*0.10,y:(a.y+b.y)/2-(b.x-a.x)*0.10)
                                line.addQuadCurve(to:b,control:mid)
                                context.stroke(line,with:.color(.white.opacity(node.level==1 ? 0.28:0.13)),lineWidth:node.level==1 ? 1.3:0.7)
                            }
                        }.allowsHitTesting(false)
                        if let center=points[tree.rootID]{
                            planet(track:tree.root,label:tree.root.artist,size:90,root:true,level:0)
                                .position(center).accessibilityLabel("Artista actual: "+tree.root.artist)
                        }
                        ForEach(tree.nodes){node in
                            if let point=points[node.id]{
                                Button{selected=node}label:{
                                    planet(track:node.connection.track,label:node.connection.label,size:node.level==1 ? 59:node.level==2 ? 43:32,root:false,level:node.level)
                                }.buttonStyle(.plain).position(point)
                                    .accessibilityLabel(node.connection.label)
                            }
                        }
                    }.frame(width:g.size.width,height:g.size.height)
                        .scaleEffect(scale).offset(x:pan.width+drag.width,y:pan.height+drag.height)
                }
            }.clipped().allowsHitTesting(!loading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:5).updating($drag){value,state,_ in state=value.translation}.onEnded{value in pan.width+=value.translation.width;pan.height+=value.translation.height;selected=nil})
                .simultaneousGesture(MagnifyGesture().updating($magnification){value,state,_ in state=value.magnification}.onEnded{value in zoom=min(4,max(0.35,zoom*value.magnification))})
            VStack{
                HStack{
                    VStack(alignment:.leading,spacing:3){
                        Text(universe ? "Nøise Universe":"Nøise Connections").font(.title2.bold())
                        if let song=player.track{Text(song.artistLabel).font(.callout).foregroundStyle(.white.opacity(0.65))}
                    }
                    Spacer()
                    Toggle("Universe",isOn:$universe).toggleStyle(.switch).controlSize(.small)
                    IconButton(symbol:"minus.magnifyingglass",label:"Alejar",color:.white){zoom=max(0.35,zoom/1.2)}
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
            .task(id:(player.track?.id ?? "")+"|"+String(universe)){
                selected=nil
                guard let track=player.track else{tree=nil;loading=false;return}
                loading=true
                let next=await model.connectionTree(anchor:track,universe:universe)
                guard !Task.isCancelled else{return}
                withAnimation(reduceMotion ? nil:.easeInOut(duration:0.35)){tree=next;loading=false}
            }
    }
    private var space:some View{
        ZStack{
            LinearGradient(colors:[Color(red:0.025,green:0.04,blue:0.10),.black,Color(red:0.07,green:0.025,blue:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)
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
        var result=[tree.rootID:center]
        for level in 1...3{
            let ring=tree.nodes.filter{$0.level==level}
            for (index,node) in ring.enumerated(){
                let angle=2*Double.pi*Double(index)/Double(max(1,ring.count))-Double.pi/2+(level==2 ? 0.2:0)
                let distance=radius*(level==1 ? 0.64:level==2 ? 1.05:1.53)
                result[node.id]=CGPoint(x:center.x+CGFloat(cos(angle))*distance,y:center.y+CGFloat(sin(angle))*distance)
            }
        };return result
    }
    private func planet(track:Track,label:String,size:CGFloat,root:Bool,level:Int)->some View{
        VStack(spacing:4){
            ZStack{
                if root{
                    Circle().stroke(.cyan.opacity(0.23),lineWidth:2).frame(width:size+17,height:size+17)
                    Circle().stroke(.white.opacity(0.13),lineWidth:1).frame(width:size+29,height:size+29)
                }
                ArtistPortrait(model:model,name:label,fallback:track,radius:size/2).frame(width:size,height:size)
                    .clipShape(Circle()).overlay(Circle().stroke(.white.opacity(0.18),lineWidth:1))
                    .shadow(color:root ? .cyan.opacity(0.35):.white.opacity(0.14),radius:root ? 17:7)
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
                Button{model.navigate(.artist(node.connection.track.artist.folded));selected=nil}label:{Label("Ver artista",systemImage:"person.crop.circle")}.buttonStyle(.bordered)
                Spacer()
                Button{let song=node.connection.track;selected=nil;model.play(song,in:[song])}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).tint(.indigo)
            }
        }.padding(13).frame(maxWidth:360).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).environment(\.colorScheme,.dark)
    }
}
