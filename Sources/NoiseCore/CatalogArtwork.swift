import Foundation
import ImageIO
import CoreGraphics

public enum CatalogArtwork{
    public static func prepare(_ file:URL)throws->Data{
        let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>0,size<=12*1024*1024,let source=CGImageSourceCreateWithURL(file as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary)else{throw NoiseError.invalidFile}
        for quality in [0.9,0.8,0.65,0.5,0.35]{
            let out=NSMutableData()
            guard let dest=CGImageDestinationCreateWithData(out as CFMutableData,"public.jpeg" as CFString,1,nil)else{continue}
            CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
            if CGImageDestinationFinalize(dest),out.length>2,out.length<=256*1024{return out as Data}
        }
        throw NoiseError.invalidFile
    }
}
