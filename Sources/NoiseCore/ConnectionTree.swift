import Foundation

public struct ConnectionTree:Sendable{
    public struct Node:Identifiable,Sendable{
        public var id:String{connection.id}
        public let connection:DiscoveryGraph.Connection
        public let parent:String
        public let level:Int
    }
    public let root:Track
    public let rootID:String
    public let nodes:[Node]
    public init(graph:DiscoveryGraph,root:Track,universe:Bool=false){
        self.root=root
        let rootID=DiscoveryGraph.creditedArtists(root).first ?? root.id
        self.rootID=rootID
        let first=graph.connections(anchor:root,limit:7)
        var seen=Set(first.map(\.id));seen.insert(rootID)
        var result=first.map{Node(connection:$0,parent:rootID,level:1)}
        // The source app uses round-robin branches to keep one large artist
        // network from occupying the entire second/third ring.
        func ring(parents:[Node],cap:Int,level:Int,maxPerParent:Int)->[Node]{
            var branches=parents.map{graph.connections(anchor:$0.connection.track,limit:min(400,maxPerParent*parents.count),excluding:seen)}
            var used=Array(repeating:0,count:parents.count),out:[Node]=[]
            var exhausted=Set<Int>()
            while out.count<cap && !Task.isCancelled{
                var progress=false
                for i in branches.indices where used[i]<maxPerParent && !exhausted.contains(i){
                    while let first=branches[i].first,seen.contains(first.id){branches[i].removeFirst()}
                    guard !branches[i].isEmpty else{exhausted.insert(i);continue}
                    let connection=branches[i].removeFirst()
                    seen.insert(connection.id);used[i]+=1
                    out.append(Node(connection:connection,parent:parents[i].id,level:level))
                    progress=true
                    if out.count>=cap{break}
                }
                if !progress{break}
            }
            return out
        }
        let second=ring(parents:result,cap:49,level:2,maxPerParent:7)
        result+=second
        if universe{result+=ring(parents:second,cap:343,level:3,maxPerParent:7)}
        nodes=result
    }
}
