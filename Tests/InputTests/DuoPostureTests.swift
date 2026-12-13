import XCTest

final class DuoPostureTests: XCTestCase {
    private let outer = CGSize(width: 390, height: 844)
    private let innerPortrait = CGSize(width: 620, height: 720)
    private let innerLandscape = CGSize(width: 720, height: 620)

    func testActiveFoldEngagesHalfFoldedLayoutWithoutASizeChange() {
        var detector = DuoPostureDetector(machineIdentifier: "iPhone19,4")
        for (hasActiveFold, expected) in [(false, ScenePosture.unfoldedVertical),
                                          (true, .halfFolded), (false, .unfoldedVertical)] {
            let posture = detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                            isPhoneIdiom: true, hasActiveFold: hasActiveFold)
            XCTAssertEqual(posture, expected)
            XCTAssertEqual(HalfFoldedLayout.isActive(posture: posture, enabled: false), hasActiveFold)
            XCTAssertTrue(HalfFoldedLayout.isActive(posture: posture, enabled: true))
        }
    }

    func testActiveFoldRespectsDuoModeAndApplicationScene() {
        var detector = DuoPostureDetector(machineIdentifier: "iPhone19,4")
        let disabled = detector.evaluate(mode: .off, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true, hasActiveFold: true)
        XCTAssertEqual(disabled, .unknown)
        XCTAssertFalse(HalfFoldedLayout.isActive(posture: disabled, enabled: true, duoMode: .off))
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true, isApplicationScene: false, hasActiveFold: true),
                       .unfoldedVertical)
    }

    func testAutoRecognizesInnerScreenOnFirstLaunchAndRemembersItWhenFolded() {
        var detector = DuoPostureDetector()
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true), .unfoldedVertical)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerLandscape, screenSize: innerPortrait,
                                         isPhoneIdiom: true), .unfoldedHorizontal)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                         isPhoneIdiom: true), .outer)
    }

    func testAutoRecognizesFoldedScreenImmediatelyAfterRelaunchOnDetectedHardware() {
        var detector = DuoPostureDetector(detectedDuoHardware: true)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                         isPhoneIdiom: true), .outer)
    }

    func testAutoInfersDuoFromDistinctOuterAndExpandedDisplayMetrics() {
        var detector = DuoPostureDetector()
        let narrow = CGSize(width: 370, height: 800)
        let expanded = CGSize(width: 470, height: 744)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: narrow, screenSize: narrow,
                                         isPhoneIdiom: true), .unknown)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: expanded, screenSize: expanded,
                                         isPhoneIdiom: true), .unfoldedVertical)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: narrow, screenSize: narrow,
                                         isPhoneIdiom: true), .outer)
    }

    func testAutoDoesNotClassifyConventionalPhonesOrTheirResizedScenes() {
        for phone in [outer, CGSize(width: 430, height: 932)] {
            var detector = DuoPostureDetector()
            let landscape = CGSize(width: phone.height, height: phone.width)
            for (scene, screen) in [(phone, phone), (landscape, landscape), (innerPortrait, phone)] {
                XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: scene, screenSize: screen,
                                                 isPhoneIdiom: true), .unknown)
            }
        }
    }

    func testAutoDoesNotClassifyIPadsInFullScreenOrSplitView() {
        var detector = DuoPostureDetector()
        let tablet = CGSize(width: 834, height: 1194)
        for scene in [tablet, outer, innerLandscape] {
            XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: scene, screenSize: tablet,
                                             isPhoneIdiom: false), .unknown)
        }
    }

    func testAutoRecognizesIPhoneMachineWithInnerDisplayOrPadIdiom() {
        for isPadIdiom in [false, true] {
            var detector = DuoPostureDetector(machineIdentifier: "iPhone99,1")
            XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                             isPhoneIdiom: false, isPadIdiom: isPadIdiom), .unfoldedVertical)
            XCTAssertTrue(detector.detectedDuoHardware)
        }

        var detector = DuoPostureDetector(machineIdentifier: "iPhone99,1")
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                         isPhoneIdiom: false, isPadIdiom: true), .outer)
    }

    func testAutoRecognizesKnownDuoMachineOnFirstLaunchWithOuterSizedDisplay() {
        let reportedScreen = CGSize(width: 667, height: 375)
        var detector = DuoPostureDetector(machineIdentifier: "iPhone19,4")
        XCTAssertTrue(detector.detectedDuoHardware)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: reportedScreen, screenSize: reportedScreen,
                                         isPhoneIdiom: true), .outer)
        XCTAssertEqual(detector.evaluate(mode: .off, sceneSize: reportedScreen, screenSize: reportedScreen,
                                         isPhoneIdiom: true), .unknown)
    }

    func testAutoRecognizesCrossIdiomBackingScreenTransitionsInEitherOrder() {
        var opening = DuoPostureDetector()
        XCTAssertEqual(opening.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                        isPhoneIdiom: true), .unknown)
        XCTAssertEqual(opening.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                        isPhoneIdiom: false, isPadIdiom: true), .unfoldedVertical)
        XCTAssertEqual(opening.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                        isPhoneIdiom: true), .outer)

        var closing = DuoPostureDetector()
        XCTAssertEqual(closing.evaluate(mode: .auto, sceneSize: innerLandscape, screenSize: innerLandscape,
                                        isPhoneIdiom: false, isPadIdiom: true), .unknown)
        XCTAssertEqual(closing.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                        isPhoneIdiom: true), .outer)
    }

    func testAutoKeepsOrdinaryIPhoneAndIPadMachinesUnknownWithConstantScreen() {
        var phone = DuoPostureDetector(machineIdentifier: "iPhone16,1")
        for scene in [outer, innerLandscape] {
            XCTAssertEqual(phone.evaluate(mode: .auto, sceneSize: scene, screenSize: outer,
                                          isPhoneIdiom: true), .unknown)
        }

        var pad = DuoPostureDetector(machineIdentifier: "iPad16,3")
        for scene in [innerPortrait, outer, innerLandscape] {
            XCTAssertEqual(pad.evaluate(mode: .auto, sceneSize: scene, screenSize: innerPortrait,
                                         isPhoneIdiom: false, isPadIdiom: true), .unknown)
        }
        XCTAssertEqual(pad.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                     isPhoneIdiom: true), .unknown)
    }

    func testAutoDoesNotRecordNonApplicationScreenMetrics() {
        var detector = DuoPostureDetector(machineIdentifier: "iPhone16,1")
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true, isApplicationScene: false), .unknown)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: outer, screenSize: outer,
                                         isPhoneIdiom: true), .unknown)
    }

    func testEnabledClassifiesLiveSceneEvenWithUnexpectedIdiomAndScreen() {
        var detector = DuoPostureDetector()
        for (scene, posture) in [(outer, ScenePosture.outer), (innerPortrait, .unfoldedVertical),
                                 (innerLandscape, .unfoldedHorizontal)] {
            XCTAssertEqual(detector.evaluate(mode: .enabled, sceneSize: scene, screenSize: outer,
                                             isPhoneIdiom: false), posture)
        }
        XCTAssertEqual(detector.evaluate(mode: .enabled, sceneSize: .zero, screenSize: innerPortrait,
                                         isPhoneIdiom: false), .unfoldedVertical)
    }

    func testUnusableGeometryRemainsUnknown() {
        var detector = DuoPostureDetector()
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: .zero, screenSize: .zero,
                                         isPhoneIdiom: true), .unknown)
        XCTAssertEqual(detector.evaluate(mode: .enabled, sceneSize: CGSize(width: -1, height: 620),
                                         screenSize: CGSize(width: CGFloat.infinity, height: 620),
                                         isPhoneIdiom: true), .unknown)
    }

    func testOffDisablesClassificationEvenAfterHardwareDetection() {
        var detector = DuoPostureDetector()
        XCTAssertEqual(detector.evaluate(mode: .off, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true), .unknown)
        XCTAssertEqual(detector.evaluate(mode: .auto, sceneSize: innerPortrait, screenSize: innerPortrait,
                                         isPhoneIdiom: true), .unfoldedVertical)
        XCTAssertEqual(detector.evaluate(mode: .off, sceneSize: outer, screenSize: outer,
                                         isPhoneIdiom: true), .unknown)
    }

    func testDebugOverridePrecedenceAndReleaseBehavior() {
        var detector = DuoPostureDetector()
        for mode in DuoMode.allCases {
            let posture = detector.evaluate(mode: mode, debugOverride: "horizontal", sceneSize: outer,
                                            screenSize: outer, isPhoneIdiom: true)
            #if DEBUG
            XCTAssertEqual(posture, .unfoldedHorizontal, "\(mode)")
            #else
            XCTAssertEqual(posture, mode == .enabled ? .outer : .unknown, "\(mode)")
            #endif
        }
        XCTAssertEqual(detector.evaluate(mode: .enabled, debugOverride: "invalid", sceneSize: outer,
                                         screenSize: outer, isPhoneIdiom: true), .outer)
    }

    func testDisplayDiagnosticsSummarizesCopyableValues() {
        let diagnostics = DisplayDiagnostics(posture: .unfoldedVertical, mode: .enabled, machineIdentifier: "iPhone99,1",
                                             userInterfaceIdiom: "phone", screenBounds: innerPortrait,
                                             sceneSize: CGSize(width: 610.5, height: 701))
        XCTAssertEqual(diagnostics.summaryText, """
        Posture: unfoldedVertical (Enabled)
        hw.machine: iPhone99,1
        userInterfaceIdiom: phone
        UIScreen.bounds: 620 × 720 pt
        Scene size: 610.5 × 701 pt
        """)
    }
}
