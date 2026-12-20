import SwiftUI
import AppKit
import NoiseCore

struct SearchSelection:Equatable{
    var name:String
    var ids:[String]
    var saved:String?
}
private struct SelectionWordmark:View{
    let name:String
    var scale:CGFloat=1
    var body:some View{
        VStack(alignment:.leading,spacing:4*scale){
            HStack(spacing:5){NoiseMark().frame(width:28*scale,height:24*scale);Text("Nøise").font(.system(size:21*scale,weight:.bold))}
            Spacer(minLength:0)
            Text("Selection").font(.system(size:25*scale,weight:.bold)).lineLimit(1).minimumScaleFactor(0.65)
            Text(name).font(.system(size:12*scale,weight:.medium)).lineLimit(1)
        }.padding(12*scale).foregroundStyle(.white).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
    }
}
@MainActor
struct SearchSelectionArt:View{
    @ObservedObject var model:AppModel
    let name:String
    var fallback:Track?
    var body:some View{
        ZStack{
            ArtistPortrait(model:model,name:name,fallback:fallback,radius:13)
            LinearGradient(colors:[.black.opacity(0.30),.clear,.black.opacity(0.82)],startPoint:.top,endPoint:.bottom)
            SelectionWordmark(name:name)
        }.aspectRatio(1,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:13))
    }
    static func savedCover(name:String,photo:NSImage?)->String?{
        let art=ZStack{
            LinearGradient(colors:[Color(red:0.46,green:0.38,blue:0.66),Color(red:0.12,green:0.09,blue:0.18)],startPoint:.topLeading,endPoint:.bottomTrailing)
            if let photo{Image(nsImage:photo).resizable().scaledToFill().frame(width:360,height:360).clipped()}
            LinearGradient(colors:[.black.opacity(0.30),.clear,.black.opacity(0.82)],startPoint:.top,endPoint:.bottom)
            SelectionWordmark(name:name,scale:1.82)
        }.frame(width:360,height:360).clipped()
        let renderer=ImageRenderer(content:art)
        renderer.scale=1
        guard let image=renderer.nsImage,let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff)else{return nil}
        for quality in [0.8,0.65,0.45,0.3,0.18]{
            if let data=bitmap.representation(using:.jpeg,properties:[.compressionFactor:quality]),let inline=PersonalCover.inline(data){return inline}
        }
        return nil
    }
}
@MainActor
struct SearchFeaturedArtist:View{
    @ObservedObject var model:AppModel
    let name:String
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            SectionTitle(title:"Destacado")
            HStack(alignment:.top,spacing:17){
                Button{model.navigate(.artist(name.folded))}label:{
                    VStack(alignment:.leading,spacing:6){
                        ArtistPortrait(model:model,name:name,fallback:model.artist(name.folded).first,radius:13).frame(width:154)
                        Text(name).font(.headline).lineLimit(1)
                        Text("Artista").font(.caption).foregroundStyle(.secondary)
                    }.frame(width:154,alignment:.leading)
                }.buttonStyle(.plain)
                Button{model.navigate(.selection(name))}label:{
                    VStack(alignment:.leading,spacing:6){
                        SearchSelectionArt(model:model,name:name,fallback:model.artist(name.folded).first).frame(width:154)
                        Text("Hecha para ti").font(.headline)
                        Text("Nøise Selection").font(.caption).foregroundStyle(.secondary)
                    }.frame(width:154,alignment:.leading)
                }.buttonStyle(.plain).accessibilityLabel("Nøise Selection · "+name)
                Spacer()
            }
        }
    }
}
@MainActor
struct SearchSelectionPage:View{
    @ObservedObject var model:AppModel
    let name:String
    var body:some View{
        let rows=model.selectionRows(name)
        let busy=model.selectionBusy.contains(name.folded),saving=model.selectionSaving.contains(name.folded)
        VStack(alignment:.leading,spacing:18){
            HStack(alignment:.bottom,spacing:20){
                SearchSelectionArt(model:model,name:name,fallback:model.artist(name.folded).first ?? rows.first).frame(width:180)
                VStack(alignment:.leading,spacing:8){
                    Text("HECHA PARA TI").font(.caption.weight(.semibold)).foregroundStyle(model.color)
                    Text("Nøise Selection").font(.system(size:31,weight:.bold))
                    Text(name+" · \(rows.count) canciones").foregroundStyle(.secondary)
                    Text("Selección temporal de tu biblioteca y artistas relacionados.").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing:10){
                Button{if let first=rows.first{model.player.shuffle=false;model.play(first,in:rows)}}label:{Label("Reproducir",systemImage:"play.fill")}.buttonStyle(.borderedProminent).disabled(rows.isEmpty)
                Button{Task{await model.generateSelection(name,regenerate:true)}}label:{Label("Regenerar selección",systemImage:"arrow.clockwise")}.buttonStyle(.bordered).disabled(busy || saving)
                Button{Task{await model.saveSelection(name)}}label:{Label(model.selection(name)?.saved == nil ? "Guardar playlist":"Guardada",systemImage:model.selection(name)?.saved == nil ? "plus":"checkmark")}.buttonStyle(.bordered).disabled(rows.isEmpty || busy || saving)
                if busy || saving{ProgressView().controlSize(.small)}
            }
            if rows.isEmpty && !busy{Text("No hay canciones compatibles disponibles.").foregroundStyle(.secondary)}
            TrackList(model:model,tracks:rows,numbered:true,playbackContext:rows)
        }.task(id:name){await model.generateSelection(name)}
    }
}
