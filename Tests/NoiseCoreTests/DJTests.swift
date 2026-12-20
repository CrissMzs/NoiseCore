import XCTest
@testable import NoiseCore
final class DJTests:XCTestCase{
    private func track(_ id:String,artist:String="Artista",genre:String="rock",year:Int=2020)->Track{
        var t=Track(id:id,title:id,artist:artist,duration:180,sources:["128":"test"]);t.genres=[genre];t.year=year;return t
    }
    func testStrictRelaySchemaRejectsExtraKeysAndMalformedYear()throws{
        var fields:[String:JSONValue]=["Artist":.array([.string("Artista")]),"Album":.array([]),"Genre":.array([]),"year":.string("2020"),"comand":.string(""),"response":.string("Vamos a escuchar música.")]
        XCTAssertEqual(try DJIntent(strict:.object(fields)).year,"2020")
        fields["extra"] = .string("invalid");XCTAssertThrowsError(try DJIntent(strict:.object(fields)))
        fields.removeValue(forKey:"extra");fields["year"] = .string("20");XCTAssertThrowsError(try DJIntent(strict:.object(fields)))
    }
    func testLocalCommandsAndNoRepeats(){
        let tracks=(0..<15).map{track("id\($0)")}
        let intent=DJIntent.local("Pon mis canciones favoritas",catalog:tracks)
        XCTAssertEqual(intent.comand,"favorites")
        let batch=DJPlanner.batch(catalog:tracks,intent:intent,current:nil,stats:[],favorites:tracks.map(\.id),recent:[],playlists:[],seen:["id0"])
        XCTAssertEqual(batch.count,9);XCTAssertFalse(batch.contains{$0.id=="id0"})
        let ask=DJIntent.local("cuanto es dos y dos",catalog:tracks)
        XCTAssertEqual(ask.comand,"ask")
        XCTAssertTrue(DJPlanner.batch(catalog:tracks,intent:ask,current:nil,stats:[],favorites:[],recent:[],playlists:[],seen:[]).isEmpty)
    }
    func testExplicitArtistYearAndHistoryBound(){
        let wanted=track("1",artist:"Beyoncé",year:2020),wrong=track("2",artist:"Beyoncé",year:2021),other=track("3",artist:"Otro")
        let rows=[wanted,wrong,other],intent=DJIntent.local("Pon Beyoncé 2020",catalog:rows)
        XCTAssertEqual(DJPlanner.batch(catalog:rows,intent:intent,current:nil,stats:[],favorites:["3"],recent:[],playlists:[],seen:[]).map(\.id),["1"])
        var session=DJSession()
        for index in 0..<20{session.add(.init(prompt:"p",message:"m",rows:["\(index)"],local:true))}
        XCTAssertEqual(session.history.count,10);XCTAssertEqual(session.seen.count,20)
    }
}
