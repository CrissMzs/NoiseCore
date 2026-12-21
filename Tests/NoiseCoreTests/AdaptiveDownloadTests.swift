import XCTest
@testable import NoiseCore

final class AdaptiveDownloadTests:XCTestCase {
    func testLegacyPreferencesAndResourceLimits() throws {
        var prefs=try JSONDecoder().decode(OfflinePreferences.self,from:Data(#"{"downloadQuality":"96","streamQuality":"128","lowConsumption":false,"offlineOnly":true}"#.utf8))
        XCTAssertTrue(prefs.offlineOnly)
        XCTAssertEqual(prefs.capacity(memoryPressure:false,thermalPressure:false,lowPower:false),3)
        XCTAssertEqual(prefs.capacity(memoryPressure:false,thermalPressure:false,lowPower:true),2)
        XCTAssertEqual(prefs.capacity(memoryPressure:true,thermalPressure:false,lowPower:false),1)
        XCTAssertEqual(prefs.capacity(memoryPressure:false,thermalPressure:true,lowPower:false),1)
        prefs.adaptive=false
        XCTAssertEqual(prefs.capacity(memoryPressure:true,thermalPressure:true,lowPower:true),3)
    }
}
