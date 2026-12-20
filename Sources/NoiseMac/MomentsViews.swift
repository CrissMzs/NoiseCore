import SwiftUI
import NoiseCore

@MainActor
struct MomentsLaunchCard:View{
    @ObservedObject var model:AppModel
    @ObservedObject var player:NativePlayer
    var body:some View{
        TimelineView(.periodic(from:Date(),by:60)){context in
            let moment=model.currentMoment(now:context.date)
            Button{
                if player.momentsMode{model.navigate(.queue)}else{model.startMoment()}
            }label:{
                HStack(spacing:13){
                    Image(systemName:moment.period == .night || moment.period == .dawn ? "moon.stars.fill":"sun.max.fill").font(.system(size:29,weight:.light))
                    VStack(alignment:.leading,spacing:5){
                        Text("Nøise Moments").font(.headline)
                        Text(player.momentsMode ? moment.period.greeting:moment.ready ? moment.period.greeting:"Aprendiendo tus hábitos de escucha").font(.callout).foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    if player.momentsMode || moment.ready{Image(systemName:player.momentsMode ? "list.bullet":"play.circle.fill").font(.title2)}
                }.padding(16).foregroundStyle(.white).background{MomentBackdrop(minute:minute(context.date),date:context.date).clipShape(RoundedRectangle(cornerRadius:15))}
            }.buttonStyle(.plain).disabled(!player.momentsMode && !moment.ready)
        }
    }
    private func minute(_ date:Date)->Int{let c=Calendar.current.dateComponents([.hour,.minute],from:date);return (c.hour ?? 0)*60+(c.minute ?? 0)}
}

struct MomentBackdrop:View{
    var minute:Int
    var date:Date=Date()
    private var period:MomentPeriod{MomentPeriod(rawValue:max(0,min(3,minute/360))) ?? .night}
    private var palette:[Color]{
        switch period{
        case .dawn:return [Color(hex:0x080e2c),Color(hex:0x343151),Color(hex:0x9b6277)]
        case .morning:return [Color(hex:0x3d89bd),Color(hex:0x8cb5c6),Color(hex:0xe4bd95)]
        case .afternoon:return [Color(hex:0x394f86),Color(hex:0x9e547a),Color(hex:0xc67b49)]
        case .night:return [Color(hex:0x050716),Color(hex:0x101b39),Color(hex:0x282037)]
        }
    }
    var body:some View{
        ZStack{
            LinearGradient(colors:palette,startPoint:.top,endPoint:.bottom)
            Canvas{context,size in
                let t=Double(max(0,min(1439,minute)))/1440
                let angle=2*Double.pi*(t-0.25)
                let horizon=size.height*0.65
                let x=size.width*(0.5+0.4*cos(angle))
                let altitude=sin(angle)
                let sunRadius=max(18,min(size.width,size.height)*0.11)
                func drawDisk(center:CGPoint,radius:CGFloat,isSun:Bool){
                    let rect=CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
                    let glow=Path(ellipseIn:rect.insetBy(dx:-radius*0.7,dy:-radius*0.7))
                    context.fill(glow,with:.radialGradient(Gradient(colors:[(isSun ? Color.orange:Color.blue).opacity(0.38),.clear]),center:center,startRadius:radius,endRadius:radius*1.7))
                    context.fill(Path(ellipseIn:rect),with:.color(isSun ? Color(hex:0xffdd9d):Color(hex:0xe3e6f2)))
                    if !isSun{
                        // Mean synodic lunar cycle; an atmospheric phase
                        // illustration, not an observing/ephemeris tool.
                        let cycle=29.53058867*86400
                        let phase=((date.timeIntervalSince1970-947182440).truncatingRemainder(dividingBy:cycle)+cycle).truncatingRemainder(dividingBy:cycle)/cycle
                        let illumination=(1-cos(phase*2*Double.pi))/2
                        let shadowOffset=radius*CGFloat(illumination)*(phase<0.5 ? -2:2)
                        let shadow=CGRect(x:rect.minX+shadowOffset,y:rect.minY,width:rect.width,height:rect.height)
                        var moon=context;moon.clip(to:Path(ellipseIn:rect))
                        moon.fill(Path(ellipseIn:shadow),with:.color(Color(hex:0x141a31).opacity(0.92)))
                    }
                }
                if period == .night || period == .dawn{
                    for i in 0..<155{
                        let x=CGFloat((i*7919+109)%997)/997*size.width,y=CGFloat((i*5471+71)%991)/991*horizon
                        let r:CGFloat=i%19==0 ? 1.9:0.8
                        context.fill(Path(ellipseIn:CGRect(x:x,y:y,width:r,height:r)),with:.color(.white.opacity(i%19==0 ? 0.7:0.28)))
                    }
                    let patterns:[[(Double,Double)]]=[[(0.10,0.24),(0.14,0.18),(0.19,0.21),(0.23,0.17),(0.26,0.13),(0.28,0.19),(0.23,0.22)],[(0.67,0.18),(0.75,0.15),(0.72,0.31),(0.70,0.33),(0.68,0.35),(0.66,0.47),(0.76,0.45)]]
                    for pattern in patterns{
                        var path=Path()
                        for (i,p) in pattern.enumerated(){let point=CGPoint(x:p.0*size.width,y:p.1*size.height);if i==0{path.move(to:point)}else{path.addLine(to:point)};context.fill(Path(ellipseIn:CGRect(x:point.x-1.5,y:point.y-1.5,width:3,height:3)),with:.color(.white.opacity(0.65)))}
                        context.stroke(path,with:.color(.white.opacity(0.17)),lineWidth:0.7)
                    }
                }
                if altitude>=0{
                    drawDisk(center:CGPoint(x:x,y:horizon-CGFloat(altitude)*size.height*0.53),radius:sunRadius,isSun:true)
                }else{
                    let moonX=size.width-x
                    drawDisk(center:CGPoint(x:moonX,y:horizon+CGFloat(altitude)*size.height*0.53),radius:sunRadius*0.65,isSun:false)
                }
                // Original layered horizon artwork, no external imagery.
                for layer in 0..<3{
                    var path=Path();path.move(to:CGPoint(x:0,y:size.height))
                    let baseline=horizon+CGFloat(layer)*size.height*0.09
                    path.addLine(to:CGPoint(x:0,y:baseline))
                    for i in 0...12{
                        let x=CGFloat(i)/12*size.width,y=baseline+CGFloat(sin(Double(i)*1.09+Double(layer)*1.75))*size.height*(0.07+Double(layer)*0.008)
                        path.addLine(to:CGPoint(x:x,y:y))
                    }
                    path.addLine(to:CGPoint(x:size.width,y:size.height));path.closeSubpath()
                    context.fill(path,with:.color(Color(hex:0x101422).opacity(0.34+Double(layer)*0.16)))
                }
            }
            LinearGradient(colors:[.black.opacity(0.06),.black.opacity(0.52)],startPoint:.top,endPoint:.bottom)
        }.clipped().accessibilityHidden(true)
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
                Text(MomentPeriod(rawValue:Int(minute)/360)?.label ?? "").font(.title2.bold()).foregroundStyle(.white)
            }.frame(height:130).clipShape(RoundedRectangle(cornerRadius:12))
            HStack{
                Slider(value:$minute,in:0...1439,step:1)
                Text(String(format:"%02d:%02d",Int(minute)/60,Int(minute)%60)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
