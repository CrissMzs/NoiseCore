import Foundation

/// Serialize whole-file snapshots without accumulating an unbounded backlog
/// of large previous versions when the player or statistics update rapidly.
/// The lock protects only the pending work, never encoding or filesystem I/O.
public final class LatestStateWriter:@unchecked Sendable{
    private let queue=DispatchQueue(label:"noise.state-writer",qos:.utility)
    private let lock=NSLock()
    private var pending:[String:@Sendable ()->Void]=[:]
    private var order:[String]=[]
    private var scheduled=false
    public init(){}
    public func enqueue(key:String,operation:@escaping @Sendable ()->Void){
        lock.lock()
        if pending[key]==nil{order.append(key)}
        pending[key]=operation
        let launch = !scheduled
        if launch{scheduled=true;queue.async{[self] in drain()}}
        lock.unlock()
    }
    private func drain(){
        while true{
            lock.lock()
            guard !order.isEmpty else{scheduled=false;lock.unlock();return}
            let key=order.removeFirst(),operation=pending.removeValue(forKey:key)
            lock.unlock()
            operation?()
        }
    }
    /// Called only at a process/account boundary, after the owner stops
    /// enqueuing changes. Pending snapshots are drained before returning.
    public func finish(){queue.sync{}}
}
