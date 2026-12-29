import AppKit
import QuartzCore
import CoreGraphics
import NoiseCore

/// The two columns share a centered content area. Cover, metadata and progress
/// always have the same width; the entire block shrinks with window height.
struct ExpandedPlayerLayout {
    let cover:NSRect
    let title:NSRect
    let artist:NSRect
    let favorite:NSRect
    let progress:NSRect
    let elapsed:NSRect
    let remaining:NSRect
    let previous:NSRect
    let play:NSRect
    let next:NSRect
    let lyrics:NSRect
    let close:NSRect
    let retry:NSRect
    let titleSize:CGFloat
    let artistSize:CGFloat
    init(size:NSSize){
        let w=max(1,size.width),h=max(1,size.height)
        let side=max(18,min(76,w*0.055))
        let top=max(35,min(68,h*0.075))
        let bottom=max(18,min(50,h*0.055))
        let availableWidth=max(1,w-2*side),availableHeight=max(1,h-top-bottom)
        let gap=max(22,min(82,availableWidth*0.075))
        let leftWidth=max(1,(availableWidth-gap)*0.46)
        let rightX=side+leftWidth+gap
        let rightWidth=max(1,w-side-rightX)
        let scale=max(0.68,min(1.35,min(availableWidth/900,availableHeight/530)))
        let spacing=19*scale
        let footer=spacing+150*scale+1
        let art=max(20,min(leftWidth*0.84,availableHeight-footer))
        let x=side+(leftWidth-art)/2
        let y=top+max(0,(availableHeight-art-footer)/2)
        cover=NSRect(x:x,y:y,width:art,height:art)
        let titleY=y+art+spacing
        let heartWidth=36*scale
        titleSize=20*scale
        artistSize=14*scale
        title=NSRect(x:x,y:titleY,width:max(1,art-heartWidth-6),height:27*scale)
        artist=NSRect(x:x,y:title.maxY+1,width:title.width,height:21*scale)
        favorite=NSRect(x:x+art-heartWidth,y:titleY,width:heartWidth,height:48*scale)
        let progressY=artist.maxY+5*scale
        progress=NSRect(x:x,y:progressY,width:art,height:20*scale)
        elapsed=NSRect(x:x,y:progress.maxY,width:art/2,height:15*scale)
        remaining=NSRect(x:x+art/2,y:progress.maxY,width:art/2,height:15*scale)
        let controlY=elapsed.maxY+8*scale,mid=x+art/2
        let button=54*scale,separation=min(70*scale,art*0.24)
        play=NSRect(x:mid-button/2,y:controlY,width:button,height:button)
        previous=NSRect(x:mid-separation-button/2,y:controlY,width:button,height:button)
        next=NSRect(x:mid+separation-button/2,y:controlY,width:button,height:button)
        lyrics=NSRect(x:rightX,y:top*0.55,width:rightWidth,height:max(1,h-top*0.55-bottom))
        close=NSRect(x:16,y:10,width:38,height:35)
        retry=NSRect(x:lyrics.midX-56,y:lyrics.midY+25,width:112,height:30)
    }
}

/// The lyric columns use the cover's entry/hold/exit timing. Width changes
/// are quantized to five steps at each edge to bound CoreText re-shaping;
/// horizontal movement and opacity still follow the continuous PCM clock.
struct ExpandedMixLyricLayout{
    let outgoing:NSRect,incoming:NSRect
    init(size:NSSize,edges:MixPresentationEdges){
        let width=max(1,size.width),height=max(1,size.height)
        let gap=min(20,width*0.045),half=(width-gap)/2
        let a=CGFloat(edges.enter),b=CGFloat(edges.exit)
        let qa=ceil(a*5)/5,qb=(b*5).rounded()/5
        let oldWidth=width+(half-width)*qa,newWidth=half+(width-half)*qb
        outgoing=NSRect(x: -half*b-gap*b,y:0,width:oldWidth,height:height)
        incoming=NSRect(x:width-(width-half-gap)*a-(half+gap)*b,y:0,width:newWidth,height:height)
    }
}

