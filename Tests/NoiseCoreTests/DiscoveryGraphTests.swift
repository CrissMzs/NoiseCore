import XCTest
@testable import NoiseCore
final class DiscoveryGraphTests:XCTestCase{
    private func song(_ id:String,_ artist:String,_ genre:String,_ language:String="es",artists:[String]?=nil)->Track{
        var t=Track(id:id,title:id,artist:artist,album:"Álbum",duration:180,sources:["128":"test.mp3"])
        t.genres=[genre];t.artists=artists
        var metadata=TrackAudioMetadata();metadata.language=language;t.audioMetadata=metadata
        return t
    }
    func testRadioMusicalRootAndArtistCap(){
        let root=song("root","A","perreo"),unrelated=song("other","B","banda")
        let matching=(0..<12).map{song("a\($0)","A","perreo")}+(0..<8).map{song("b\($0)","C","perreo")}
        let graph=DiscoveryGraph(catalog:[root,unrelated]+matching)
        let result=graph.autoplay(anchor:root,stats:[],favorites:["other"],recent:["other"],playlists:[],limit:16,random:{0})
        XCTAssertFalse(result.isEmpty)
        XCTAssertFalse(result.contains{$0.id=="other" || $0.id=="root"})
        XCTAssertLessThanOrEqual(result.filter{$0.artist=="A"}.count,4)
        XCTAssertLessThanOrEqual(result.filter{$0.artist=="C"}.count,4)
        XCTAssertEqual(Set(result.map(\.id)).count,result.count)
    }
    func testEnglishTrapDoesNotBecomeLatinTrap(){
        let root=song("root","A","hip hop","en"),english=song("english","B","hip hop","en"),spanish=song("spanish","C","hip hop","es")
        let graph=DiscoveryGraph(catalog:[root,english,spanish])
        let result=graph.autoplay(anchor:root,stats:[],favorites:["spanish"],recent:[],playlists:[],random:{0})
        XCTAssertFalse(result.contains{$0.id=="spanish"})
    }
    func testFlowContinuityAndConnectionPrimaryCredit(){
        let root=song("root","A","indie rock"),related=song("other","B","indie rock"),wrong=song("wrong","C","banda"),collab=song("duet","A","indie rock",artists:["A","D"]),primary=song("main","D","indie rock")
        let graph=DiscoveryGraph(catalog:[root,related,wrong,collab,primary])
        let results=graph.flow(stats:[],favorites:["wrong"],recent:[],playlists:[],seeds:[root],blocked:["duet"],limit:8,random:{0})
        XCTAssertTrue(results.contains{$0.id=="other"})
        XCTAssertFalse(results.contains{$0.id=="wrong" || $0.id=="root" || $0.id=="duet"})
        let connections=graph.connections(anchor:root)
        XCTAssertEqual(connections.first(where:{$0.id=="d"})?.track.id,"main")
    }
    func testConnectionTreeUsesUniqueArtistsAndBoundedRings(){
        let root=song("root","Root","indie rock")
        let catalog=[root]+(0..<60).map{song("track\($0)","Artist \($0)","indie rock")}
        let tree=ConnectionTree(graph:DiscoveryGraph(catalog:catalog),root:root,universe:true)
        XCTAssertEqual(tree.nodes.filter{$0.level==1}.count,7)
        XCTAssertLessThanOrEqual(tree.nodes.filter{$0.level==2}.count,49)
        XCTAssertLessThanOrEqual(tree.nodes.filter{$0.level==3}.count,343)
        XCTAssertEqual(Set(tree.nodes.map(\.id)).count,tree.nodes.count)
        XCTAssertTrue(Dictionary(grouping:tree.nodes,by:{$0.parent}).values.allSatisfy{$0.count<=7})
        let parents=Dictionary(uniqueKeysWithValues:tree.nodes.map{($0.id,$0.level)})
        for node in tree.nodes{
            XCTAssertNotEqual(node.id,tree.rootID)
            XCTAssertEqual(node.level==1 ? 0:(parents[node.parent] ?? -1),node.level-1)
        }
    }
    func testSelectionUsesRepresentativeArtistAndDoesNotFillWithUnrelatedFavorites(){
        let own=(0..<9).map{song("own\($0)","Root","indie rock","en")}
        let discoveries=(0..<12).map{song("other\($0)","Related \($0)","indie rock","en")}
        let wrong=song("wrong","Root","banda","es"),favorite=song("favorite","Unrelated","banda","es")
        let graph=DiscoveryGraph(catalog:own+discoveries+[wrong,favorite])
        let selected=graph.selection(artist:"Root",stats:[],favorites:["favorite","wrong"],limit:12,random:{0})
        XCTAssertEqual(selected.count,12)
        XCTAssertFalse(selected.contains{$0.id=="wrong" || $0.id=="favorite"})
        XCTAssertEqual(Set(selected.map(\.id)).count,selected.count)
        XCTAssertTrue(selected.prefix(3).allSatisfy{$0.artist=="Root"})
        XCTAssertNotEqual(selected[3].artist,"Root")
        XCTAssertTrue(graph.selection(artist:"Unknown",stats:[],favorites:[],random:{0}).isEmpty)
    }
    func testSelectionCanBeShortAndDoesNotInventMusic(){
        let own=song("one","Root","hip hop","en"),other=song("two","Different","hip hop","es")
        let graph=DiscoveryGraph(catalog:[own,other])
        XCTAssertEqual(graph.selection(artist:"Root",stats:[],favorites:["two"],random:{0}).map(\.id),["one"])
    }
    func testSnapshotCompatibility()throws{
        let data=Data(#"{"trackIDs":["one"],"index":0,"position":0,"shuffle":false,"repeatMode":"off","volume":0.5}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(PlaybackSnapshot.self,from:data).automaticIDs)
    }
}
