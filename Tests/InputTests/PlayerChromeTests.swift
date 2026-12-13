import XCTest

final class PlayerChromeTests: XCTestCase {
    func testUnfoldedOverridesPreferenceAndPortOnlyWhenAPadIsConnected() {
        for posture in [ScenePosture.unfoldedVertical, .unfoldedHorizontal] {
            for preference in [false, true] {
                let noPad = PlayerChrome.resolve(controllerActive: false, hideWhenControllerConnected: preference,
                                                 hasTouchControls: true, posture: posture)
                XCTAssertTrue(noPad.showsTouchControls)
                XCTAssertFalse(noPad.isFullScreen)
                XCTAssertFalse(noPad.needsPlayerOneAssignment)
                XCTAssertTrue(noPad.usesEdgeToEdgeTouchBackdrop(posture: posture))
                for assignedToPlayerOne in [false, true] {
                    let connected = PlayerChrome.resolve(
                        controllerActive: assignedToPlayerOne, hideWhenControllerConnected: preference,
                        hasTouchControls: true, posture: posture, hasConnectedController: true)
                    XCTAssertFalse(connected.showsTouchControls)
                    XCTAssertTrue(connected.isFullScreen)
                    XCTAssertEqual(connected.needsPlayerOneAssignment, !assignedToPlayerOne)
                    XCTAssertFalse(connected.usesEdgeToEdgeTouchBackdrop(posture: posture))
                }
            }
        }
    }

    func testUnknownAndOuterPosturesIgnorePadsWithoutPlayerOneAssignment() {
        for posture in [ScenePosture.unknown, .outer] {
            let chrome = PlayerChrome.resolve(controllerActive: false, hideWhenControllerConnected: true,
                                              hasTouchControls: true, posture: posture, hasConnectedController: true)
            XCTAssertEqual(chrome, PlayerChrome(showsTouchControls: true, isFullScreen: false))
            XCTAssertFalse(chrome.usesEdgeToEdgeTouchBackdrop(posture: posture))
        }
    }

    func testHalfFoldedModeHidesTouchControlsWithAnyPhysicalController() {
        for (posture, enabled) in [(ScenePosture.halfFolded, false), (.unfoldedVertical, true), (.unfoldedHorizontal, true)] {
            let touchOnly = PlayerChrome.resolve(
                controllerActive: false, hideWhenControllerConnected: false,
                hasTouchControls: true, posture: posture, hasConnectedController: false,
                halfFoldedEnabled: enabled)
            XCTAssertTrue(touchOnly.isHalfFolded)
            XCTAssertTrue(touchOnly.showsTouchControls)
            XCTAssertFalse(touchOnly.isFullScreen)
            XCTAssertFalse(touchOnly.usesEdgeToEdgeTouchBackdrop(posture: posture))

            for assignedToPlayerOne in [false, true] {
                let withController = PlayerChrome.resolve(
                    controllerActive: assignedToPlayerOne, hideWhenControllerConnected: false,
                    hasTouchControls: true, posture: posture, hasConnectedController: true,
                    halfFoldedEnabled: enabled)
                XCTAssertTrue(withController.isHalfFolded)
                XCTAssertFalse(withController.showsTouchControls)
                XCTAssertTrue(withController.isFullScreen)
                XCTAssertEqual(withController.needsPlayerOneAssignment, !assignedToPlayerOne)
            }
        }
    }

    func testHalfFoldedSettingNeverActivatesOnUnknownOrOuterPostures() {
        for posture in [ScenePosture.unknown, .outer] {
            let chrome = PlayerChrome.resolve(
                controllerActive: false, hideWhenControllerConnected: true,
                hasTouchControls: true, posture: posture, hasConnectedController: false,
                halfFoldedEnabled: true)
            XCTAssertFalse(chrome.isHalfFolded)
            XCTAssertTrue(chrome.showsTouchControls)
        }
    }

    func testDuoModeOffDisablesHalfFoldedEvenWhenEnabled() {
        for posture in [ScenePosture.unfoldedVertical, .unfoldedHorizontal, .halfFolded] {
            let chrome = PlayerChrome.resolve(
                controllerActive: false, hideWhenControllerConnected: true,
                hasTouchControls: true, posture: posture, hasConnectedController: false,
                halfFoldedEnabled: true, duoMode: .off)
            XCTAssertFalse(chrome.isHalfFolded)
        }
    }

    func testResolveControllerAndSettingGoesFullScreen() {
        let chrome = PlayerChrome.resolve(controllerActive: true, hideWhenControllerConnected: true, hasTouchControls: true)
        XCTAssertEqual(chrome, PlayerChrome(showsTouchControls: false, isFullScreen: true))
    }

