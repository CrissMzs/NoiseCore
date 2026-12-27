import XCTest
@testable import NoiseCore

final class ArtistDiscographyTests:XCTestCase{
    func testReleaseKindsDontConfusePartialAlbumsWithSingles(){
        XCTAssertEqual(ArtistReleaseKind.classify(type:"single",title:"Release",count:5,spotify:true),.ep)
        XCTAssertEqual(ArtistReleaseKind.classify(type:"single",title:"Release",count:5),.single)
        XCTAssertEqual(ArtistReleaseKind.classify(type:nil,title:"Release - EP",count:nil),.ep)
        XCTAssertEqual(ArtistReleaseKind.classify(type:"album",title:"Release",count:1),.album)
        let track=Track(id:"one",title:"One",artist:"Artist",album:"Release",duration:120)
        let local=ArtistLibrary.groups([track])
        XCTAssertEqual(local.first.map(ArtistReleaseKind.local),.unknown)
    }
    func testMetadataDiscographyMergesLocalAndRemoteWithoutDroppingMissingAlbums()throws{
        var track=Track(id:"local",title:"Track",artist:"Artist",album:"Édition",duration:100)
        track.year=2022
        let local=ArtistLibrary.groups([track])
        func release(_ id:Int,_ title:String,_ type:String,_ year:String)throws->StoreItem{
            try XCTUnwrap(StoreItem(.object(["id":.number(Double(id)),"title":.string(title),
                "artist":.object(["name":.string("Artist"),"id":.number(123)]),
                "release_date":.string(year),"record_type":.string(type),"nb_tracks":.number(8)]),kind:.album))
        }
        let match=try release(1,"Edition","album","2022-01-01")
        let missing=try release(2,"New","ep","2025-01-01")
        let cards=ArtistReleaseCard.merge(local:local,remote:[match,missing,missing],artist:"Artist")
        XCTAssertEqual(cards.map(\.title),["New","Edition"])
        XCTAssertEqual(cards.map(\.kind),[.ep,.album])
        XCTAssertEqual(cards.last?.local?.tracks.first?.id,"local")
        XCTAssertEqual(cards.last?.remote?.id,"d1")
        XCTAssertEqual(cards.first?.remote?.artistIDs,["d123"])
    }
    func testLegacyTrackCacheDecodesOptionalReleaseFields()throws{
        let track=Track(id:"local",title:"Track",artist:"Artist",duration:100)
        let decoded=try JSONDecoder().decode(Track.self,from:JSONEncoder().encode(track))
        XCTAssertNil(decoded.releaseType)
        XCTAssertNil(decoded.releaseTrackCount)
    }
    func testTelegramDisplaySeparatesUnreconciledFilesFromExpectedCount(){
        let summary=TelegramReceiptSummary(fileIDs:Array(1...51).map{Int32($0)},expected:17)
        XCTAssertEqual(summary.excessFiles,34)
        XCTAssertFalse(summary.label.contains("51/17"))
        let repeated=TelegramReceiptSummary(fileIDs:[1,1,2],expected:2)
        XCTAssertEqual(repeated.uniqueFiles,2)
        XCTAssertEqual(repeated.duplicateMessages,1)
        XCTAssertEqual(repeated.excessFiles,0)
    }
    func testLatestKeyboardAndTrackMenusAreNotAttentionPrompts(){
        let old=TelegramCallback(message:1,label:"Confirmar",data:"a")
        let track=TelegramCallback(message:2,label:"0:02:00 | Sample",data:"b")
        let bulk=TelegramCallback(message:2,label:"GET ALL",data:"c")
        let menu=TelegramPromptPresentation([old,track,bulk])
        XCTAssertTrue(menu.trackMenu)
        XCTAssertFalse(menu.needsAttention)
        let prompt=TelegramPromptPresentation([track,bulk,TelegramCallback(message:3,label:"Continuar",data:"d")])
        XCTAssertTrue(prompt.needsAttention)
        XCTAssertEqual(prompt.options,["Continuar"])
    }
}
