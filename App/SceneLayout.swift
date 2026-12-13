import SwiftUI
#if os(iOS)
import Darwin
import UIKit
#endif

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
                                       && detectedMachine == Self.machineIdentifier)
        mode = initialMode
        diagnostics = DisplayDiagnostics(posture: .unknown, mode: initialMode, machineIdentifier: Self.machineIdentifier,
                                         userInterfaceIdiom: "unspecified", screenBounds: .zero, sceneSize: .zero)
        update()
    }

    func attach(to window: UIWindow?) {
        self.window = window
        update()
    }

    func update(sceneSize fallbackSize: CGSize = .zero) {
        let scene = window?.windowScene
        let screen = scene?.screen.bounds.size ?? .zero
        let size = window?.bounds.size ?? fallbackSize
        let deviceIdiom = UIDevice.current.userInterfaceIdiom
        let idiom = scene?.traitCollection.userInterfaceIdiom ?? deviceIdiom
        let wasDetected = detector.detectedDuoHardware
        let posture = injectedURLPosture ?? detector.evaluate(
            mode: mode, debugOverride: debugOverride, sceneSize: size, screenSize: screen,
            isPhoneIdiom: deviceIdiom == .phone && scene?.session.role == .windowApplication)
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
