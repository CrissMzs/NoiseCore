import Foundation
import SwiftUI
import NoiseCore

@MainActor
final class FriendActivityCoordinator:ObservableObject{
    @Published private(set) var sharing=false
    @Published private(set) var live=false
    @Published private(set) var activities:[FriendActivity]=[]
    @Published private(set) var notices:[FriendNotice]=[]
    @Published private(set) var liked=Set<String>()
    @Published private(set) var recentTracks:[String:[String]]=[:]
    @Published private(set) var error:String?
    private weak var model:AppModel?
    private var epoch=UUID(),socketReady=false
    private var uid:String?
    private var loop:Task<Void,Never>?,snapshotTask:Task<Void,Never>?,publishTask:Task<Void,Never>?,recentTask:Task<Void,Never>?
    private var published:FriendPublication?,attempted:FriendPublication?
    private var lastRetry=Date.distantPast,failures=0
    private var forcePublish=false
    private var latestActivity:[String:Date]=[:]
    @Published private var dismissed=Set<String>()
    var unread:Int{notices.filter{$0.read==nil && !dismissed.contains($0.id)}.count}
    var visibleNotices:[FriendNotice]{notices.filter{!dismissed.contains($0.id)}}
    func bind(_ model:AppModel){self.model=model}
    func start(){
        guard loop==nil,let model,let uid=model.account?.id,!model.isOffline else{return}
        self.uid=uid
        // Do not disclose listening on a new installation until this user
        // explicitly enables the preference (web device preferences may differ).
        sharing=(try? model.store.read(Bool.self,name:"social-share")) ?? false
        dismissed=Set((try? model.store.read([String].self,name:"social-dismissed")) ?? [])
        loop=Task{[weak self] in
            while !Task.isCancelled{
                guard let self,self.model?.account?.id==uid else{return}
                self.tick()
                let active=self.sharing && self.model?.player.wantsLocalPlayback==true
                let visible=self.model?.windowVisible==true
                let delay=active ? (visible ? 600:1200):(visible ? 1500:4000)
                do{try await Task.sleep(for:.milliseconds(delay),tolerance:.milliseconds(visible ? 100:300))}catch{return}
            }
        }
    }
    func stop(){
        epoch=UUID();loop?.cancel();loop=nil;snapshotTask?.cancel();snapshotTask=nil;publishTask?.cancel();publishTask=nil;recentTask?.cancel();recentTask=nil
        uid=nil;sharing=false;live=false;socketReady=false;activities=[];notices=[];liked=[];recentTracks=[:];published=nil;attempted=nil;latestActivity=[:];dismissed=[];error=nil
        lastRetry = .distantPast;failures=0;forcePublish=false
    }
    func connected(){
        socketReady=true;lastRetry = .distantPast;forcePublish=true;refresh()
    }
    func disconnected(){
        socketReady=false;epoch=UUID();snapshotTask?.cancel();snapshotTask=nil;publishTask?.cancel();publishTask=nil;recentTask?.cancel();recentTask=nil;live=false;activities=[];latestActivity=[:];liked=[];recentTracks=[:]
        // Keep the publication identity for a pause/stop on reconnect.
        forcePublish=true
    }
    func setSharing(_ value:Bool){
        guard let model,model.account?.id==uid,!model.isOffline else{return}
        do{try model.store.write(value,name:"social-share");sharing=value;tick()}
        catch{self.error=error.localizedDescription}
    }
    func refresh(){
        guard socketReady,snapshotTask==nil,let model,let uid,let client=model.socialClient,!model.isOffline else{return}
        let epoch=self.epoch
        snapshotTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==epoch{self.snapshotTask=nil}}
            do{
                let value=try await client.friendActivity(expectedUID:uid)
                guard self.epoch==epoch,!Task.isCancelled,model.account?.id==uid else{return}
                for item in value.activities{merge(item)}
                for item in value.notices{merge(item)}
                liked.formUnion(value.liked)
                live=true;error=nil;failures=0;forcePublish=true
                if case .person=model.route{refreshRecentTracks()}
            }catch{
                if self.epoch==epoch{live=false;self.error=error.localizedDescription;lastRetry=Date().addingTimeInterval(30)}
            }
        }
    }
    func refreshRecentTracks(){
        guard live,recentTask==nil,let model,let uid,let client=model.socialClient,!model.isOffline else{return}
        let friends=Set(model.socialDirectory?.friends.map(\.id) ?? [])
        guard !friends.isEmpty else{recentTracks=[:];return}
        let epoch=self.epoch
        recentTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==epoch{self.recentTask=nil}}
            do{
                let value=try await client.friendRecentTracks(friends:friends,expectedUID:uid)
                guard self.epoch==epoch,!Task.isCancelled,model.account?.id==uid else{return}
                let current=Set(model.socialDirectory?.friends.map(\.id) ?? [])
                let filtered=value.filter{current.contains($0.key)}
                if recentTracks != filtered{recentTracks=filtered}
            }catch{
                // Optional profile activity must not break live playback or likes.
            }
        }
    }
    func signal(table:String,row:JSONValue){
        guard let uid else{return}
        if table=="noise_social_activity",let value=FriendActivity(row),value.id != uid{merge(value)}
        else if table=="noise_social_notifications",let value=FriendNotice(row,uid:uid){
            if value.read==nil,!notices.contains(where:{$0.id==value.id}) {
                model?.inbox.notify(.likes,value.sender+" le dio like a tu canción.",id:value.id)
            }
            merge(value)
        }
    }
    private func merge(_ value:FriendActivity){
        if let newest=latestActivity[value.id],value.updated<newest{return}
        guard latestActivity[value.id] != nil || latestActivity.count<2048 else{return}
        latestActivity[value.id]=value.updated
        if let index=activities.firstIndex(where:{$0.id==value.id}){
            if activities[index].updated<=value.updated,activities[index] != value{activities[index]=value}
        }else if activities.count<2048{activities.append(value)}
    }
    private func merge(_ value:FriendNotice){
        if let index=notices.firstIndex(where:{$0.id==value.id}){
            if notices[index].read != nil && value.read==nil{return}
            if notices[index] != value{notices[index]=value}
        }else{notices.append(value)}
        let ordered=Array(notices.sorted{$0.created>$1.created}.prefix(100))
        if ordered != notices{notices=ordered}
    }
    func active(_ id:String)->FriendActivity?{
        guard live,model?.socialDirectory?.friends.contains(where:{$0.id==id})==true else{return nil}
        return activities.first{$0.id==id && $0.active()}
    }
    private func tick(){
        let now=Date()
        let expired=activities.filter{!$0.active(at:now)}
        if !expired.isEmpty{activities.removeAll{!$0.active(at:now)}}
        let current=Set(activities.map(\.listenID))
        if !liked.isSubset(of:current){liked.formIntersection(current)}
        guard socketReady,now>=lastRetry,let model,let uid,let client=model.socialClient,!model.isOffline else{return}
        if !live{refresh();return}
        guard publishTask==nil,model.shareAvailable,model.remoteDeviceLabel==nil else{return}
        let p=model.player
        let value:DeviceTransport?
        if sharing,let track=p.track,!track.isLocal,track.visible != false,UUID(uuidString:track.id) != nil,!p.loading,!p.remoteDisplay{
            value=p.deviceTransport
        }else{value=nil}
        guard let next=FriendPublication.next(transport:value,previous:sharing ? published:(attempted ?? published),force:forcePublish)else{forcePublish=false;return}
        let epoch=self.epoch;forcePublish=false;attempted=next
        publishTask=Task{[weak self] in
            guard let self else{return}
            defer{if self.epoch==epoch{self.publishTask=nil}}
            do{
                try await client.publishFriendActivity(next,expectedUID:uid)
                guard self.epoch==epoch else{return}
                published=next;failures=0
            }catch{
                guard self.epoch==epoch else{return}
                if let e=error as? NoiseError,case .remote(let code)=e,[400,403,404].contains(code){published=next;return}
                failures=min(failures+1,6);lastRetry=Date().addingTimeInterval(min(60,1.5*pow(2,Double(failures-1))));forcePublish=true
            }
        }
    }
    func like(_ activity:FriendActivity)async{
        guard live,active(activity.id)?.listenID==activity.listenID,!liked.contains(activity.listenID),let model,let uid,let client=model.socialClient else{return}
        let epoch=self.epoch;liked.insert(activity.listenID)
        do{try await client.likeFriendActivity(activity,expectedUID:uid)}
        catch{if self.epoch==epoch{liked.remove(activity.listenID);self.error=error.localizedDescription}}
    }
    func read(_ id:String,dismiss:Bool=false)async{
        guard let model,let uid,let client=model.socialClient,let item=notices.first(where:{$0.id==id})else{return}
        let epoch=self.epoch
        do{
            if item.read==nil{
                guard live else{return}
                try await client.readFriendNotices([id],expectedUID:uid)
                guard self.epoch==epoch else{return}
                if let index=notices.firstIndex(where:{$0.id==id}){notices[index].read=Date()}
            }
            if dismiss{
                var next=Array(dismissed.filter{$0 != id});next.append(id)
                let rows=Array(next.suffix(500))
                try model.store.write(rows,name:"social-dismissed");dismissed=Set(rows)
            }
        }catch{if self.epoch==epoch{self.error=error.localizedDescription}}
    }
}
