import Foundation
import XCTest
@testable import NoiseCore

final class NativeImportTests:XCTestCase {
    func testRestoringQueueKeepsIdentityAndRetryableWork() throws {
        var q=ImportQueue()
        var job=ImportJob(title:"Tema",artist:"Artista",album:"Disco",duration:120,sourceExtension:"flac")
        job.phase = .active
        q.jobs=[job]
        q.paused=true
        var restored=try JSONDecoder().decode(ImportQueue.self,from:JSONEncoder().encode(q))
        restored.restore()
        XCTAssertTrue(restored.paused)
        XCTAssertEqual(restored.jobs.first?.id,job.id)
        XCTAssertEqual(restored.jobs.first?.phase,.pending)
        XCTAssertEqual(restored.jobs.first?.inputName,"input.flac")
        XCTAssertEqual(job.parameters.first(where:{$0.name=="quality"})?.value,"128")
        XCTAssertEqual(job.parameters.first(where:{$0.name=="stream"})?.value,"1")
    }

    func testDelayedRetryDoesNotBlockLaterJobs() {
        let now=Date(timeIntervalSince1970:1000)
        var job=ImportJob(title:"Uno",artist:"Artista",album:"Album",duration:180)
        XCTAssertTrue(job.postpone("Red",now:now))
        var queue=ImportQueue()
        queue.jobs=[job,ImportJob(title:"Dos",artist:"Artista",album:"Album",duration:180)]
        XCTAssertEqual(queue.next(now:now),1)
        XCTAssertEqual(queue.next(now:now.addingTimeInterval(16)),0)
        XCTAssertTrue(job.postpone("Red",now:now))
        XCTAssertTrue(job.postpone("Red",now:now))
        XCTAssertFalse(job.postpone("Red",now:now))
        XCTAssertEqual(job.phase,.failed)
    }

    func testRetryKeepsSubmissionIdentityAndCompletedJobIsNotRetried() throws {
        let now=Date(timeIntervalSince1970:1000)
        var job=ImportJob(title:"Archivo propio",artist:"Autor",album:"Disco",duration:120,sourceExtension:"wav")
        let id=job.id,params=job.parameters
        _ = job.postpone("Red",now:now)
        var queue=ImportQueue();queue.jobs=[job]
        var restored=try JSONDecoder().decode(ImportQueue.self,from:JSONEncoder().encode(queue))
        restored.restore()
        XCTAssertEqual(restored.jobs[0].id,id)
        XCTAssertEqual(restored.jobs[0].parameters,params)
        XCTAssertNil(restored.next(now:now))
        XCTAssertEqual(restored.next(now:now.addingTimeInterval(16)),0)
        restored.jobs[0].phase = .published
        XCTAssertNil(restored.next(now:now.addingTimeInterval(1000)))
    }

    func testValidationAndSafeExtension() {
        var job=ImportJob(title:"Tema",artist:"Artista",album:"Disco",duration:180,sourceExtension:"../x")
        XCTAssertTrue(job.valid)
        XCTAssertEqual(job.inputName,"input")
        job.duration = .nan
        XCTAssertFalse(job.valid)
        job.duration=200
        job.title=String(repeating:"a",count:121)
        XCTAssertFalse(job.valid)
    }
    func testStructuredMetadataAndReceipt() throws {
        var job=ImportJob(title:"Tema",artist:"A & B",album:"Álbum",duration:120)
        job.artists=["A","B"];job.albumArtist="A";job.trackNumber=4;job.discNumber=2
        let params=Dictionary(uniqueKeysWithValues:job.parameters.map{($0.name,$0.value ?? "")})
        XCTAssertEqual(params["albumArtist"],"A")
        XCTAssertEqual(params["trackNumber"],"4")
        XCTAssertEqual(params["discNumber"],"2")
        let artists=try JSONDecoder().decode([String].self,from:Data(try XCTUnwrap(params["artists"]).utf8))
        XCTAssertEqual(artists,["A","B"])
        var receipt:[String:JSONValue]=["id":.string(job.id),"title":.string("Tema"),"artist":.string("A & B"),"album":.string("Álbum"),"artists":.array([.string("A"),.string("B")]),"albumArtist":.string("A"),"trackNumber":.number(4),"discNumber":.number(2),"metadataVersion":.number(1),"duration":.number(120),"visible":.bool(false),"sources":.object(["128":.string("r2:music/test.mp3")])]
        XCTAssertTrue(job.matchesReceipt(.object(receipt)))
        receipt.removeValue(forKey:"artists")
        XCTAssertFalse(job.matchesReceipt(.object(receipt)))
        let roundtrip=try JSONDecoder().decode(ImportJob.self,from:JSONEncoder().encode(job))
        XCTAssertEqual(roundtrip,job)
    }
    func testDuplicateUsesStructuredArtistsDurationAndAlbum() {
        var job=ImportJob(title:"Canción",artist:"A & B",album:"Álbum",duration:120)
        job.artists=["A","B"]
        var row=Track(id:UUID().uuidString,title:"Cancion",artist:"B & A",album:"Album",duration:121)
        row.artists=["B","A"]
        XCTAssertEqual(job.duplicate(in:[row])?.id,row.id)
        row.duration=124;XCTAssertNil(job.duplicate(in:[row]))
        row.duration=120;row.album="Otra edición";XCTAssertNil(job.duplicate(in:[row]))
        row.album="Album";row.artists=["A"];XCTAssertNil(job.duplicate(in:[row]))
    }
    func testRawIndexMetadataSurvivesRoundtrip() throws {
        var metadata=TrackAudioMetadata()
        metadata.merge(.object(["isrc":.string("TEST"),"extra":.object(["flag":.bool(true)])]),preserveRaw:true)
        let decoded=try JSONDecoder().decode(TrackAudioMetadata.self,from:JSONEncoder().encode(metadata))
        XCTAssertEqual(decoded.rawMetadata?["isrc"]?.string,"TEST")
        XCTAssertEqual(decoded.rawMetadata?["extra"]?["flag"].bool,true)
    }
    func testSingleTrackDefaultAndAmbiguousArtistReview() {
        var job=ImportJob(title:"Tema",artist:"AC/DC",album:"Sencillos",duration:120)
        XCTAssertTrue(job.needsArtistReview)
        var queue=ImportQueue();queue.jobs=[job]
        XCTAssertNil(queue.next())
        job.artistReviewed=true;queue.jobs=[job]
        XCTAssertEqual(queue.next(),0)
        XCTAssertEqual(job.resolvedTrackNumber,1)
        XCTAssertEqual(job.artistNames,["AC/DC"])
    }
}
