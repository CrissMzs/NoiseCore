import Foundation

public enum PlaylistReorder {
    /// Replays a complete draft without deleting references added by a different
    /// client or resurrecting removed references. Newly added slots remain fixed.
    public static func merge(current:[String],desired:[String])->[String] {
        guard !desired.isEmpty,desired.count<=999 else { return current }
        let available=Dictionary(current.map{($0,1)},uniquingKeysWith:+)
        var remaining=available
        var retained:[String]=[]
        for id in desired where (remaining[id] ?? 0)>0 {
            retained.append(id)
            remaining[id,default:0]-=1
        }
        var slots=Dictionary(retained.map{($0,1)},uniquingKeysWith:+)
        var cursor=0
        return current.map { id in
            guard (slots[id] ?? 0)>0 else { return id }
            slots[id,default:0]-=1
            let next=retained[cursor];cursor+=1
            return next
        }
    }
}