    func testResolveControllerWithSettingOffKeepsTouchControls() {
        let chrome = PlayerChrome.resolve(controllerActive: true, hideWhenControllerConnected: false, hasTouchControls: true)
        XCTAssertEqual(chrome, PlayerChrome(showsTouchControls: true, isFullScreen: false))
    }

    func testResolveNoControllerKeepsTouchControls() {
        let chrome = PlayerChrome.resolve(controllerActive: false, hideWhenControllerConnected: true, hasTouchControls: true)
        XCTAssertEqual(chrome, PlayerChrome(showsTouchControls: true, isFullScreen: false))
    }

    func testResolveWithoutTouchControlsIsAlwaysChromeless() {
        for controller in [true, false] {
            for setting in [true, false] {
                let chrome = PlayerChrome.resolve(controllerActive: controller,
                                                  hideWhenControllerConnected: setting,
                                                  hasTouchControls: false)
                XCTAssertEqual(chrome, PlayerChrome(showsTouchControls: false, isFullScreen: false))
            }
        }
    }

    func testOnlyPlayerOnePadHidesTouchControls() {
        var assignments = ControllerAssignments(portCount: 4)
        assignments.update(connectedIDs: ["pad"])
        let connected = PlayerChrome.resolve(
            controllerActive: assignments.slots[0] != nil,
            hideWhenControllerConnected: true, hasTouchControls: true)
        XCTAssertTrue(connected.isFullScreen)
        XCTAssertFalse(connected.showsTouchControls)

        assignments.assign("pad", to: 1)
        let playerTwoOnly = PlayerChrome.resolve(
            controllerActive: assignments.slots[0] != nil,
            hideWhenControllerConnected: true, hasTouchControls: true)
        XCTAssertFalse(playerTwoOnly.isFullScreen)
        XCTAssertTrue(playerTwoOnly.showsTouchControls)
    }

    @MainActor
    func testTopBarAutoHideRevealsThenHides() async throws {
        let autoHide = TopBarAutoHide(delay: .milliseconds(100))
        XCTAssertFalse(autoHide.isRevealed)
        autoHide.reveal()
        XCTAssertTrue(autoHide.isRevealed)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(autoHide.isRevealed)
    }

    @MainActor
    func testTopBarAutoHideSecondRevealRestartsTimer() async throws {
        let delay = Duration.milliseconds(600)
        let clock = ContinuousClock()
        let autoHide = TopBarAutoHide(delay: delay)
        let firstReveal = clock.now
        autoHide.reveal()
        try await Task.sleep(for: .milliseconds(400))
        let secondReveal = clock.now
        autoHide.reveal()  // restart: without this the bar would hide 600 ms after the first reveal
        try await Task.sleep(for: .milliseconds(400))
        let now = clock.now
        // Only meaningful between the first timer's deadline and the restarted one; a stalled runner can't tell.
        guard now - firstReveal > delay, now - secondReveal < delay else {
            throw XCTSkip("runner timing drifted past the check window")
        }
        XCTAssertTrue(autoHide.isRevealed)
        let deadline = clock.now + .seconds(5)
        while autoHide.isRevealed, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(autoHide.isRevealed)
    }

    @MainActor
    func testTopBarAutoHideToggle() {
        let autoHide = TopBarAutoHide(delay: .seconds(60))
        autoHide.toggle()
        XCTAssertTrue(autoHide.isRevealed)
        autoHide.toggle()
        XCTAssertFalse(autoHide.isRevealed)
    }

    @MainActor
    func testTopBarAutoHideCancelsPendingHide() async throws {
        let autoHide = TopBarAutoHide(delay: .milliseconds(100))
        autoHide.reveal()
        autoHide.hide()
        XCTAssertFalse(autoHide.isRevealed)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(autoHide.isRevealed)
    }

    @MainActor
    func testTopBarAutoHidePinnedStaysUpThenHidesAfterUnpin() async throws {
        let autoHide = TopBarAutoHide(delay: .milliseconds(100))
        autoHide.setPinned(true)
        XCTAssertTrue(autoHide.isRevealed)
        autoHide.hide()
        autoHide.reveal()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(autoHide.isRevealed, "a pinned bar ignores hide() and its timer")
        autoHide.setPinned(false)
        XCTAssertTrue(autoHide.isRevealed)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while autoHide.isRevealed, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(autoHide.isRevealed)
    }

    @MainActor
    func testTopBarAutoHideManyRevealsKeepOneTimer() async throws {
        let autoHide = TopBarAutoHide(delay: .milliseconds(150))
        for _ in 0..<500 { autoHide.reveal() }
        XCTAssertTrue(autoHide.isRevealed)
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while autoHide.isRevealed, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(autoHide.isRevealed)
    }
}
