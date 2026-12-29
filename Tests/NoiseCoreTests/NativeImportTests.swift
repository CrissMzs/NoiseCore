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
}
