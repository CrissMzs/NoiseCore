import SwiftUI
import Combine
import NoiseCore

@MainActor
struct MomentsLaunchCard:View{
    @ObservedObject var model:AppModel
    let player:NativePlayer
    @State private var active=false
    @State private var preview:MomentSelection?
    @State private var previewScope:URL?
    var body:some View{
        TimelineView(.periodic(from:Date(),by:60)){context in
            let period=MomentPeriod.at(context.date)
            let scope=model.store.root
            let ready=previewScope==scope && preview?.period==period && preview?.ready==true
            let key=scope.path+"|"+model.graphVersion.uuidString+"|"+String(model.isOffline)+"|"+String(model.downloadIDs.count)+"|"+String(Int(context.date.timeIntervalSince1970/60))
            Button{
                if player.momentsMode{model.navigate(.queue)}else{model.startMoment()}
            }label:{
                HStack(spacing:13){
                    Image(systemName:period == .night || period == .dawn ? "moon.stars.fill":"sun.max.fill").font(.system(size:29,weight:.light))
                    VStack(alignment:.leading,spacing:5){
                        Text("Nøise Moments").font(.headline)
                        Text(active || ready ? period.greeting:"Aprendiendo tus hábitos de escucha").font(.callout).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    if active || ready{Image(systemName:active ? "list.bullet":"play.circle.fill").font(.title2)}
                }.padding(16).foregroundStyle(.white).background{MomentBackdrop(minute:minute(context.date),date:context.date).clipShape(RoundedRectangle(cornerRadius:15))}
            }.buttonStyle(.plain).disabled(!active && !ready)
                .task(id:key){
                    if let result=await model.momentPreview(now:context.date),!Task.isCancelled,model.store.root==scope {
                        preview=result;previewScope=scope
                    }
                }
        }.onReceive(player.$momentsMode.removeDuplicates()){active=$0}
    }
    private func minute(_ date:Date)->Int{let c=Calendar.current.dateComponents([.hour,.minute],from:date);return (c.hour ?? 0)*60+(c.minute ?? 0)}
}

private extension Color {
    init(_ value:MomentRGB){self.init(red:value.red,green:value.green,blue:value.blue)}
}
struct MomentBackdrop:View {
    var minute:Int
    var date:Date=Date()
    private var sky:MomentAtmosphere{MomentAtmosphere(minute:minute,date:date)}
    var body:some View {
        let atmosphere=sky
        ZStack {
            LinearGradient(colors:[Color(atmosphere.top),Color(atmosphere.bottom)],startPoint:.top,endPoint:.bottom)
            Canvas { context,size in
                drawNight(context,size: size,sky:atmosphere)
                drawClouds(context,size:size,sky:atmosphere)
                drawHorizon(context,size:size,sky:atmosphere)
                drawCelestial(context,size:size,sky:atmosphere,sun:true)
                drawCelestial(context,size:size,sky:atmosphere,sun:false)
            }
            LinearGradient(colors:[.clear,.black.opacity(0.27)],startPoint:.center,endPoint:.bottom)
        }.clipped().accessibilityHidden(true)
    }
    private func drawNight(_ context:GraphicsContext,size:CGSize,sky:MomentAtmosphere){
        guard sky.stars>0.002 else{return}
        var night=context;night.opacity=sky.stars
        let dustCenter=CGPoint(x:size.width*0.47,y:size.height*0.42)
        let dustRadius=min(size.width,size.height)*0.6
        let dust=Path(ellipseIn:CGRect(x:dustCenter.x-dustRadius,y:dustCenter.y-dustRadius,width:2*dustRadius,height:2*dustRadius))
        night.fill(dust,with:.radialGradient(Gradient(colors:[Color(hex:0xa7a8e1).opacity(0.16),.clear]),center:dustCenter,startRadius:0,endRadius:dustRadius))
        for i in 0..<114 {
            let x=CGFloat((i*7919+109)%997)/997*size.width,y=CGFloat((i*5471+71)%991)/991*size.height
            let r:CGFloat=i%17==0 ? 1.75:0.65+CGFloat(i%4)*0.24
            night.fill(Path(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2)),with:.color(.white.opacity(i%17==0 ? 0.68:0.24)))
        }
        // Approximate J2000 RA and declination, as used by Nøise. Decorative
        // projections, not predictions of the sky visible from the user's Mac.
        constellation(night,size:size,name:"Orión",region:CGRect(x:0.045,y:0.27,width:0.16,height:0.18),stars:[(5.92,7.41),(5.42,6.35),(5.53,-0.30),(5.60,-1.20),(5.68,-1.94),(5.24,-8.20),(5.80,-9.67)],lines:[[0,1,2,3,4,0],[2,5,6,4],[2,3,4]])
        constellation(night,size:size,name:"Casiopea",region:CGRect(x:0.72,y:0.15,width:0.19,height:0.073),stars:[(0.15,59.15),(0.68,56.54),(0.95,60.72),(1.43,60.24),(1.91,63.67)],lines:[[0,1,2,3,4]])
        constellation(night,size:size,name:"Osa Mayor",region:CGRect(x:0.76,y:0.62,width:0.20,height:0.10),stars:[(11.06,61.75),(11.03,56.38),(11.90,53.69),(12.26,57.03),(12.90,55.96),(13.40,54.93),(13.79,49.31)],lines:[[0,1,2,3,0],[3,4,5,6]])
        constellation(night,size:size,name:"Cisne",region:CGRect(x:0.10,y:0.62,width:0.12,height:0.17),stars:[(20.69,45.28),(20.37,40.26),(19.51,27.96),(19.75,45.13),(20.77,33.97)],lines:[[0,1,2],[3,1,4]])
        galaxy(night,size:size,x:0.28,y:0.16,angle:-0.56,flatten:0.42,name:"M31 · Andrómeda")
        galaxy(night,size:size,x:0.92,y:0.39,angle:0.40,flatten:0.85,name:"M51 · Remolino")
    }
    private func constellation(_ context:GraphicsContext,size:CGSize,name:String,region:CGRect,stars:[(Double,Double)],lines:[[Int]]) {
        guard size.height>220,let lo=stars.map({$0.0}).min(),let hi=stars.map({$0.0}).max(),let top=stars.map({$0.1}).max(),let bottom=stars.map({$0.1}).min(),hi>lo,top>bottom else{return}
        let points=stars.map{star in CGPoint(x:size.width*(region.minX+region.width*(hi-star.0)/(hi-lo)),y:size.height*(region.minY+region.height*(top-star.1)/(top-bottom)))}
        for line in lines {
            var path=Path();for (i,idx) in line.enumerated(){if i==0{path.move(to:points[idx])}else{path.addLine(to:points[idx])}}
            context.stroke(path,with:.color(Color(hex:0xdce7ff).opacity(0.40)),lineWidth:0.65)
        }
        for (i,p) in points.enumerated(){let r:CGFloat=i==0 ? 1.7:1.15;context.fill(Path(ellipseIn:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r)),with:.color(.white.opacity(0.8)))}
        context.draw(Text(name).font(.system(size:9)).foregroundColor(.white.opacity(0.55)),at:CGPoint(x:region.midX*size.width,y:region.maxY*size.height+10))
    }
    private func galaxy(_ context:GraphicsContext,size:CGSize,x:Double,y:Double,angle:Double,flatten:Double,name:String){
        guard size.height>220 else{return}
        let center=CGPoint(x:size.width*x,y:size.height*y),radius=max(15,min(43,size.height*0.065))
        let glow=Path(ellipseIn:CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2))
        context.fill(glow,with:.radialGradient(Gradient(colors:[Color(hex:0xf6d5b7).opacity(0.36),Color(hex:0xa0a8e9).opacity(0.12),.clear]),center:center,startRadius:0,endRadius:radius))
        for arm in 0..<2{
            var path=Path()
            for i in 0...52 {
                let t=Double(i)*5.6/52,r=radius*(0.064+t*0.16),a=t+Double(arm)*Double.pi
                let px=cos(a)*r,py=sin(a)*r*flatten
                let p=CGPoint(x:center.x+px*cos(angle)-py*sin(angle),y:center.y+px*sin(angle)+py*cos(angle))
                if i==0{path.move(to:p)}else{path.addLine(to:p)}
            }
            context.stroke(path,with:.color(Color(hex:0xa0b9ee).opacity(0.17)),lineWidth:5)
            context.stroke(path,with:.color(Color(hex:0xe1d4ef).opacity(0.44)),lineWidth:1.15)
        }
        context.draw(Text(name).font(.system(size:8)).foregroundColor(.white.opacity(0.45)),at:CGPoint(x:center.x,y:center.y+radius+9))
    }
    private func drawClouds(_ context:GraphicsContext,size:CGSize,sky:MomentAtmosphere){
        let opacity=0.08+sky.day*0.35+sky.twilight*0.16
        for i in 0..<3{
            let x=Double(i%2)*size.width*0.54-size.width*0.08+Double(sky.minute-720)/1440*size.width*0.08
            let y=size.height*(0.28+Double(i)*0.17),w=size.width*0.58
            var cloud=Path();cloud.move(to:CGPoint(x:x,y:y))
            cloud.addQuadCurve(to:CGPoint(x:x+w*0.46,y:y-5),control:CGPoint(x:x+w*0.24,y:y-27))
            cloud.addQuadCurve(to:CGPoint(x:x+w,y:y-7),control:CGPoint(x:x+w*0.70,y:y+10))
            cloud.addQuadCurve(to:CGPoint(x:x,y:y),control:CGPoint(x:x+w*0.45,y:y+19));cloud.closeSubpath()
            context.fill(cloud,with:.linearGradient(Gradient(colors:[.clear,Color(sky.haze).opacity(opacity),.clear]),startPoint:CGPoint(x:x,y:y),endPoint:CGPoint(x:x+w,y:y)))
        }
        guard sky.day>0.15,size.height>150 else{return}
        for i in 0..<3{
            let x=size.width*(0.09+Double(i)*0.09)+Double(sky.minute-720)/1440*size.width*0.10,y=size.height*(0.34-Double(i%2)*0.04)
            var bird=Path();bird.move(to:CGPoint(x:x-9,y:y));bird.addQuadCurve(to:CGPoint(x:x,y:y),control:CGPoint(x:x-4,y:y-7));bird.addQuadCurve(to:CGPoint(x:x+10,y:y-1),control:CGPoint(x:x+5,y:y-8))
            context.stroke(bird,with:.color(Color(hex:0x24354b).opacity(sky.day*0.42)),style:StrokeStyle(lineWidth:1.2,lineCap:.round))
        }
    }
    private func drawHorizon(_ context:GraphicsContext,size:CGSize,sky:MomentAtmosphere) {
        for layer in 0..<3 {
            let y=size.height*(0.72+Double(layer)*0.075),w=size.width
            var path=Path();path.move(to:CGPoint(x:-20,y:y))
            path.addQuadCurve(to:CGPoint(x:w*0.35,y:y-7),control:CGPoint(x:w*0.18,y:y-size.height*0.12))
            path.addQuadCurve(to:CGPoint(x:w*0.68,y:y-15),control:CGPoint(x:w*0.52,y:y+size.height*0.045))
            path.addQuadCurve(to:CGPoint(x:w+20,y:y-26),control:CGPoint(x:w*0.9,y:y-size.height*0.13))
            path.addLine(to:CGPoint(x:w+20,y:size.height));path.addLine(to:CGPoint(x:-20,y:size.height));path.closeSubpath()
            context.fill(path,with:.linearGradient(Gradient(colors:[Color(hex:0x121827).opacity(0.25+Double(layer)*0.13),Color(sky.top).opacity(0.1)]),startPoint:CGPoint(x:0,y:y),endPoint:CGPoint(x:0,y:size.height)))
        }
    }
    private func drawCelestial(_ context:GraphicsContext,size:CGSize,sky:MomentAtmosphere,sun:Bool){
        let opacity=sun ? sky.sunOpacity:sky.moonOpacity
        guard opacity>0.001 else{return}
        var layer=context;layer.opacity=opacity
        let radius=max(8,min(23,size.height*0.044))
        let elevation=sun ? sky.elevation:-sky.elevation
        let center=CGPoint(x:max(radius+8,min(size.width-radius-8,(sun ? sky.sunX:sky.moonX)*size.width)),y:max(radius+7,size.height*0.095-elevation*5))
        let tint=sun ? Color(hex:0xfff4cb):Color(hex:0xc8d4ff),glow=radius*(sun ? 3.2:2.4)
        layer.fill(Path(ellipseIn:CGRect(x:center.x-glow,y:center.y-glow,width:2*glow,height:2*glow)),with:.radialGradient(Gradient(colors:[tint.opacity(sun ? 0.65:0.32*sky.illumination),.clear]),center:center,startRadius:radius*0.4,endRadius:glow))
        let rect=CGRect(x:center.x-radius,y:center.y-radius,width:2*radius,height:2*radius)
        layer.fill(Path(ellipseIn:rect),with:.color(sun ? tint:Color(hex:0x182238)))
        guard !sun,sky.illumination>0.0001 else{return}
        let cosine=cos(sky.phase*2*Double.pi),waxing=sky.phase<0.5,side:Double=waxing ? 1:-1
        var phase=Path()
        for i in 0...64 {
            let a=Double(i)*Double.pi/64,p=CGPoint(x:center.x+side*radius*sin(a),y:center.y-radius*cos(a))
            if i==0{phase.move(to:p)}else{phase.addLine(to:p)}
        }
        for i in (0...64).reversed(){
            let a=Double(i)*Double.pi/64
            phase.addLine(to:CGPoint(x:center.x+side*radius*cosine*sin(a),y:center.y-radius*cos(a)))
        }
        phase.closeSubpath()
        layer.fill(phase,with:.color(Color(hex:0xf4f0df)))
    }
}
@MainActor
struct MomentPreviewSettings:View{
    @State private var minute=360.0
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Text("Vista previa de Nøise Moments").font(.headline)
            ZStack{
                MomentBackdrop(minute:Int(minute))
                VStack(spacing:5){
                    let sky=MomentAtmosphere(minute:Int(minute))
                    Text(LocalizedStringKey(sky.name)).font(.title2.bold())
                    if sky.stars>0.35{(Text(LocalizedStringKey(sky.phaseName))+Text(" · "+String(Int((sky.illumination*100).rounded()))+"%")).font(.caption)}
                }.foregroundStyle(.white).shadow(radius:5)
            }.frame(height:180).clipShape(RoundedRectangle(cornerRadius:12))
            HStack{
                Slider(value:$minute,in:0...1439,step:1)
                Text(String(format:"%02d:%02d",Int(minute)/60,Int(minute)%60)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
