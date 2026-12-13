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
        XCTAssertTrue(ScenePosture.halfFolded.allowsGameLaunch)
        XCTAssertTrue(ScenePosture.unknown.allowsGameLaunch)
        XCTAssertTrue(ScenePosture.halfFolded.isUnfolded)
        XCTAssertTrue(ScenePosture.halfFolded.isHalfFolded)
        XCTAssertTrue(ScenePosture.halfFolded.isDuoDevice)
        XCTAssertFalse(ScenePosture.unknown.isDuoDevice)
    }

    func testHalfFoldedPolicyNeverAffectsOrdinaryDevicesOrOuter() {
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .unknown, enabled: false))
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .unknown, enabled: true))
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .outer, enabled: false))
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .outer, enabled: true))

        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .unfoldedVertical, enabled: false))
        XCTAssertTrue(HalfFoldedLayout.isActive(posture: .unfoldedVertical, enabled: true))
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: .unfoldedHorizontal, enabled: false))
        XCTAssertTrue(HalfFoldedLayout.isActive(posture: .unfoldedHorizontal, enabled: true))

        XCTAssertTrue(HalfFoldedLayout.isActive(posture: .halfFolded, enabled: false))
        XCTAssertTrue(HalfFoldedLayout.isActive(posture: .halfFolded, enabled: true))

        for posture in [ScenePosture.unfoldedVertical, .unfoldedHorizontal, .halfFolded] {
            XCTAssertFalse(HalfFoldedLayout.isActive(posture: posture, enabled: true, duoMode: .off))
            XCTAssertFalse(HalfFoldedLayout.isActive(posture: posture, enabled: false, duoMode: .off))
        }
    }

    func testHalfFoldedMetricsSplitsAroundPhysicalMidpointAndPreservesSafeAreas() {
        let insets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        let usable = CGSize(width: 744, height: 1040)
        let metrics = HalfFoldedLayout.Metrics.compute(usableSize: usable, safeAreaInsets: insets)

        XCTAssertEqual(metrics.topHeight + metrics.hingeClearance + metrics.bottomHeight, usable.height, accuracy: 0.001)
        XCTAssertEqual(metrics.hingeClearance, HalfFoldedLayout.defaultHingeClearance)
        // Physical center is (1040 + 59 + 34) / 2 = 566.5; in usable coords that is 566.5 - 59 = 507.5.
        XCTAssertEqual(metrics.topHeight + metrics.hingeClearance / 2, 507.5, accuracy: 0.001)
        XCTAssertEqual(metrics.safeAreaInsets, insets)

        let zero = HalfFoldedLayout.Metrics.compute(usableSize: .zero, safeAreaInsets: insets)
        XCTAssertEqual(zero.topHeight, 0)
        XCTAssertEqual(zero.hingeClearance, 0)
        XCTAssertEqual(zero.bottomHeight, 0)
    }

    func testDuoHomeLayoutResolvesPerPosture() {
        let outer = DuoHomeLayout.resolve(posture: .outer, geometry: SceneGeometry(usableSize: CGSize(width: 390, height: 760)))
        XCTAssertFalse(outer.usesSplitHero)
        XCTAssertFalse(outer.usesSideBySideDetail)
        XCTAssertEqual(outer.fixedColumnCount, 3)

        let vertical = DuoHomeLayout.resolve(posture: .unfoldedVertical, geometry: SceneGeometry(usableSize: CGSize(width: 744, height: 1040)))
        XCTAssertTrue(vertical.usesSplitHero)
        XCTAssertTrue(vertical.usesSideBySideDetail)
        XCTAssertEqual(vertical.fixedColumnCount, 4)

        let horizontal = DuoHomeLayout.resolve(posture: .unfoldedHorizontal, geometry: SceneGeometry(usableSize: CGSize(width: 1040, height: 744)))
        XCTAssertTrue(horizontal.usesSplitHero)
        XCTAssertTrue(horizontal.usesSideBySideDetail)
        XCTAssertEqual(horizontal.fixedColumnCount, 6)
        XCTAssertLessThan(horizontal.heroHeight, vertical.heroHeight)

        let ordinaryPhone = DuoHomeLayout.resolve(posture: .unknown, geometry: SceneGeometry(usableSize: CGSize(width: 390, height: 760)))
        XCTAssertFalse(ordinaryPhone.usesSplitHero)
        XCTAssertFalse(ordinaryPhone.usesSideBySideDetail)
        XCTAssertNil(ordinaryPhone.fixedColumnCount)
    }

    func testWideUnknownHomeLayoutMatchesUnfoldedLayout() {
        let portrait = SceneGeometry(usableSize: CGSize(width: 600, height: 744))
        let landscape = SceneGeometry(usableSize: CGSize(width: 744, height: 460))

        let vertical = DuoHomeLayout.resolve(posture: .unknown, geometry: portrait)
        XCTAssertEqual(vertical, DuoHomeLayout.resolve(posture: .unfoldedVertical, geometry: portrait))
        XCTAssertTrue(vertical.usesSplitHero)
        XCTAssertTrue(vertical.usesSideBySideDetail)
        XCTAssertEqual(vertical.fixedColumnCount, 4)

        let horizontal = DuoHomeLayout.resolve(posture: .unknown, geometry: landscape)
        XCTAssertEqual(horizontal, DuoHomeLayout.resolve(posture: .unfoldedHorizontal, geometry: landscape))
        XCTAssertTrue(horizontal.usesSplitHero)
        XCTAssertTrue(horizontal.usesSideBySideDetail)
        XCTAssertEqual(horizontal.fixedColumnCount, 6)
    }

    #if DEBUG
    func testPostureInjectionDoesNotInferPostureFromGeometry() {
        XCTAssertEqual(ScenePosture.injected(from: "outer"), .outer)
        XCTAssertEqual(ScenePosture.injected(from: "vertical"), .unfoldedVertical)
        XCTAssertEqual(ScenePosture.injected(from: "horizontal"), .unfoldedHorizontal)
        XCTAssertEqual(ScenePosture.injected(from: "half"), .halfFolded)
        XCTAssertEqual(ScenePosture.injected(from: "half-folded"), .halfFolded)
        XCTAssertEqual(ScenePosture.injected(from: "half_folded"), .halfFolded)
        XCTAssertEqual(ScenePosture.injected(from: "HALF"), .halfFolded)
        XCTAssertEqual(ScenePosture.injected(from: nil), .unknown)
        XCTAssertEqual(ScenePosture.injected(from: "invalid"), .unknown)
    }
    #endif
}
