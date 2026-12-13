import XCTest
import SupersEmuKit

final class TouchControlSizingTests: XCTestCase {
    func testEveryIOSConsoleFitsUnfoldedBandsAndRetainsAllControls() {
        let cases: [(ScenePosture, CGSize, CGFloat)] = [
            (.unfoldedVertical, CGSize(width: 320, height: 630), 0.32),
            (.unfoldedVertical, CGSize(width: 600, height: 820), 0.32),
            (.unfoldedHorizontal, CGSize(width: 600, height: 290), 0.40),
            (.unfoldedHorizontal, CGSize(width: 820, height: 370), 0.40),
        ]
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for (posture, safeSize, maxHeightShare) in cases {
                let band = TouchControlSizing.unfoldedBand(layout: layout, posture: posture, availableSize: safeSize)
                XCTAssertGreaterThan(band.scale, 0)
                XCTAssertLessThanOrEqual(band.size.width, safeSize.width + 0.001)
                XCTAssertLessThanOrEqual(band.size.height, safeSize.height * maxHeightShare + 0.001)
                XCTAssertEqual(band.arrangesGroupsHorizontally, posture == .unfoldedHorizontal)
                let controls = band.groups.flatMap { $0.flatMap { $0.rows.flatMap { $0 } } }
                XCTAssertEqual(controls.sorted(), layout.controls.map(\.id).sorted(), "\(system), \(posture)")
            }
        }
    }

    func testUnmeasuredSceneReservesNoBand() {
        let band = TouchControlSizing.unfoldedBand(layout: .forSystem(.n64), posture: .unfoldedVertical,
                                                  availableSize: .zero)
        XCTAssertEqual(band.scale, 0)
        XCTAssertEqual(band.size, .zero)

        let halfBand = TouchControlSizing.halfFoldedBand(layout: .forSystem(.n64), availableSize: .zero)
        XCTAssertEqual(halfBand.scale, 0)
        XCTAssertEqual(halfBand.size, .zero)
    }

    func testEveryIOSConsoleFitsHalfFoldedLowerDeckAndRetainsAllControls() {
        let lowerDecks = [
            CGSize(width: 744, height: 460),
            CGSize(width: 1040, height: 300),
            CGSize(width: 744, height: 190),
        ]
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for deckSize in lowerDecks {
                let band = TouchControlSizing.halfFoldedBand(layout: layout, availableSize: deckSize)
                XCTAssertGreaterThan(band.scale, 0, "\(system), \(deckSize)")
                XCTAssertLessThanOrEqual(band.size.width, deckSize.width + 0.001, "\(system), \(deckSize)")
                XCTAssertLessThanOrEqual(band.size.height, deckSize.height + 0.001, "\(system), \(deckSize)")
                let controls = band.groups.flatMap { $0.flatMap { $0.rows.flatMap { $0 } } }
                XCTAssertEqual(controls.sorted(), layout.controls.map(\.id).sorted(), "\(system), \(deckSize)")
            }
        }
    }

    func testSNESPortraitScaleFits402PointWidth() {
        let requiredWidth = TouchControlSizing.requiredPortraitWidth(system: .snes)
        let scale = TouchControlSizing.portraitScale(availableWidth: 402, requiredWidth: requiredWidth)

        XCTAssertTrue((0.75...1.3).contains(scale))
        XCTAssertLessThanOrEqual(requiredWidth * scale, 402 - 24)
    }

    func testPortraitScaleCapsAt1Point3For750PointWidth() {
        let requiredWidth = TouchControlSizing.requiredPortraitWidth(system: .snes)

        XCTAssertEqual(TouchControlSizing.portraitScale(availableWidth: 750, requiredWidth: requiredWidth), 1.3)
    }

    func testPortraitControlsFitAllSystemsAt402Points() {
        for system in SystemID.allCases {
            let requiredWidth = TouchControlSizing.requiredPortraitWidth(system: system)
            let scale = TouchControlSizing.portraitScale(availableWidth: 402, requiredWidth: requiredWidth)

            XCTAssertTrue(
                requiredWidth * scale <= 402 - 24 + 0.001 || scale == 0.75,
                "\(system) controls should fit at 402 points or use the minimum scale"
            )
        }
    }
}
