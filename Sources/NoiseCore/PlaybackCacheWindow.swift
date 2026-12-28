import Foundation

/// Positions in the real playback order, not the library or playlist order.
/// This bounds temporary storage to the current song and two on either side.
public struct PlaybackCacheWindow: Equatable, Sendable {
    public let current:Int?
    public let previous:[Int]
    public let next:[Int]

    public init(count:Int,index:Int,repeatAll:Bool=false){
        guard count>0,index>=0,index<count else{
            current=nil;previous=[];next=[];return
        }
        current=index
        // No imaginary history at the start of the queue.
        previous=Array((max(0,index-2)..<index).reversed())
        let remaining=count-index-1
        var forward=Array((index+1)..<(index+1+min(2,remaining)))
        // Repeat-all has real upcoming tracks at the front, but does not invent
        // previous tracks when the queue starts. Manual next still works in repeat-one.
        if repeatAll,forward.count<2,index>0 {
            forward += Array(0..<min(index,2-forward.count))
        }
        next=forward
    }

    /// Protect current, history and lookahead. A repeated occurrence of an
    /// index only occupies one cache slot.
    public var retained:[Int]{
        guard let current else{return []}
        var seen=Set<Int>()
        return (Array(previous.reversed())+[current]+next).filter{seen.insert($0).inserted}
    }

    /// The next two are the most time-sensitive transfers. Keep a complete
    /// copy of the currently streaming song as well, for immediate back/seek.
    public func priority(currentFirst:Bool=false)->[Int]{
        guard let current else{return []}
        var seen=Set<Int>()
        return (currentFirst ? [current]+next+previous:next+[current]+previous).filter{seen.insert($0).inserted}
    }
}
