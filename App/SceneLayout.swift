import SwiftUI
#if os(iOS)
import Darwin
import UIKit
#endif

enum HalfFoldedLayout {
    static let settingKey = "duoHalfFoldedMode"
    static let defaultHingeClearance: CGFloat = 24

    struct Metrics: Equatable {
        let totalSize: CGSize
        let topHeight: CGFloat
        let hingeClearance: CGFloat
        let bottomHeight: CGFloat
        let safeAreaInsets: EdgeInsets

        /// Splits the usable region around the physical midpoint of the screen while preserving safe areas.
        static func compute(usableSize: CGSize, safeAreaInsets: EdgeInsets,
                            hingeClearance: CGFloat = HalfFoldedLayout.defaultHingeClearance) -> Metrics {
            let height = max(0, usableSize.height)
            let clampedHinge = min(max(0, hingeClearance), height * 0.15)
            let fullHeight = height + safeAreaInsets.top + safeAreaInsets.bottom
            let hingeCenterInUsable = fullHeight / 2 - safeAreaInsets.top
            let maxTop = max(0, height - clampedHinge)
            let topHeight = min(maxTop, max(0, hingeCenterInUsable - clampedHinge / 2))
            let bottomHeight = max(0, height - topHeight - clampedHinge)
            return Metrics(totalSize: CGSize(width: max(0, usableSize.width), height: height),
                           topHeight: topHeight, hingeClearance: clampedHinge, bottomHeight: bottomHeight,
                           safeAreaInsets: safeAreaInsets)
        }
    }

    /// Half-folded gameplay applies only on unfolded iPhone Duo postures when Duo mode isn't turned off.
    static func isActive(posture: ScenePosture, enabled: Bool, duoMode: DuoMode = .auto) -> Bool {
        guard duoMode != .off, posture.isUnfolded else { return false }
        return posture == .halfFolded || enabled
    }
}

struct DuoHomeLayout: Equatable {
    let usesSplitHero: Bool
    let usesSideBySideDetail: Bool
    /// Explicit column count for unfolded Duo postures; nil falls back to adaptive columns.
    let fixedColumnCount: Int?
    let gridSpacing: CGFloat
    let rowSpacing: CGFloat
    let heroHeight: CGFloat
    let heroWidthFraction: CGFloat
    let detailArtWidthFraction: CGFloat
    let contentPadding: CGFloat

