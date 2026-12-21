import XCTest
@testable import NoiseCore
final class AppearancePaletteTests:XCTestCase{
    func testContrastAndOLED(){
        for main:UInt32 in [0,0xffffff,0x00ff00,0x8263ca,0xff0000,0x0000ff] {
            for dark in [false,true]{
                let p=AppearancePalette(main:main,dark:dark)
                for surface in [p.background,p.panel,p.soft,p.selected,p.onAccent] {
                    XCTAssertGreaterThanOrEqual(AppearancePalette.contrast(p.accent,surface),4.5)
                }
            }
            let oled=AppearancePalette(main:main,dark:true,oled:true,dynamic:true)
            XCTAssertEqual(oled.background,0)
            XCTAssertEqual(oled.panel,0)
            XCTAssertGreaterThanOrEqual(AppearancePalette.contrast(oled.accent,oled.selected),4.5)
        }
    }
    func testNeutralFallsBackToChromaticSecondary(){
        let p=AppearancePalette(main:0x888888,secondary:0xff0000,dark:false,dynamic:true)
        XCTAssertEqual(p.accent,AppearancePalette(main:0xff0000,dark:false).accent)
    }
}
