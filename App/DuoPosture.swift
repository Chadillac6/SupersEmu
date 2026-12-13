import Foundation

enum ScenePosture: String {
    case outer, unfoldedVertical, unfoldedHorizontal, unknown

    var allowsGameLaunch: Bool { self != .outer }
    var isUnfolded: Bool { self == .unfoldedVertical || self == .unfoldedHorizontal }

    #if DEBUG
    static func injected(from value: String?) -> Self {
        switch value {
        case "outer": .outer
        case "vertical": .unfoldedVertical
        case "horizontal": .unfoldedHorizontal
        default: .unknown
        }
    }
    #endif
}

enum DuoMode: String, CaseIterable, Identifiable {
    case auto, enabled, off

    var id: Self { self }
    var title: String {
        switch self {
        case .auto: "Auto"
        case .enabled: "Enabled"
        case .off: "Off"
        }
    }
}

struct DuoPostureDetector {
    private struct NormalizedScreenSize: Hashable {
        let shortSide: CGFloat
        let longSide: CGFloat

        init?(_ size: CGSize) {
            guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else { return nil }
            shortSide = min(size.width, size.height).rounded()
            longSide = max(size.width, size.height).rounded()
        }

        var aspect: CGFloat { longSide / shortSide }
        var isOuter: Bool { shortSide < 500 && aspect >= 1.65 }
        var isInner: Bool { shortSide >= 500 || aspect < 1.55 }
    }

    private var observedScreenMetrics: Set<NormalizedScreenSize> = []
    private(set) var detectedDuoHardware: Bool

    init(detectedDuoHardware: Bool = false) {
        self.detectedDuoHardware = detectedDuoHardware
    }

    mutating func evaluate(mode: DuoMode, debugOverride: String? = nil, sceneSize: CGSize,
                           screenSize: CGSize, isPhoneIdiom: Bool) -> ScenePosture {
        #if DEBUG
        let injected = ScenePosture.injected(from: debugOverride)
        if injected != .unknown { return injected }
        #endif
        guard mode != .off else { return .unknown }

        if mode == .auto, isPhoneIdiom, let screen = NormalizedScreenSize(screenSize) {
            // Use display metrics for detection; floating windows and split view only change the scene.
            observedScreenMetrics.insert(screen)
            detectedDuoHardware = detectedDuoHardware || screen.isInner || observedScreenMetrics.contains { inner in
                inner.aspect < 1.65 && observedScreenMetrics.contains { outer in
                    outer.isOuter && inner.shortSide - outer.shortSide >= 80
                }
            }
        }
        guard mode == .enabled || detectedDuoHardware else { return .unknown }

        let size = NormalizedScreenSize(sceneSize) != nil ? sceneSize : screenSize
        guard let metrics = NormalizedScreenSize(size) else { return .unknown }
        if metrics.isOuter { return .outer }
        return size.width >= size.height ? .unfoldedHorizontal : .unfoldedVertical
    }
}

struct DisplayDiagnostics: Equatable {
    let posture: ScenePosture
    let mode: DuoMode
    let machineIdentifier: String
    let userInterfaceIdiom: String
    let screenBounds: CGSize
    let sceneSize: CGSize

    var summaryText: String {
        """
        Posture: \(posture.rawValue) (\(mode.title))
        hw.machine: \(machineIdentifier)
        userInterfaceIdiom: \(userInterfaceIdiom)
        UIScreen.bounds: \(Self.dimensions(screenBounds))
        Scene size: \(Self.dimensions(sceneSize))
        """
    }

    private static func dimensions(_ size: CGSize) -> String {
        String(format: "%g × %g pt", Double(size.width), Double(size.height))
    }
}
