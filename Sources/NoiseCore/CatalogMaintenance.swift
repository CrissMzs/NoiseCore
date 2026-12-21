import Foundation

public struct CatalogPrivileges: Equatable, Sendable {
    public let owner: Bool
    public let deleteTracks: Bool
    public init(_ value: JSONValue) {
        owner = value["admin"].bool == true
        deleteTracks = owner || (value["role"].string == "moderator" && (value["permissions"].array ?? []).contains(.string("delete_tracks")))
    }
}

/// Existing /metadata contract. It does not accept a title edit; do not
/// display an editable title that silently fails to persist.
public struct CatalogMetadataEdit: Equatable, Sendable {
    public var artist: String
    public var artists: [String]
    public var albumArtist: String
    public var album: String
    public var trackNumber: Int
    public var discNumber: Int
    public init(_ track: Track) {
        artist=track.artist
        artists=track.artists.flatMap{ $0.isEmpty ? nil:$0 } ?? [track.artist]
        albumArtist=track.albumArtist ?? artists[0]
        album=track.albumLabel
        trackNumber=track.trackNumber ?? 0
        discNumber=track.discNumber ?? 1
    }
    public var request: JSONValue? {
        func clean(_ s:String)->String { s.trimmingCharacters(in:.whitespacesAndNewlines) }
        let names=artists.map(clean)
        let text=[clean(artist),clean(albumArtist),clean(album)]+names
        guard (1...12).contains(names.count), text.allSatisfy({ !$0.isEmpty && $0.utf16.count<=120 }),
              (0...999).contains(trackNumber),(1...999).contains(discNumber) else { return nil }
        let value:JSONValue = .object(["artist":.string(clean(artist)), "artists":.array(names.map(JSONValue.string)),
                                      "albumArtist":.string(clean(albumArtist)), "album":.string(clean(album)),
                                      "trackNumber":.number(Double(trackNumber)), "discNumber":.number(Double(discNumber))])
        // Avoid predictable 1.8 KB R2 metadata failures for unusually long artist lists.
        guard let bytes=try? JSONEncoder().encode(value),bytes.count<1300 else { return nil }
        return value
    }
}
