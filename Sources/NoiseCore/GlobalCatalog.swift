import Foundation

/// External discovery is read-only: it never changes the library or starts a download.
public struct GlobalCatalogResult:Sendable{
    public let rows:[StoreKind:[StoreItem]]
    public let errors:[StoreKind:String]
    public init(rows:[StoreKind:[StoreItem]],errors:[StoreKind:String]){
        self.rows=rows.mapValues(Self.validRows);self.errors=errors
    }
    public static let types:[StoreKind]=[.track,.artist,.album,.playlist]
    public static func validRows(_ rows:[StoreItem])->[StoreItem]{
        var seen=Set<String>()
        return Array(rows.filter{!$0.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && seen.insert($0.id).inserted}.prefix(20))
    }
    public static func prompt(term:String,localCount:Int,enabled:Bool,online:Bool,account:Bool,loading:Bool,direct:Bool)->Bool{
        !direct && !term.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && localCount==0 && enabled && online && account && !loading
    }
    /// Same two-at-a-time isolation as global-search.js; retain successful sections.
    public static func lookup(query:String,read:@escaping @Sendable(StoreKind,String)async throws->StorePageResult)async throws->GlobalCatalogResult{
        let term=String(query.trimmingCharacters(in:.whitespacesAndNewlines).prefix(150))
        guard !term.isEmpty else{throw NoiseError.invalidFile}
        var rows:[StoreKind:[StoreItem]]=[:],errors:[StoreKind:String]=[:]
        for kinds in [Array(types.prefix(2)),Array(types.suffix(2))]{
            try Task.checkCancellation()
            try await withThrowingTaskGroup(of:Category.self){group in
                for kind in kinds{
                    group.addTask{
                        do{
                            let page=try await read(kind,term);try Task.checkCancellation()
                            return Category(kind:kind,rows:page.items,error:nil)
                        }catch{
                            try Task.checkCancellation()
                            return Category(kind:kind,rows:[],error:error.localizedDescription)
                        }
                    }
                }
                for try await result in group{rows[result.kind]=result.rows;errors[result.kind]=result.error}
            }
        }
        try Task.checkCancellation()
        if errors.count==types.count{throw LookupError(message:errors[types[0]] ?? "No se pudo consultar el catálogo.")}
        return .init(rows:rows,errors:errors)
    }
    private struct Category:Sendable{let kind:StoreKind,rows:[StoreItem],error:String?}
    private struct LookupError:LocalizedError{let message:String;var errorDescription:String?{message}}
}