/// A tiny, precomputed color field, derived from the actual cover. No full
/// window blur or readback. The texture is made off-main.
enum ExpandedCoverAtmosphere {
    static func texture(from image:CGImage)->CGImage?{
        let n=32
        var pixels=[UInt8](repeating:0,count:n*n*4)
        let ok=pixels.withUnsafeMutableBytes{buffer -> Bool in
            guard let base=buffer.baseAddress,let ctx=CGContext(data:base,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)else{return false}
            ctx.interpolationQuality = .medium
            ctx.draw(image,in:CGRect(x:0,y:0,width:n,height:n));return true
        }
        guard ok else{return nil}
        var colors:[(Double,Double,Double)]=[]
        for quadrant in 0..<4{
            var r=0.0,g=0.0,b=0.0,total=0.0
            for y in 0..<n where y/16==quadrant/2{
                for x in 0..<n where x/16==quadrant%2{
                    let i=(y*n+x)*4
                    if pixels[i+3]<180{continue}
                    let rr=Double(pixels[i])/255,gg=Double(pixels[i+1])/255,bb=Double(pixels[i+2])/255
                    let saturation=max(rr,gg,bb)-min(rr,gg,bb)
                    let weight=0.22+saturation*1.8
                    r+=rr*weight;g+=gg*weight;b+=bb*weight;total+=weight
                }
            }
            if total>0{
                // Preserve the hue but keep white text readable throughout.
                let value=(r/total,g/total,b/total),peak=max(value.0,value.1,value.2)
                let gain=min(1.08,0.49/max(0.12,peak))
                colors.append((value.0*gain,value.1*gain,value.2*gain))
            }else{colors.append((0.13,0.13,0.15))}
        }
        let width=112,height=76
        var bytes=[UInt8](repeating:255,count:width*height*4)
        for y in 0..<height{
            for x in 0..<width{
                let u=Double(x)/Double(width-1),v=Double(y)/Double(height-1)
                let a=u*u*(3-2*u),c=v*v*(3-2*v)
                let weights=[(1-a)*(1-c),a*(1-c),(1-a)*c,a*c]
                // A subtle off-center dark vignette remains distinct to Nøise.
                let shade=0.77+0.23*(1-min(1,abs(u-0.28)*0.6+abs(v-0.44)*0.5))
                var rgb=[0.0,0.0,0.0]
                for k in 0..<4{rgb[0]+=colors[k].0*weights[k];rgb[1]+=colors[k].1*weights[k];rgb[2]+=colors[k].2*weights[k]}
                let i=(y*width+x)*4
                for ch in 0..<3{bytes[i+ch]=UInt8(max(0,min(255,(0.045+rgb[ch]*shade*0.72)*255)))}
            }
        }
        guard let data=CGDataProvider(data:Data(bytes) as CFData)else{return nil}
        return CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),provider:data,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
    }
}

/// Two oversized low-resolution color fields drift in different directions.
/// Core Animation interpolates their positions on the compositor, with no
/// per-frame Swift drawing, artwork decoding, timer, or full-window blur.
@MainActor
final class ExpandedAtmosphereView:NSView{
    private let primary=CALayer(),secondary=CALayer(),shade=CALayer()
    private var motionEnabled=false
    private var imageInstalled=false
    private var laidOutSize:NSSize = .zero
    private let driftKey="noise.atmosphere.drift"

    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=true
        setFallback(rgb:0x202020)
        for field in [primary,secondary]{
            field.contentsGravity = .resize
            field.minificationFilter = .linear
            field.magnificationFilter = .linear
            layer?.addSublayer(field)
        }
        secondary.opacity=0.28
        secondary.transform=CATransform3DMakeRotation(.pi,0,0,1)
        shade.backgroundColor=NSColor.black.withAlphaComponent(0.20).cgColor
        layer?.addSublayer(shade)
    }
    required init?(coder:NSCoder){return nil}
    override func hitTest(_ point:NSPoint)->NSView?{nil}

    func setFallback(rgb:UInt32){
        let red=CGFloat((rgb>>16)&255)/255*0.45
        let green=CGFloat((rgb>>8)&255)/255*0.45
        let blue=CGFloat(rgb&255)/255*0.45
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor=NSColor(srgbRed:red,green:green,blue:blue,alpha:1).cgColor
        CATransaction.commit()
    }
    override func layout(){
        super.layout()
        guard bounds.size != laidOutSize else{return}
        laidOutSize=bounds.size
        CATransaction.begin();CATransaction.setDisableActions(true)
        for field in [primary,secondary]{
            field.bounds=CGRect(x:0,y:0,width:bounds.width*1.46,height:bounds.height*1.46)
            field.position=CGPoint(x:bounds.midX,y:bounds.midY)
        }
        shade.frame=bounds
        CATransaction.commit()
        updateDrift()
    }
    func setImage(_ image:CGImage?,animated:Bool){
        let previouslyInstalled=imageInstalled
        imageInstalled=image != nil
        CATransaction.begin();CATransaction.setDisableActions(true)
        for field in [primary,secondary]{
            if animated{
                let fade=CATransition();fade.type = .fade;fade.duration=0.8
                field.add(fade,forKey:"noise.atmosphere.cover")
            }else{field.removeAnimation(forKey:"noise.atmosphere.cover")}
            field.contents=image
        }
        CATransaction.commit()
        if previouslyInstalled != imageInstalled{updateDrift()}
    }
    func setMotionEnabled(_ enabled:Bool){
        guard motionEnabled != enabled else{return}
        motionEnabled=enabled
        if !enabled{
            for field in [primary,secondary]{field.removeAnimation(forKey:"noise.atmosphere.cover")}
        }
        updateDrift()
    }
    private func updateDrift(){
        for field in [primary,secondary]{field.removeAnimation(forKey:driftKey)}
        guard motionEnabled,imageInstalled,bounds.width>1,bounds.height>1 else{return}
        addDrift(to:primary,duration:42,offset:0,direction:1)
        addDrift(to:secondary,duration:57,offset:1.4,direction:-1)
    }
    private func addDrift(to field:CALayer,duration:CFTimeInterval,offset:Double,direction:Double){
        let orbit=CAKeyframeAnimation(keyPath:"position")
        orbit.values=(0...16).map{step in
            let angle=Double(step)/16*2*Double.pi*direction+offset
            return NSValue(point:CGPoint(x:bounds.midX+bounds.width*0.18*CGFloat(sin(angle)),
                                        y:bounds.midY+bounds.height*0.16*CGFloat(cos(angle))))
        }
        orbit.calculationMode = .cubic
        orbit.duration=duration
        orbit.repeatCount = .infinity
        field.add(orbit,forKey:driftKey)
    }
}

