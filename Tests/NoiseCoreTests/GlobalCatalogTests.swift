import XCTest
@testable import NoiseCore
final class GlobalCatalogTests:XCTestCase{
    private actor Calls{
        var active=0,maxActive=0,queries:[String]=[],kinds:[StoreKind]=[]
        func enter(_ kind:StoreKind,_ query:String){active+=1;maxActive=max(maxActive,active);queries.append(query);kinds.append(kind)}
        func leave(){active-=1}
        func snapshot()->(Int,[String],[StoreKind]){(maxActive,queries,kinds)}
    }
    func testPromptOnlyWhenLocalSearchHasNoResults(){
        XCTAssertTrue(GlobalCatalogResult.prompt(term:"album",localCount:0,enabled:true,online:true,account:true,loading:false,direct:false))
        XCTAssertFalse(GlobalCatalogResult.prompt(term:"album",localCount:1,enabled:true,online:true,account:true,loading:false,direct:false))
        XCTAssertFalse(GlobalCatalogResult.prompt(term:"album",localCount:0,enabled:true,online:false,account:true,loading:false,direct:false))
        XCTAssertFalse(GlobalCatalogResult.prompt(term:"album",localCount:0,enabled:true,online:true,account:true,loading:true,direct:false))
        XCTAssertFalse(GlobalCatalogResult.prompt(term:"album",localCount:0,enabled:true,online:true,account:true,loading:false,direct:true))
    }
    func testGlobalLookupBatchesTwoDedupesAndKeepsSuccessfulSections()async throws{
        let calls=Calls()
        let results=try await GlobalCatalogResult.lookup(query:"  Música  "){kind,term in
            await calls.enter(kind,term)
            try await Task.sleep(for:.milliseconds(10))
            await calls.leave()
            if kind == .album{throw NoiseError.remote(503)}
            let rows=(1...25).map{n in JSONValue.object(["id":.number(Double(n)),"title":.string("Título "+String(n))])}
            return try StorePageResult(raw:.object(["data":.array([rows[0]]+rows)]),kind:kind)
        }
        let (bound,queries,kinds)=await calls.snapshot()
        XCTAssertEqual(bound,2)
        XCTAssertEqual(Set(queries),["Música"])
        XCTAssertEqual(Set(kinds),Set(StoreKind.allCases))
        XCTAssertEqual(results.rows[.track]?.count,20)
        XCTAssertEqual(results.rows[.artist]?.first?.id,"d1")
        XCTAssertEqual(results.errors.keys.sorted{$0.rawValue<$1.rawValue},[.album])
        XCTAssertEqual(results.rows[.album],[])
    }
    func testTotalFailurePropagatesAndCancellationDoesNotPublish()async throws{
        do{
            _=try await GlobalCatalogResult.lookup(query:"test"){_,_ in throw NoiseError.remote(500)}
            XCTFail("No se debe representar como resultados vacíos")
        }catch{}
        let task=Task{try await GlobalCatalogResult.lookup(query:"test"){kind,_ in
            try await Task.sleep(for:.seconds(5))
            return try StorePageResult(raw:.object(["data":.array([])]),kind:kind)
        }}
        task.cancel()
        do{_=try await task.value;XCTFail("Una búsqueda cancelada no debe entregar resultados")}catch is CancellationError{}
    }
}
