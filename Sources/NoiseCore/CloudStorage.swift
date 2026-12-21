import Foundation

/// Read-only metrics from the same Worker and owner-only SQL RPC used by Nøise.
public struct BucketUsage:Equatable,Sendable{
    public static let standardReference:Int64=10_000_000_000
    public static let groups=["audio","covers","artists","pending","other"]
    public private(set) var bytes:Int64=0
    public private(set) var standardBytes:Int64=0
    public private(set) var objects:Int64=0
    public private(set) var totals:[String:Int64]=Dictionary(uniqueKeysWithValues:BucketUsage.groups.map{($0,0)})
    public init(){}
    private static func count(_ value:JSONValue)throws->Int64{
        guard case .number(let n)=value,n.isFinite,n>=0,n<=9_007_199_254_740_991,let v=Int64(exactly:n)else{throw NoiseError.invalidResponse}
        return v
    }
    public mutating func append(_ page:JSONValue)throws->String?{
        let b=try Self.count(page["bytes"]),standard=try Self.count(page["standardBytes"]),n=try Self.count(page["objects"])
        let components=try Self.groups.map{try Self.count(page["totals"][$0])}
        guard standard<=b,components.reduce(0,+)==b,bytes+b<=9_007_199_254_740_991,objects+n<=9_007_199_254_740_991 else{throw NoiseError.invalidResponse}
        guard page.object?["cursor"] != nil else{throw NoiseError.invalidResponse}
        let cursor:String?
        if page["cursor"] == .null{cursor=nil}
        else if let c=page["cursor"].string,!c.isEmpty,c.count<16384{cursor=c}
        else{throw NoiseError.invalidResponse}
        bytes+=b;standardBytes+=standard;objects+=n
        for (key,num) in zip(Self.groups,components){totals[key,default:0]+=num}
        return cursor
    }
    public func average(songCount:Int)->Double?{
        let size=["audio","covers","artists"].reduce(Int64(0)){$0+(totals[$1] ?? 0)}
        guard songCount>0,size>0 else{return nil}
        return Double(size)/Double(songCount)
    }
}
public struct DatabaseUsage:Equatable,Sendable{
    public static let reference:Int64=500_000_000
    public struct Table:Identifiable,Equatable,Sendable{
        public var id:String{name}
        public let name:String
        public let bytes:Int64
        public let rows:Int64
        public let deadRows:Int64
    }
    public let bytes,connections,maxConnections,users,activeUsers,libraries:Int64
    public let measuredAt:String
    public let tables:[Table]
    public init(_ raw:JSONValue)throws{
        func number(_ value:JSONValue)throws->Int64{
            guard case .number(let n)=value,n>=0,n<=9_007_199_254_740_991,let v=Int64(exactly:n)else{throw NoiseError.invalidResponse};return v
        }
        guard raw["version"].number==1,let date=raw["measured_at"].string,!date.isEmpty,let tableRows=raw["tables"].array else{throw NoiseError.invalidResponse}
        measuredAt=date
        bytes=try number(raw["database_bytes"]);connections=try number(raw["connections"]);maxConnections=try number(raw["max_connections"])
        users=try number(raw["registered_users"]);activeUsers=try number(raw["signed_in_30d"]);libraries=try number(raw["libraries"])
        var seen=Set<String>()
        tables=tableRows.prefix(50).compactMap{row in
            guard let name=row["name"].string,!name.isEmpty,seen.insert(name).inserted,
                  let bytes=try? number(row["total_bytes"]),let rows=try? number(row["estimated_rows"]),let dead=try? number(row["estimated_dead_rows"])else{return nil}
            return Table(name:name,bytes:bytes,rows:rows,deadRows:dead)
        }
    }
}
public struct BucketProjection:Equatable,Sendable{
    public let totalBytes:Double
    public let addedSongs:Double?
    public let billableGB:Double
    public let classA,classB:Double
    public let referenceCost,futureReferenceCost:Double
    /// Formula and parameters preserved from the audited PWA 4.2.12, not a
    /// live billing quote. No Cloudflare billing credentials are needed.
    public init?(usage:BucketUsage,songCount:Int,bySongs:Bool,increase:Double,operationsA:Double,operationsB:Double){
        guard increase.isFinite,increase>=0,increase<=(bySongs ? 10_000_000:100_000),operationsA.isFinite,operationsA>=0,operationsA<=1e12,operationsB.isFinite,operationsB>=0,operationsB<=1e12 else{return nil}
        let avg=usage.average(songCount:songCount)
        if bySongs{
            guard let avg else{return nil}
            addedSongs=floor(increase);totalBytes=Double(usage.standardBytes)+floor(increase)*avg
        }else{
            addedSongs=avg.map{floor(increase*1e9/$0)};totalBytes=Double(usage.standardBytes)+increase*1e9
        }
        billableGB=max(0,ceil(totalBytes/1e9)-10)
        classA=max(0,ceil(operationsA/1e6)-1)*4.5
        classB=max(0,ceil(operationsB/1e6)-10)*0.36
        referenceCost=billableGB*0.015+classA+classB
        futureReferenceCost=billableGB*0.0185+classA+classB
    }
}