/// Native CALayer animation derived from Nøise's own cover-flip keyframes.
/// Only two cover-sized surfaces are composited; no window-size effects.
@MainActor
final class ExpandedCoverView:NSView {
    private let front=CALayer(),outgoing=CALayer(),mixIncoming=CALayer()
    private var mixEdges:MixPresentationEdges?
    private let placeholder=NSImageView()
    private var hasArtwork=false
    private var revision=UUID()
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layer?.backgroundColor=NSColor(white:0.16,alpha:1).cgColor
        layer?.cornerRadius=14
        for face in [outgoing,front,mixIncoming]{
            face.cornerRadius=14;face.masksToBounds=true
            face.contentsGravity = .resizeAspectFill
            face.isHidden=true
            layer?.addSublayer(face)
        }
        placeholder.image=NSImage(systemSymbolName:"music.note",accessibilityDescription:"Portada")
        placeholder.imageScaling = .scaleProportionallyUpOrDown
        placeholder.contentTintColor=NSColor.white.withAlphaComponent(0.4)
        addSubview(placeholder)
    }
    required init?(coder:NSCoder){return nil}
    override func layout(){
        super.layout()
        CATransaction.begin();CATransaction.setDisableActions(true)
        front.frame=bounds;outgoing.frame=bounds;mixIncoming.frame=bounds
        if let mixEdges{applyMix(mixEdges)}
        let side=min(bounds.width,bounds.height)*0.16
        placeholder.frame=NSRect(x:bounds.midX-side/2,y:bounds.midY-side/2,width:side,height:side)
        CATransaction.commit()
    }
    func clear(){
        revision=UUID()
        front.removeAllAnimations();outgoing.removeAllAnimations()
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor=NSColor(white:0.16,alpha:1).cgColor
        front.contents=nil;outgoing.contents=nil;front.isHidden=true;outgoing.isHidden=true
        mixIncoming.contents=nil;mixIncoming.isHidden=true;mixEdges=nil
        front.opacity=1;front.transform=CATransform3DIdentity;front.frame=bounds
        placeholder.isHidden=false;hasArtwork=false
        CATransaction.commit()
    }
    func clearCurrentArtwork(){
        if mixEdges==nil{clear();return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        front.contents=nil;hasArtwork=false
        CATransaction.commit()
    }
    func setMixArtwork(_ image:CGImage?){
        CATransaction.begin();CATransaction.setDisableActions(true)
        mixIncoming.contents=image
        CATransaction.commit()
    }
    func showMix(_ edges:MixPresentationEdges){
        guard mixEdges != edges else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        if mixEdges==nil{
            revision=UUID()
            front.removeAllAnimations();outgoing.removeAllAnimations()
            front.transform=CATransform3DIdentity
            outgoing.contents=nil;outgoing.isHidden=true
            front.isHidden=false;mixIncoming.isHidden=false
            front.backgroundColor=NSColor(white:0.16,alpha:1).cgColor
            mixIncoming.backgroundColor=front.backgroundColor
            placeholder.isHidden=true;layer?.backgroundColor=NSColor.clear.cgColor
        }
        mixEdges=edges;applyMix(edges)
        CATransaction.commit()
    }
    private func applyMix(_ edges:MixPresentationEdges){
        let width=max(1,bounds.width),height=max(1,bounds.height)
        let gap=min(18,width*0.06),padding=width*0.045
        let side=max(1,min(height*0.64,(width-2*padding-gap)/2))
        let x=(side+gap)/2,a=CGFloat(edges.enter),b=CGFloat(edges.exit)
        func rect(_ size:CGFloat,_ offset:CGFloat)->CGRect{
            CGRect(x:bounds.midX+offset-size/2,y:bounds.midY-size/2,width:size,height:size)
        }
        let oldSide=min(width,height)
        front.frame=rect(oldSide+(side-oldSide)*a,-x*a+(-width*0.72+x)*b)
        mixIncoming.frame=rect(side+(oldSide-side)*b,width*0.72+(x-width*0.72)*a-x*b)
        front.opacity=Float(1-b);mixIncoming.opacity=Float(a)
    }
    func finishMix(promote:Bool){
        guard mixEdges != nil else{return}
        CATransaction.begin();CATransaction.setDisableActions(true)
        mixEdges=nil
        if promote{front.contents=mixIncoming.contents;hasArtwork=front.contents != nil}
        mixIncoming.contents=nil;mixIncoming.isHidden=true
        front.frame=bounds;front.opacity=1;front.isHidden = !hasArtwork
        placeholder.isHidden=hasArtwork
        layer?.backgroundColor=hasArtwork ? NSColor.clear.cgColor:NSColor(white:0.16,alpha:1).cgColor
        CATransaction.commit()
    }
    func install(_ image:CGImage,animated:Bool,back:Bool,duration:Double){
        if mixEdges != nil{
            CATransaction.begin();CATransaction.setDisableActions(true)
            front.contents=image;hasArtwork=true
            CATransaction.commit();return
        }
        revision=UUID();let token=revision
        let old=front.contents
        front.removeAllAnimations();outgoing.removeAllAnimations()
        CATransaction.begin();CATransaction.setDisableActions(true)
        layer?.backgroundColor=NSColor.clear.cgColor
        outgoing.contents=old;outgoing.isHidden=true;outgoing.opacity=0
        front.contents=image;front.isHidden=false;front.opacity=1;front.transform=CATransform3DIdentity
        placeholder.isHidden=true
        CATransaction.commit()
        defer{hasArtwork=true}
        guard hasArtwork,animated,old != nil,bounds.width>1 else{outgoing.contents=nil;return}
        outgoing.isHidden=false
        func animation(incoming:Bool)->CAAnimationGroup{
            let frames=(0...32).map{CoverFlipFrame.sample(Double($0)/32,incoming:incoming,back:back,width:Double(bounds.width))}
            let transform=CAKeyframeAnimation(keyPath:"transform")
            transform.values=frames.map{frame in
                var matrix=CATransform3DIdentity;matrix.m34 = -1/max(280,bounds.width*2.2)
                matrix=CATransform3DRotate(matrix,CGFloat(frame.angle*Double.pi/180),0,1,0)
                matrix=CATransform3DScale(matrix,CGFloat(frame.scale),CGFloat(frame.scale),1)
                return NSValue(caTransform3D:matrix)
            }
            let opacity=CAKeyframeAnimation(keyPath:"opacity")
            opacity.values=frames.map{NSNumber(value:$0.opacity)}
            let group=CAAnimationGroup();group.animations=[transform,opacity];group.duration=duration
            transform.duration=duration;opacity.duration=duration
            return group
        }
        outgoing.add(animation(incoming:false),forKey:"noise.cover.flip")
        front.add(animation(incoming:true),forKey:"noise.cover.flip")
        DispatchQueue.main.asyncAfter(deadline:.now()+duration+0.03){[weak self] in
            guard let self,self.revision==token else{return}
            CATransaction.begin();CATransaction.setDisableActions(true)
            self.outgoing.contents=nil;self.outgoing.isHidden=true
            CATransaction.commit()
        }
    }
}
