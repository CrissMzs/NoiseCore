import Foundation
import CryptoKit
import CoreGraphics
import ImageIO

/// Same bounded JPEG and content-addressed reference as the PWA.
public enum PersonalCover{
    public static let maximum=24*1024
    public static func validReference(_ value:String)->Bool{
        value.utf8.count==68 && value.hasPrefix("r2j:") && value.dropFirst(4).utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    public static func validJPEG(_ data:Data)->Bool{
        data.count>=4 && data.count<=maximum && data.prefix(3).elementsEqual([0xff,0xd8,0xff])
    }
    public static func reference(_ data:Data)->String{
        "r2j:"+SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
    }
    public static func inline(_ data:Data)->String?{
        guard validJPEG(data)else{return nil}
        return "data:image/jpeg;base64,"+data.base64EncodedString()
    }
    public static func bytes(_ value:String)->Data?{
        let prefix="data:image/jpeg;base64,"
        guard value.utf8.count<=32791,value.hasPrefix(prefix),let data=Data(base64Encoded:String(value.dropFirst(prefix.count))),validJPEG(data)else{return nil}
        return data
    }
    public static func valid(_ value:String)->Bool{validReference(value)||bytes(value) != nil}
    /// Center crop, white background, same size/quality ladder as playlist-cover.js.
    public static func prepare(_ file:URL)throws->Data{
        let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>0,size<=12*1024*1024,let src=CGImageSourceCreateWithURL(file as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:4096
              ] as CFDictionary),image.width>0,image.height>0 else{throw NoiseError.invalidFile}
        for side in [480,360,256,192,128]{
            guard let context=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)else{continue}
            context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:side,height:side));context.interpolationQuality = .high
            let scale=max(CGFloat(side)/CGFloat(image.width),CGFloat(side)/CGFloat(image.height))
            let w=CGFloat(image.width)*scale,h=CGFloat(image.height)*scale
            context.draw(image,in:CGRect(x:(CGFloat(side)-w)/2,y:(CGFloat(side)-h)/2,width:w,height:h))
            guard let cropped=context.makeImage()else{continue}
            for quality in [0.88,0.75,0.6,0.45,0.3]{
                let data=NSMutableData()
                guard let encoder=CGImageDestinationCreateWithData(data as CFMutableData,"public.jpeg" as CFString,1,nil)else{continue}
                CGImageDestinationAddImage(encoder,cropped,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
                if CGImageDestinationFinalize(encoder),validJPEG(data as Data){return data as Data}
            }
        }
        throw NoiseError.invalidFile
    }
}
