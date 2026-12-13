import Foundation

enum ScenePosture: String, Equatable {
    case outer, unfoldedVertical, unfoldedHorizontal, halfFolded, unknown

    var allowsGameLaunch: Bool { self != .outer }
    var isUnfolded: Bool {
        self == .unfoldedVertical || self == .unfoldedHorizontal || self == .halfFolded
    }
    var isHalfFolded: Bool { self == .halfFolded }
    /// True only for recognized iPhone Duo postures; ordinary iPhones and iPads stay `.unknown`.
    var isDuoDevice: Bool { self != .unknown }

    #if DEBUG
    static func injected(from value: String?) -> Self {
        switch value?.lowercased() {
        case "outer": .outer
        case "vertical": .unfoldedVertical
        case "horizontal": .unfoldedHorizontal
        case "half", "halffolded", "half-folded", "half_folded": .halfFolded
        default: .unknown
        }
    }
    #endif
}

struct ScenePlayLifecycle {
    enum Phase { case active, inactive, background }

    struct Context: Equatable {
        var phase: Phase
        var posture: ScenePosture
    }

    struct Transition: Equatable {
        var folded: Bool
        var checkpoint: Bool
    }

    private(set) var context = Context(phase: .inactive, posture: .unknown)
    private(set) var needsResume = false

    var allowsPlay: Bool {
        context.phase == .active && context.posture.allowsGameLaunch && !needsResume
    }

    var offersResume: Bool {
        needsResume && context.phase == .active && context.posture.isUnfolded
    }

    mutating func update(_ next: Context, hasGame: Bool) -> Transition {
        let folded = hasGame && next.posture == .outer && !needsResume
        let backgrounded = next.phase == .background && context.phase != .background
        context = next
        if folded { needsResume = true }
        return Transition(folded: folded, checkpoint: hasGame && (folded || backgrounded))
    }

    mutating func resume() -> Bool {
        guard offersResume else { return false }
        needsResume = false
        return true
    }

    mutating func clearGame() {
        needsResume = false
    }
}

/// Owned by the emulation thread. A periodic save, background checkpoint and fold at the same
/// paused frame must not each write the same state.
struct CheckpointProgress {
    private var dirty = false

    mutating func markChanged() { dirty = true }

    mutating func save<T>(_ write: () throws -> T) rethrows -> T? {
        guard dirty else { return nil }
        let result = try write()
        dirty = false
        return result
    }
}

struct LifecycleCheckpoint {
    private var pending = false

    mutating func request() { pending = true }

    mutating func take(hasStarted: Bool, isSyncing: Bool) -> Bool {
        guard pending, !isSyncing else { return false }
        pending = false
        return hasStarted
    }
}

@MainActor
final class ScenePrompt<Response> {
    private var continuation: CheckedContinuation<Response?, Never>?

    func wait(present: () -> Void) async -> Response? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            present()
        }
    }

    func answer(_ response: Response, allowed: Bool) {
        guard allowed else { return }
        finish(response)
    }

    func abandon() { finish(nil) }

    private func finish(_ response: Response?) {
        let waiting = continuation
        continuation = nil
        waiting?.resume(returning: response)
    }
}
