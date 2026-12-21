import Foundation
public enum NoiseDataKind:String,Codable,Sendable{
    case song,artist,album
    public var title:String{switch self{case .song:return "Nøise Data";case .artist:return "Conoce este artista";case .album:return "Conoce este álbum"}}
    public var relay:String{ self == .song ? "song_v2":rawValue }
}
public struct NoiseDataSubject:Sendable,Equatable{
    public var kind:NoiseDataKind,id:String,context:String
    public init(kind:NoiseDataKind,id:String,tracks:[Track]){
        self.kind=kind;self.id=id
        let t=tracks.first,artists=t.map{$0.artists?.isEmpty==false ? $0.artists! : [$0.artist]} ?? []
        let fields:[String:JSONValue]
        switch kind{
        case .song:
            fields=["titulo":.string(String((t?.title ?? "").prefix(150))),"artistas":.array(artists.prefix(5).map{.string(String($0.prefix(100)))}),"album":.string(String((t?.album ?? "").prefix(150))),"generos":.array((t?.genres ?? []).prefix(8).map{.string(String($0.prefix(100)))})]
        case .album:
            fields=["album":.string(String((t?.album ?? "").prefix(150))),"artista":.string(String((t?.albumArtist ?? artists.first ?? "").prefix(100)))]
        case .artist:
            var seen=Set<String>()
            let albums=tracks.compactMap(\.album).filter{seen.insert($0.folded).inserted}
            fields=["artista":.string(String((artists.first ?? "").prefix(100))),"albumes":.array(albums.prefix(12).map{.string(String($0.prefix(100)))})]
        }
        let bytes=try? JSONEncoder().encode(JSONValue.object(fields));context=bytes.flatMap{String(data:$0,encoding:.utf8)} ?? "{}"
    }
    public func followup(description:String,question:String)throws->String{
        guard kind == .song,let original=try? JSONDecoder().decode(JSONValue.self,from:Data(context.utf8)) else{throw NoiseError.invalidResponse}
        let fields:JSONValue = .object(["titulo":original["titulo"],"artistas":original["artistas"],"album":original["album"],"descripcion":.string(String(description.prefix(600))),"pregunta":.string(String(question.prefix(85)))])
        return String(decoding:try JSONEncoder().encode(fields),as:UTF8.self)
    }
    public var key:String{"noise-data-"+OfflineStore.digest(kind.rawValue+"|"+id)}
    public func answerKey(_ question:String,description:String)->String {
        "noise-answer-"+OfflineStore.digest(kind.rawValue+"|"+id+"|"+question+"|"+description)
    }
}
public struct NoiseDataResult:Codable,Equatable,Sendable{
    public var text:String,questions:[String],provider:DJProvider
    public init(text:String,questions:[String],provider:DJProvider){self.text=text;self.questions=questions;self.provider=provider}
    public init(text:String,kind:NoiseDataKind,provider:DJProvider)throws{
        self.provider=provider
        if kind != .song{
            let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !clean.isEmpty,clean.count<=12000 else{throw NoiseError.invalidResponse}
            self.text=clean;questions=[];return
        }
        let root=try JSONDecoder().decode(JSONValue.self,from:Data(text.utf8))
        guard let object=root.object,Set(object.keys)==Set(["description","questions"]),
              let description=root["description"].string,!description.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,description.count<=1600,
              let array=root["questions"].array,array.count==3 else{throw NoiseError.invalidResponse}
        let qs=array.compactMap(\.string).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}
        guard qs.count==3,Set(qs.map{$0.lowercased()}).count==3,qs.allSatisfy({!$0.isEmpty && $0.count<=85 && $0.split(whereSeparator:{$0.isWhitespace}).count<=12})else{throw NoiseError.invalidResponse}
        self.text=description.trimmingCharacters(in:.whitespacesAndNewlines);questions=qs
    }
}
/// The relay speaks OpenAI-compatible SSE regardless of chosen provider.
public struct NoiseDataStream:Sendable{
    public private(set) var text="",finished=false
    public init(){}
    public mutating func ingest(_ line:String)throws{
        guard line.utf8.count<=65536 else{throw NoiseError.invalidResponse}
        guard line.hasPrefix("data:")else{return}
        let body=line.dropFirst(5).trimmingCharacters(in:.whitespacesAndNewlines)
        guard !body.isEmpty,body != "[DONE]"else{return}
        let v=try JSONDecoder().decode(JSONValue.self,from:Data(body.utf8))
        if v["error"] != .null{throw NoiseError.invalidResponse}
        guard let choice=v["choices"].array?.first else{return}
        if let delta=choice["delta"]["content"].string{
            guard !finished,text.count+delta.count<=12000 else{throw NoiseError.invalidResponse};text+=delta
        }
        if let finish=choice["finish_reason"].string{
            guard finish=="stop"else{throw NoiseError.invalidResponse};finished=true
        }
    }
    public func result()throws->String{
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard finished,!value.isEmpty else{throw NoiseError.invalidResponse}
        return value
    }
}
