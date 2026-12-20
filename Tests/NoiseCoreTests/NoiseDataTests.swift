import XCTest
@testable import NoiseCore
final class NoiseDataTests:XCTestCase{
    func testSongRequiresThreeDistinctShortQuestions()throws{
        let good=#"{"description":"Descripción.","questions":["Una pregunta","Otra pregunta","Tercera pregunta"]}"#
        XCTAssertEqual(try NoiseDataResult(text:good,kind:.song,provider:.gemini).questions.count,3)
        let bad=#"{"description":"Descripción.","questions":["Una pregunta","una pregunta","Tercera pregunta"]}"#
        XCTAssertThrowsError(try NoiseDataResult(text:bad,kind:.song,provider:.openai))
    }
    func testStreamOnlyAcceptsCompleteStop()throws{
        var stream=NoiseDataStream()
        try stream.ingest(#"data: {"choices":[{"delta":{"content":"Hola"}}]}"#)
        XCTAssertThrowsError(try stream.result())
        try stream.ingest(#"data: {"choices":[{"delta":{"content":" mundo"},"finish_reason":"stop"}]}"#)
        XCTAssertEqual(try stream.result(),"Hola mundo")
        XCTAssertThrowsError(try stream.ingest(#"data: {"choices":[{"delta":{"content":" invalid"}}]}"#))
    }
    func testSubjectSendsOnlyRequestedTrackMetadata()throws{
        let track=Track(id:"secret-id",title:"Nombre",artist:"Artista",album:"Álbum",duration:180,sources:["128":"private/path"])
        let subject=NoiseDataSubject(kind:.song,id:track.id,tracks:[track])
        XCTAssertFalse(subject.context.contains("private/path"));XCTAssertFalse(subject.context.contains("secret-id"))
        let followup=try subject.followup(description:"Texto",question:"Pregunta")
        XCTAssertTrue(followup.contains("Pregunta"));XCTAssertFalse(followup.contains("secret-id"))
    }
}
