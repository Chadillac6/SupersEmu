import SwiftUI

struct SceneGeometry: Equatable {
    struct Capacity: Equatable {
        let isNarrow: Bool
        let isShort: Bool
    }

    // GeometryReader at the scene root already receives the safe-area layout region.
    let usableBounds: CGRect
    let safeAreaInsets: EdgeInsets
    let usesCompactPlayerChrome: Bool
    let usesPortraitTouchControls: Bool

    init(usableSize: CGSize = .zero, safeAreaInsets: EdgeInsets = .init(),
         horizontalSizeClass: UserInterfaceSizeClass? = nil, verticalSizeClass: UserInterfaceSizeClass? = nil) {
        usableBounds = CGRect(origin: .zero, size: usableSize)
        self.safeAreaInsets = safeAreaInsets
        usesCompactPlayerChrome = horizontalSizeClass == .compact
        usesPortraitTouchControls = usesCompactPlayerChrome && verticalSizeClass != .compact
    }

    var capacity: Capacity {
        Capacity(isNarrow: usableBounds.width > 0 && usableBounds.width < 600,
                 isShort: usableBounds.height > 0 && usableBounds.height < 480)
    }
}

#if os(iOS)
@Observable
final class ScenePostureSource {
    private(set) var posture: ScenePosture

    init() {
        #if DEBUG
        posture = .injected(from: ProcessInfo.processInfo.environment["SUPERSEMU_DEBUG_POSTURE"])
        #else
        posture = .unknown
        #endif
    }

    #if DEBUG
    func inject(_ url: URL) {
        guard url.scheme == "supersemu", url.host == "debug-posture",
              let value = url.pathComponents.last else { return }
        let next = ScenePosture.injected(from: value)
        guard next != .unknown || value == "unknown" else { return }
        posture = next
    }
    #endif
}
#endif

extension EnvironmentValues {
    @Entry var sceneGeometry = SceneGeometry()
}
