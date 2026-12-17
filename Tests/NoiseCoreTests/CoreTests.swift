import XCTest
@testable import NoiseCore

final class CoreTests: XCTestCase {
    let songID = "e1071752-7b74-4d08-bc7d-4a4c0578d1ce"
    let otherID = "bf77d4fc-3bbf-4091-acc7-5f7ee987bb48"
    func testConfigurationValidation() throws {
        let config = Deployment(supabaseUrl: " https://example.supabase.co/ ", supabaseKey: "sb_publishable_example", workerUrl: "https://example.workers.dev", ownerId: songID)
        XCTAssertEqual(try config.validated().supabaseUrl, "https://example.supabase.co")
        XCTAssertEqual(try Deployment.importJSON(JSONEncoder().encode(config)).ownerId, songID)
        var invalid = config
        invalid.supabaseKey = "sb_secret_private"
        XCTAssertThrowsError(try invalid.validated())
        invalid = config; invalid.workerUrl = "http://example.workers.dev"
        XCTAssertThrowsError(try invalid.validated())
        invalid.workerUrl = "https://example.workers.dev?token=abc"
        XCTAssertThrowsError(try invalid.validated())
        XCTAssertTrue(config.validatesSignedURL(URL(string: "https://example.workers.dev/audio?sig=test")!))
        XCTAssertFalse(config.validatesSignedURL(URL(string: "https://evil.example/audio?sig=test")!))
        XCTAssertFalse(config.validatesSignedURL(URL(string: "https://example.workers.dev/other?sig=test")!))
    }
    func testCatalogPaginationDeduplicatesAndPrefers128() throws {
        var accumulator = CatalogAccumulator()
        func row(_ quality: String, _ visible: Bool = true) -> JSONValue {
            .object(["id": .string(songID), "title": .string("Canción"), "artist": .string("Artista"),
                     "duration": .number(210), "quality": .string(quality), "visible": .bool(visible),
                     "sources": .object([quality: .string("r2:music/uploads/\(songID).mp3")])])
        }
        XCTAssertEqual(try accumulator.append(.object(["tracks": .array([row("original")]), "cursor": .string("next"),
              "genreIndex": .object([songID: .array([.string("Pop")])])])), "next")
        XCTAssertNil(try accumulator.append(.object(["tracks": .array([row("128"), row("original", false)]), "cursor": .null])))
        XCTAssertEqual(accumulator.tracks.count, 1)
        XCTAssertEqual(accumulator.tracks.first?.quality, "128")
        XCTAssertEqual(accumulator.tracks.first?.genres, ["Pop"])
        XCTAssertTrue(accumulator.tracks[0].matches("cancion artista"))
        XCTAssertThrowsError(try accumulator.append(.object(["tracks": .array([]), "cursor": .string("next")])))
    }
    func testMergePreservesRemoteFieldsAndOperationsAreIdempotent() {
        let raw = JSONValue.object(["playlists": .array([.object([
            "id": .string("p1"), "name": .string("Original"), "tracks": .array([.string(songID)]),
            "cover": .string("r2j:cover"), "mix": .object(["enabled": .bool(true)]),
            "isPublic": .bool(true), "visibilityUpdatedAt": .number(100),
            "libraryOrder": .object(["pinned": .bool(true), "pinAt": .number(1)])
        ])]), "favorites": .array([]), "bookmarks": .array([.string("untouched")])])
        var snapshot = LibrarySnapshot(raw: raw)
        let operation = LibraryOperation(.addTrack, target: "p1", text: otherID)
        snapshot.apply(operation); snapshot.apply(operation)
        XCTAssertEqual(snapshot.playlists.first?.trackIDs, [songID, otherID])
        XCTAssertEqual(snapshot.playlists.first?.raw["mix"], raw["playlists"].array?.first?["mix"])
        XCTAssertEqual(snapshot.raw["bookmarks"], raw["bookmarks"])
        snapshot.apply(LibraryOperation(.renamePlaylist, target: "p1", text: "Nuevo"))
        XCTAssertEqual(snapshot.playlists.first?.name, "Nuevo")
        XCTAssertTrue(snapshot.playlists.first?.isPublic == true)
        XCTAssertTrue(snapshot.playlists.first?.pinned == true)
        snapshot.apply(LibraryOperation(.favorite, target: songID, flag: true))
        snapshot.apply(LibraryOperation(.favorite, target: songID, flag: true))
        XCTAssertEqual(snapshot.favorites, [songID])
        snapshot.apply(LibraryOperation(.visibility, target: "p1", flag: false, created: 90))
        XCTAssertTrue(snapshot.playlists.first?.isPublic == true)
        snapshot.apply(LibraryOperation(.visibility, target: "p1", flag: false, created: 101))
        snapshot.apply(LibraryOperation(.visibility, target: "p1", flag: true, created: 100))
        XCTAssertFalse(snapshot.playlists.first?.isPublic == true)
        XCTAssertEqual(snapshot.playlists.first?.raw["visibilityUpdatedAt"].number, 101)
    }
    func testJournalKeepsEditsMadeWhileSyncIsInFlight() throws {
        var journal = LibraryJournal()
        let first = LibraryOperation(.favorite, target: songID, flag: true)
        let second = LibraryOperation(.favorite, target: otherID, flag: true)
        journal.pending = [first, second]
        var applied = LibrarySnapshot(); applied.apply(first)
        journal.acknowledge([first.id], remote: applied)
        XCTAssertEqual(journal.pending, [second])
        XCTAssertEqual(journal.view.favorites, [songID, otherID])
        let restored = try JSONDecoder().decode(LibraryJournal.self, from: JSONEncoder().encode(journal))
        XCTAssertEqual(restored.view, journal.view)
    }
    func testPlaylistPinsAndRecency() {
        var snapshot = LibrarySnapshot()
        for i in 0..<5 {
            snapshot.apply(LibraryOperation(.createPlaylist,target:"p"+String(i),text:"Playlist "+String(i)))
            snapshot.apply(LibraryOperation(.pin,target:"p"+String(i),flag:true,created:Double(i+1)))
        }
        XCTAssertEqual(snapshot.playlists.filter(\.pinned).count,4)
        snapshot.apply(LibraryOperation(.played,target:"p0",created:100))
        snapshot.apply(LibraryOperation(.played,target:"p0",created:90))
        XCTAssertEqual(snapshot.playlists.first?.lastPlayed,100)
        snapshot.apply(LibraryOperation(.pin,target:"p0",flag:false,created:10))
        XCTAssertEqual(snapshot.playlists.filter(\.pinned).count,3)
        snapshot.apply(LibraryOperation(.pin,target:"p4",flag:true,created:11))
        XCTAssertEqual(snapshot.playlists.filter(\.pinned).count,4)
    }
    func testLyricsTimingAndOffsets() {
        let lines = LyricsDocument.parse("[offset:200]\n[00:04.50][01:02.345]Hola\n[00:01]Inicio\n[00:65.00]Inválida")
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].time, 1.2, accuracy: 0.0001)
        XCTAssertEqual(lines[1].time, 4.7, accuracy: 0.0001)
        XCTAssertEqual(lines[2].time, 62.545, accuracy: 0.0001)
        let doc = LyricsDocument(lines: lines)
        XCTAssertNil(doc.activeIndex(at: 0))
        XCTAssertEqual(doc.activeIndex(at: 5), 1)
    }
    func testTransitionMarksRespectFiveSecondFloor() {
        let previous = MixPlan(.object(["duration": .number(5), "inOffset": .number(34)]))
        let window = previous.window(outDuration: 180, inDuration: 180)
        XCTAssertEqual(window.inStart, 34)
        XCTAssertEqual(previous.incomingFloor(window), 39)
        let next = MixPlan(.object(["duration": .number(5), "outOffset": .number(136)]))
        XCTAssertEqual(next.window(outDuration: 180, inDuration: 180).outStart, 39)
        XCTAssertTrue(next.canFollow(previous: previous, previousDuration: 180, currentDuration: 180, nextDuration: 180))
        let tooEarly = MixPlan(.object(["duration": .number(5), "outOffset": .number(137)]))
        XCTAssertFalse(tooEarly.canFollow(previous: previous, previousDuration: 180, currentDuration: 180, nextDuration: 180))
    }
    func testMixRateAndCurve() {
        let mix = MixPlan(.object(["inRate": .number(1.8), "outRate": .number(0.2), "duration": .number(50)]))
        XCTAssertEqual(mix.duration, 25); XCTAssertEqual(mix.inRate, 1.25); XCTAssertEqual(mix.outRate, 0.75)
        XCTAssertEqual(MixPlan.curveValue(mix.inVolume, at: 0.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(MixPlan.sourceElapsed(rate: 1.25, hold: 2, recovery: 2, elapsed: 4), 4.75, accuracy: 0.001)
    }
    func testOfflineNamespacesAndAtomicJournal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let c = Deployment(supabaseUrl: "https://a.example", supabaseKey: "sb_publishable_key", workerUrl: "https://b.example", ownerId: songID)
        let a = OfflineStore.scoped(root: root, deployment: c, userID: songID)
        let b = OfflineStore.scoped(root: root, deployment: c, userID: otherID)
        XCTAssertNotEqual(a.root, b.root)
        var journal = LibraryJournal(); journal.pending = [LibraryOperation(.favorite, target: songID, flag: true)]
        try a.write(journal, name: "library")
        XCTAssertEqual(try a.read(LibraryJournal.self, name: "library")?.view.favorites, [songID])
        XCTAssertNil(try b.read(LibraryJournal.self, name: "library"))
    }
}
