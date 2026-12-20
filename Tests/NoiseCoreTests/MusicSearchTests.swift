import XCTest
@testable import NoiseCore

final class MusicSearchTests:XCTestCase{
    private func song(_ id:String,title:String,artist:String="Artist",album:String="Album",genres:[String]=[])->Track{
        var t=Track(id:id,title:title,artist:artist,album:album,duration:40)
        t.genres=genres;return t
    }
    func testSearchWindowGrowsInFortyItemSteps(){
        XCTAssertEqual(SearchWindow.initial,40)
        XCTAssertTrue(SearchWindow.more(40,counts:[0,20,41,0]))
        XCTAssertFalse(SearchWindow.more(40,counts:[40,10,0]))
        XCTAssertEqual(SearchWindow.next(40),80)
    }
    func testExactRankAndAccentPunctuationNormalization(){
        let a=song("a",title:"Song",artist:"Beyoncé")
        let b=song("b",title:"Beyoncé",artist:"Other")
        let c=song("c",title:"Beyonce Live",artist:"Artist")
        let index=MusicSearchIndex([a,c,b])
        XCTAssertEqual(index.search("beyonce").map(\.id),["b","a","c"])
        XCTAssertEqual(MusicSearchQuery.normalize("  DÉJÀ—Vu!! "),"deja vu")
    }
    func testNoFuzzyWhenExactExistsAndAdjacentTransposition(){
        let a=song("a",title:"Beyoncé"),b=song("b",title:"Beyoncee")
        let index=MusicSearchIndex([a,b])
        XCTAssertEqual(index.search("beynoce").map(\.id),["a"])
        XCTAssertEqual(index.search("beyonce").map(\.id),["a","b"])
        XCTAssertTrue(index.search("beynoce",allowed:["b"]).isEmpty)
        XCTAssertTrue(index.search("12").isEmpty)
    }
    func testWordsAcrossFieldsTagsAndSourceGeneration(){
        var a=song("a",title:"First",artist:"Luna",album:"Blue",genres:["Indie"])
        a.tags=["Dream"]
        let prior=MusicSearchIndex([a])
        XCTAssertEqual(prior.search("luna dream").map(\.id),["a"])
        a.tags=["Night"]
        let current=MusicSearchIndex([a],previous:prior)
        XCTAssertTrue(current.search("dream").isEmpty)
        XCTAssertEqual(current.search("blue night").map(\.id),["a"])
    }
    func testGenreDeduplicationAndExactFeaturedArtist(){
        var a=song("a",title:"Song",artist:"Luna",genres:["Bólsa","Bolsa","Rock"])
        a.artists=["Luna","Other"]
        let b=song("b",title:"Track",artist:"Artist",album:"Luna",genres:["Rock"])
        let groups=SearchCollection.groups([a,b],kind:.genre)
        XCTAssertEqual(groups.first(where:{$0.key=="bolsa"})?.tracks.count,1)
        XCTAssertEqual(groups.first(where:{$0.key=="rock"})?.tracks.count,2)
        let mixed=SearchCollection.groups([a,b],kind:.album)+SearchCollection.groups([a,b],kind:.artist)
        XCTAssertEqual(SearchCollection.featured("luna",groups:mixed)?.kind,.artist)
    }
}
