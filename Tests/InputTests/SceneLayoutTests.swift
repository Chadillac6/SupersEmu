import XCTest
import SwiftUI

final class SceneLayoutTests: XCTestCase {
    func testUsableBoundsAndSafeInsetsAreReportedSeparately() {
        let insets = EdgeInsets(top: 62, leading: 3, bottom: 34, trailing: 9)
        let geometry = SceneGeometry(usableSize: CGSize(width: 390, height: 760), safeAreaInsets: insets)

        XCTAssertEqual(geometry.usableBounds, CGRect(x: 0, y: 0, width: 390, height: 760))
        XCTAssertEqual(geometry.safeAreaInsets, insets)
    }

    func testWidthAndHeightCapacityAreIndependent() {
        let cases: [(CGSize, Bool, Bool)] = [
            (CGSize(width: 390, height: 740), true, false),
            (CGSize(width: 700, height: 340), false, true),
            (CGSize(width: 460, height: 400), true, true),
            (CGSize(width: 600, height: 480), false, false),
            (CGSize(width: 599, height: 479), true, true),
            (CGSize(width: 744, height: 1133), false, false),
            (CGSize(width: 620, height: 620), false, false),
            (.zero, false, false)
        ]
        for (size, narrow, short) in cases {
            let capacity = SceneGeometry(usableSize: size).capacity
            XCTAssertEqual(capacity.isNarrow, narrow, "\(size)")
            XCTAssertEqual(capacity.isShort, short, "\(size)")
        }
    }

    func testConventionalPlayerChromeUsesSceneSizeClasses() {
        let portrait = SceneGeometry(horizontalSizeClass: .compact, verticalSizeClass: .regular)
        XCTAssertTrue(portrait.usesCompactPlayerChrome)
        XCTAssertTrue(portrait.usesPortraitTouchControls)

        let landscape = SceneGeometry(horizontalSizeClass: .compact, verticalSizeClass: .compact)
        XCTAssertTrue(landscape.usesCompactPlayerChrome)
        XCTAssertFalse(landscape.usesPortraitTouchControls)

        let tablet = SceneGeometry(horizontalSizeClass: .regular, verticalSizeClass: .regular)
        XCTAssertFalse(tablet.usesCompactPlayerChrome)
        XCTAssertFalse(tablet.usesPortraitTouchControls)
    }

    func testOnlyOuterBlocksGameLaunch() {
        XCTAssertFalse(ScenePosture.outer.allowsGameLaunch)
        XCTAssertTrue(ScenePosture.unfoldedVertical.allowsGameLaunch)
        XCTAssertTrue(ScenePosture.unfoldedHorizontal.allowsGameLaunch)
        XCTAssertTrue(ScenePosture.unknown.allowsGameLaunch)
    }

    #if DEBUG
    func testPostureInjectionDoesNotInferPostureFromGeometry() {
        XCTAssertEqual(ScenePosture.injected(from: "outer"), .outer)
        XCTAssertEqual(ScenePosture.injected(from: "vertical"), .unfoldedVertical)
        XCTAssertEqual(ScenePosture.injected(from: "horizontal"), .unfoldedHorizontal)
        XCTAssertEqual(ScenePosture.injected(from: nil), .unknown)
        XCTAssertEqual(ScenePosture.injected(from: "invalid"), .unknown)
    }
    #endif
}
