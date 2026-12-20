import XCTest
@testable import NoiseCore
final class HomeRecentsTests:XCTestCase{
    func testActualCollectionOriginDeduplicatesAndLegacyFallback(){
        let a=Track(id:"a",title:"A",artist:"Artist",duration:10),b=Track(id:"b",title:"B",artist:"Artist",duration:10),c=Track(id:"c",title:"C",artist:"Artist",duration:10)
        var recent=HomeRecents()
        XCTAssertTrue(recent.record(.init(id:a.id,route:"playlist:p")))
        XCTAssertFalse(recent.record(.init(id:a.id,route:"playlist:p")))
        XCTAssertTrue(recent.record(.init(id:b.id,route:"playlist:p")))
        XCTAssertTrue(recent.record(.init(id:c.id,route:"album:removed")))
        let list=[a.id:a,b.id:b,c.id:c]
        let cards=recent.cards(legacy:[a.id],track:{list[$0]},collection:{key in
            key=="playlist:p" ? RecentCard(id:key,kind:.playlist,title:"Playlist",subtitle:"2 canciones",track:a):nil
        })
        XCTAssertEqual(cards.map(\.id),["song:c","playlist:p"])
        XCTAssertTrue(recent.record(.init(id:a.id)))
        XCTAssertEqual(recent.cards(legacy:[],track:{list[$0]},collection:{_ in nil}).first?.id,"song:a")
    }
    func testSnapshotPreservesAlbumOriginAndOldSnapshotDecodes()throws{
        let saved=PlaybackSnapshot(trackIDs:["a"],index:0,position:3,shuffle:false,repeatMode:"off",volume:1,originAlbum:"album")
        let data=try JSONEncoder().encode(saved)
        XCTAssertEqual(try JSONDecoder().decode(PlaybackSnapshot.self,from:data).originAlbum,"album")
        var old=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any]);old.removeValue(forKey:"originAlbum")
        XCTAssertNil(try JSONDecoder().decode(PlaybackSnapshot.self,from:JSONSerialization.data(withJSONObject:old)).originAlbum)
    }
}
