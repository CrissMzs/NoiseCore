import Foundation
import AVFoundation
import NoiseCore

enum LegacyCatalogTags{
    static func recover(_ file:URL,edit:CatalogMetadataEdit)async->CatalogMetadataEdit{
        let asset=AVURLAsset(url:file)
        guard let metadata=try? await asset.load(.metadata)else{return edit}
        var result=edit
        for item in metadata{
            let key=(item.identifier?.rawValue ?? (item.key.map{String(describing:$0)} ?? "")).lowercased()
            if key.hasSuffix("/tpe2") || key.hasSuffix("/aart") || key.contains("albumartist"){
                if let value=try? await item.load(.stringValue),!value.isEmpty,value.utf16.count<=120{result.albumArtist=value}
            }
            if key.hasSuffix("/trck") || key.hasSuffix("/trkn") || key.contains("tracknumber"){
                if let n=await number(item),n>0{result.trackNumber=n}
            }
            if key.hasSuffix("/tpos") || key.hasSuffix("/disk") || key.contains("discnumber"){
                if let n=await number(item),n>0{result.discNumber=n}
            }
        }
        return result.request==nil ? edit:result
    }
    private static func number(_ item:AVMetadataItem)async->Int?{
        if let text=try? await item.load(.stringValue),let first=text.split(separator:"/").first,let n=Int(first.trimmingCharacters(in:.whitespaces)),(1...999).contains(n){return n}
        if let data=try? await item.load(.dataValue),data.count>=4{
            let bytes=[UInt8](data.prefix(4)),n=Int(bytes[2])*256+Int(bytes[3])
            if (1...999).contains(n){return n}
        }
        return nil
    }
}