    static func resolve(posture: ScenePosture, geometry: SceneGeometry) -> DuoHomeLayout {
        let width = geometry.usableBounds.width
        let compact = geometry.capacity.isNarrow
        let short = geometry.capacity.isShort

        switch posture {
        case .outer:
            return DuoHomeLayout(
                usesSplitHero: false, usesSideBySideDetail: false, fixedColumnCount: 3,
                gridSpacing: 10, rowSpacing: 14, heroHeight: short ? 128 : 200,
                heroWidthFraction: 1, detailArtWidthFraction: 1, contentPadding: 16)
        case .unfoldedHorizontal:
            return DuoHomeLayout(
                usesSplitHero: !compact, usesSideBySideDetail: !compact, fixedColumnCount: compact ? 3 : 6,
                gridSpacing: 14, rowSpacing: 18, heroHeight: 196,
                heroWidthFraction: 0.65, detailArtWidthFraction: 0.58, contentPadding: 24)
        case .unfoldedVertical:
            return DuoHomeLayout(
                usesSplitHero: !compact, usesSideBySideDetail: !compact, fixedColumnCount: compact ? 3 : 4,
                gridSpacing: 16, rowSpacing: 20, heroHeight: 248,
                heroWidthFraction: 0.60, detailArtWidthFraction: 0.54, contentPadding: 24)
        case .halfFolded:
            let wide = width >= 900
            return DuoHomeLayout(
                usesSplitHero: !compact, usesSideBySideDetail: !compact, fixedColumnCount: compact ? 3 : (wide ? 6 : 4),
                gridSpacing: wide ? 14 : 16, rowSpacing: 18, heroHeight: wide ? 188 : 220,
                heroWidthFraction: wide ? 0.65 : 0.60, detailArtWidthFraction: wide ? 0.58 : 0.54, contentPadding: 22)
        case .unknown where width > 0 && !compact:
            let unfoldedLayout: ScenePosture = width >= geometry.usableBounds.height ? .unfoldedHorizontal : .unfoldedVertical
            return resolve(posture: unfoldedLayout, geometry: geometry)
        case .unknown:
            return DuoHomeLayout(
                usesSplitHero: false, usesSideBySideDetail: false, fixedColumnCount: nil,
                gridSpacing: compact ? 10 : 16, rowSpacing: compact ? 14 : 20,
                heroHeight: short ? 128 : compact ? 208 : 260,
                heroWidthFraction: 1, detailArtWidthFraction: 0.55, contentPadding: compact || short ? 16 : 24)
        }
    }
}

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
@MainActor
@Observable
final class ScenePostureSource {
    static let duoModeKey = "iPhoneDuoMode"
    private static let detectedMachineKey = "iPhoneDuoDetectedMachine"
    private static let machineIdentifier: String = {
        #if targetEnvironment(simulator)
        if let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return model }
        #endif
        var size = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.machine", &buffer, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: buffer)
    }()

    #if DEBUG
    private let debugOverride = ProcessInfo.processInfo.environment["SUPERSEMU_DEBUG_POSTURE"]
    #else
    private let debugOverride: String? = nil
    #endif

    @ObservationIgnored private var detector: DuoPostureDetector
    @ObservationIgnored private var injectedURLPosture: ScenePosture?
    @ObservationIgnored private weak var window: UIWindow?
    @ObservationIgnored private var hasActiveFold = false
    private(set) var diagnostics: DisplayDiagnostics
    var posture: ScenePosture { diagnostics.posture }

    var mode: DuoMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.duoModeKey)
            update()
        }
    }

    init() {
        let initialMode = UserDefaults.standard.string(forKey: Self.duoModeKey).flatMap(DuoMode.init(rawValue:)) ?? .auto
        let detectedMachine = UserDefaults.standard.string(forKey: Self.detectedMachineKey)
        detector = DuoPostureDetector(detectedDuoHardware: Self.machineIdentifier != "unknown"
                                       && detectedMachine == Self.machineIdentifier,
                                      machineIdentifier: Self.machineIdentifier)
        mode = initialMode
        diagnostics = DisplayDiagnostics(posture: .unknown, mode: initialMode, machineIdentifier: Self.machineIdentifier,
                                         userInterfaceIdiom: "unspecified", screenBounds: .zero, sceneSize: .zero)
        update()
    }

    func attach(to window: UIWindow?) {
        self.window = window
        update()
    }

    func update(sceneSize fallbackSize: CGSize = .zero, hasActiveFold: Bool? = nil) {
        if let hasActiveFold { self.hasActiveFold = hasActiveFold }
        let scene = window?.windowScene
        let screen = scene?.screen.bounds.size ?? .zero
        let size = window?.bounds.size ?? fallbackSize
        let deviceIdiom = UIDevice.current.userInterfaceIdiom
        let idiom = scene?.traitCollection.userInterfaceIdiom ?? deviceIdiom
        let wasDetected = detector.detectedDuoHardware
        let posture = injectedURLPosture ?? detector.evaluate(
            mode: mode, debugOverride: debugOverride, sceneSize: size, screenSize: screen,
            isPhoneIdiom: deviceIdiom == .phone, isPadIdiom: deviceIdiom == .pad || idiom == .pad,
            isApplicationScene: scene?.session.role == .windowApplication,
            hasActiveFold: self.hasActiveFold)
        if !wasDetected, detector.detectedDuoHardware, Self.machineIdentifier != "unknown" {
            UserDefaults.standard.set(Self.machineIdentifier, forKey: Self.detectedMachineKey)
        }
        let updated = DisplayDiagnostics(posture: posture, mode: mode, machineIdentifier: Self.machineIdentifier,
                                         userInterfaceIdiom: Self.idiomName(idiom), screenBounds: screen, sceneSize: size)
        if diagnostics != updated { diagnostics = updated }
    }

    private static func idiomName(_ idiom: UIUserInterfaceIdiom) -> String {
        switch idiom {
        case .unspecified: "unspecified"
        case .phone: "phone"
        case .pad: "pad"
        case .tv: "tv"
        case .carPlay: "carPlay"
        case .mac: "mac"
        case .vision: "vision"
        @unknown default: String(idiom.rawValue)
        }
    }

    #if DEBUG
    func inject(_ url: URL) {
        guard url.scheme == "supersemu", url.host == "debug-posture",
              let value = url.pathComponents.last else { return }
        let next = ScenePosture.injected(from: value)
        guard next != .unknown || value == "unknown" else { return }
        injectedURLPosture = next
        update()
    }
    #endif
}
#endif

extension EnvironmentValues {
    @Entry var sceneGeometry = SceneGeometry()
}
