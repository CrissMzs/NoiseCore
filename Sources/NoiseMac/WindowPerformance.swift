import SwiftUI
import AppKit

/// An occluded/minimized/closed window has no audience for decorative work.
/// Audio, downloads and account synchronization retain their process lifetime.
private struct NoiseVisualsActiveKey:EnvironmentKey{
    static let defaultValue=true
}
private struct NoiseWindowVisibleKey:EnvironmentKey{static let defaultValue=true}
// Static artwork should load as soon as the native window is shown,
// independently of occlusion notifications (which control animations).
private struct NoiseWindowContentActiveKey:EnvironmentKey{
    static let defaultValue=true
}
extension EnvironmentValues{
    var noiseWindowVisible:Bool{get{self[NoiseWindowVisibleKey.self]}set{self[NoiseWindowVisibleKey.self]=newValue}}
    var noiseWindowContentActive:Bool{
        get{self[NoiseWindowContentActiveKey.self]}
        set{self[NoiseWindowContentActiveKey.self]=newValue}
    }
    var noiseVisualsActive:Bool{
        get{self[NoiseVisualsActiveKey.self]}
        set{self[NoiseVisualsActiveKey.self]=newValue}
    }
}

/// Shared requests use one worker per artwork/size. Cancel the transfer when
/// its last consumer leaves; bound concurrent image decoding/network requests.
@MainActor
final class ArtworkWorkPool{
    private struct Job{
        let id:UUID
        let task:Task<NSImage?,Never>
        var users:Set<UUID>
    }
    private var jobs:[String:Job]=[:]
    private var active=0
    private var epoch=UUID()
    private var limit=3
    private var waiting:[(UUID,CheckedContinuation<Bool,Never>)]=[]

    func setLimit(_ value:Int){limit=max(1,value);drain()}
    func cancelAll(){
        // Do not leave canceled suspended-window jobs occupying slots in
        // the next window. Old workers may complete later, but they cannot
        // decrement the new generation or resume its continuations.
        epoch=UUID()
        for job in jobs.values{job.task.cancel()}
        jobs.removeAll()
        let abandoned=waiting
        waiting.removeAll()
        active=0
        for (_,continuation) in abandoned{continuation.resume(returning:false)}
    }
    private func drain(){
        while active<limit,!waiting.isEmpty{
            let next=waiting.removeFirst();active+=1;next.1.resume(returning:true)
        }
    }
    private func cancelWaiting(_ id:UUID){
        if let index=waiting.firstIndex(where:{$0.0==id}){
            let next=waiting.remove(at:index);next.1.resume(returning:false)
        }
    }
    private func acquire(_ generation:UUID)async->Bool{
        let id=UUID()
        return await withTaskCancellationHandler(operation:{
            await withCheckedContinuation{continuation in
                if Task.isCancelled || epoch != generation{continuation.resume(returning:false);return}
                waiting.append((id,continuation));drain()
            }
        },onCancel:{Task{@MainActor [weak self] in self?.cancelWaiting(id)}})
    }
    private func run(_ generation:UUID,_ operation:@escaping @MainActor ()async->NSImage?)async->NSImage?{
        guard await acquire(generation) else{return nil}
        defer{if epoch==generation{active-=1;drain()}}
        guard !Task.isCancelled,epoch==generation else{return nil}
        let result=await operation()
        return epoch==generation && !Task.isCancelled ? result:nil
    }
    private func leave(_ key:String,id:UUID,user:UUID){
        guard var job=jobs[key],job.id==id,job.users.remove(user) != nil else{return}
        if job.users.isEmpty{jobs[key]=nil;job.task.cancel()}
        else{jobs[key]=job}
    }
    func load(_ key:String,operation:@escaping @MainActor ()async->NSImage?)async->NSImage?{
        guard !Task.isCancelled else{return nil}
        let user=UUID(),job:Job
        if var existing=jobs[key],!existing.task.isCancelled{existing.users.insert(user);jobs[key]=existing;job=existing}
        else{
            let id=UUID(),generation=epoch
            let task=Task<NSImage?,Never>(priority:.utility){[weak self] in await self?.run(generation,operation)}
            job=Job(id:id,task:task,users:[user]);jobs[key]=job
        }
        return await withTaskCancellationHandler(operation:{
            let image=await job.task.value
            leave(key,id:job.id,user:user)
            return Task.isCancelled ? nil:image
        },onCancel:{Task{@MainActor [weak self] in self?.leave(key,id:job.id,user:user)}})
    }
}
