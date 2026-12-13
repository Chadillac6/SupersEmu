import XCTest

final class ScenePlayLifecycleTests: XCTestCase {
    private typealias Lifecycle = ScenePlayLifecycle

    func testUnfoldedRotationDoesNotSuspendOrCheckpoint() {
        var lifecycle = Lifecycle()
        for posture in [ScenePosture.unfoldedVertical, .unfoldedHorizontal, .unfoldedVertical] {
            let change = lifecycle.update(.init(phase: .active, posture: posture), hasGame: true)
            XCTAssertEqual(change, .init(folded: false, checkpoint: false))
            XCTAssertTrue(lifecycle.allowsPlay)
        }
    }

    func testFoldAndBackgroundInEitherOrderCheckpointSameProgressOnce() {
        let scenarios: [[Lifecycle.Context]] = [
            [.init(phase: .inactive, posture: .outer), .init(phase: .background, posture: .outer)],
            [.init(phase: .background, posture: .unfoldedVertical), .init(phase: .background, posture: .outer)],
            [.init(phase: .background, posture: .outer)],
        ]
        for events in scenarios {
            var lifecycle = Lifecycle()
            var checkpoint = CheckpointProgress()
            var writes = 0
            _ = lifecycle.update(.init(phase: .active, posture: .unfoldedVertical), hasGame: true)
            checkpoint.markChanged()
            for event in events {
                if lifecycle.update(event, hasGame: true).checkpoint {
                    checkpoint.save { writes += 1 }
                }
                XCTAssertFalse(lifecycle.allowsPlay)
            }
            XCTAssertEqual(writes, 1)
            XCTAssertTrue(lifecycle.needsResume)
            _ = lifecycle.update(.init(phase: .active, posture: .outer), hasGame: true)
            XCTAssertFalse(lifecycle.allowsPlay)
            XCTAssertFalse(lifecycle.resume())
            _ = lifecycle.update(.init(phase: .inactive, posture: .unfoldedHorizontal), hasGame: true)
            XCTAssertFalse(lifecycle.resume())
            _ = lifecycle.update(.init(phase: .active, posture: .unfoldedHorizontal), hasGame: true)
            XCTAssertFalse(lifecycle.allowsPlay)
            XCTAssertTrue(lifecycle.offersResume)
            XCTAssertTrue(lifecycle.resume())
            XCTAssertTrue(lifecycle.allowsPlay)
            XCTAssertFalse(lifecycle.resume())
        }
    }

    func testRapidRefoldDoesNotDismissResumeOrCheckpointAgain() {
        var lifecycle = Lifecycle()
        let vertical = Lifecycle.Context(phase: .active, posture: .unfoldedVertical)
        let outer = Lifecycle.Context(phase: .active, posture: .outer)
        _ = lifecycle.update(vertical, hasGame: true)
        XCTAssertTrue(lifecycle.update(outer, hasGame: true).folded)
        _ = lifecycle.update(vertical, hasGame: true)
        XCTAssertTrue(lifecycle.offersResume)
        XCTAssertEqual(lifecycle.update(outer, hasGame: true), .init(folded: false, checkpoint: false))
        XCTAssertFalse(lifecycle.resume())
        _ = lifecycle.update(vertical, hasGame: true)
        XCTAssertTrue(lifecycle.resume())
        XCTAssertTrue(lifecycle.update(outer, hasGame: true).folded)
    }

    func testLockWithoutFoldCanResumeOnForeground() {
        var lifecycle = Lifecycle()
        for phase in [Lifecycle.Phase.active, .inactive, .background, .inactive, .active] {
            let change = lifecycle.update(.init(phase: phase, posture: .unknown), hasGame: true)
            XCTAssertEqual(change.checkpoint, phase == .background)
            XCTAssertEqual(lifecycle.allowsPlay, phase == .active)
            XCTAssertFalse(lifecycle.needsResume)
        }
    }

    func testPendingBIOSLaunchStaysParkedThroughFoldEvenIfUnfoldedBeforeCompletion() {
        var lifecycle = Lifecycle()
        _ = lifecycle.update(.init(phase: .active, posture: .outer), hasGame: false)
        XCTAssertFalse(lifecycle.allowsPlay)
        XCTAssertFalse(lifecycle.needsResume)
        _ = lifecycle.update(.init(phase: .active, posture: .unfoldedVertical), hasGame: false)
        XCTAssertTrue(lifecycle.allowsPlay)

        _ = lifecycle.update(.init(phase: .active, posture: .outer), hasGame: true)
        _ = lifecycle.update(.init(phase: .active, posture: .unfoldedHorizontal), hasGame: true)
        XCTAssertFalse(lifecycle.allowsPlay)
        XCTAssertTrue(lifecycle.offersResume)
        lifecycle.clearGame()
        XCTAssertFalse(lifecycle.offersResume)
    }

    func testCheckpointWaitsForSyncWithoutWritingAnUnstartedGame() {
        var checkpoint = LifecycleCheckpoint()
        checkpoint.request()
        XCTAssertFalse(checkpoint.take(hasStarted: false, isSyncing: true))
        XCTAssertFalse(checkpoint.take(hasStarted: false, isSyncing: false))
        XCTAssertFalse(checkpoint.take(hasStarted: true, isSyncing: false))

        checkpoint.request()
        XCTAssertFalse(checkpoint.take(hasStarted: true, isSyncing: true))
        checkpoint.request()
        XCTAssertTrue(checkpoint.take(hasStarted: true, isSyncing: false))
        XCTAssertFalse(checkpoint.take(hasStarted: true, isSyncing: false))
    }

    func testFailedCheckpointCanBeRetriedWithoutAFrameButSuccessCannot() {
        enum WriteError: Error { case noSpace }
        var progress = CheckpointProgress()
        XCTAssertNil(progress.save { 0 })
        progress.markChanged()
        XCTAssertThrowsError(try progress.save { throw WriteError.noSpace })
        XCTAssertEqual(progress.save { 1 }, 1)
        XCTAssertNil(progress.save { 2 })
        progress.markChanged()
        XCTAssertEqual(progress.save { 3 }, 3)
    }

    @MainActor
    func testConflictRejectsFoldedAnswersAndAcceptsExactlyOneAfterExplicitResume() async {
        var lifecycle = Lifecycle()
        let active = Lifecycle.Context(phase: .active, posture: .unfoldedVertical)
        _ = lifecycle.update(active, hasGame: true)
        let prompt = ScenePrompt<String>()
        let choice = await prompt.wait {
            _ = lifecycle.update(.init(phase: .active, posture: .outer), hasGame: true)
            prompt.answer("folded keep local", allowed: lifecycle.allowsPlay)
            _ = lifecycle.update(active, hasGame: true)
            prompt.answer("unfolded keep local", allowed: lifecycle.allowsPlay)
            XCTAssertTrue(lifecycle.resume())
            prompt.answer("use newer save", allowed: lifecycle.allowsPlay)
            prompt.answer("duplicate keep local", allowed: lifecycle.allowsPlay)
        }
        XCTAssertEqual(choice, "use newer save")
    }

    @MainActor
    func testAbandoningAConflictIsNotAChoice() async {
        let prompt = ScenePrompt<Bool>()
        let choice = await prompt.wait {
            prompt.abandon()
            prompt.answer(true, allowed: true)
        }
        XCTAssertNil(choice)
    }
}
