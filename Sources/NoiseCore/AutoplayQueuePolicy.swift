import Foundation

/// Radio is independent of shuffle: shuffle changes an explicit collection's
/// ordering, not whether a solitary track gets suitable recommendations.
public enum AutoplayQueuePolicy{
    public static let target=16
    public static func needed(enabled:Bool,flow:Bool,repeatOff:Bool,moments:Bool,
                              manualUpcoming:Bool,playableUpcoming:Int)->Int{
        guard (enabled || flow),repeatOff,!moments,(!manualUpcoming || flow) else{return 0}
        guard playableUpcoming<=5 else{return 0}
        return max(0,target-max(0,playableUpcoming))
    }
    public static func individualSelection(contextIsIndividual:Bool,wholeCollection:Bool,playlist:Bool)->Bool{
        contextIsIndividual && !wholeCollection && !playlist
    }
}
