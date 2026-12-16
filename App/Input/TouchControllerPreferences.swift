import Foundation
import Observation
import SupersEmuKit

enum TouchDpadStyle: String, Codable, CaseIterable {
    case buttons = "Separate buttons"
    case cross = "Classic cross"
}

enum TouchHaptics: String, Codable, CaseIterable {
    case off = "Off"
    case light = "Light"
    case medium = "Medium"
    case strong = "Strong"
}

struct TouchSliderPercent {
    let range: ClosedRange<Double>
    let step: Double

    func units(for value: Double) -> Double { (value * 100).rounded() }
    var unitsRange: ClosedRange<Double> { units(for: range.lowerBound)...units(for: range.upperBound) }
    var unitsStep: Double { units(for: step) }
    func value(for units: Double) -> Double { units / 100 }
}

struct TouchControllerPreferences: Codable, Equatable {
    var size: TouchButtonSize = .medium
    var reach: TouchButtonReach = .natural
    var theme: TouchControllerTheme = .automatic
    var faceScale: Double = 1
    var directionScale: Double = 1
    var utilityScale: Double = 1
    var spacing: Double = 1
    var extraInset: Double = 0
    var opacity: Double = 1
    var dpadStyle: TouchDpadStyle = .buttons
    var deadzone: Double = 0.18
    var haptics: TouchHaptics = .light
    var highlightsPresses = true

    var usesCustomGeometry: Bool {
        faceScale != 1 || directionScale != 1 || utilityScale != 1 || spacing != 1 || extraInset != 0
    }
}

@MainActor
@Observable
final class TouchControllerStore {
    static let shared = TouchControllerStore()
    static let settingKey = "touchControllerProfiles"

    private let defaults: UserDefaults
    private let inherited: TouchControllerPreferences
    private var profiles: [String: TouchControllerPreferences]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var inherited = TouchControllerPreferences()
        if let raw = defaults.string(forKey: TouchButtonSize.settingKey), let size = TouchButtonSize(rawValue: raw) {
            inherited.size = size
        }
        if let raw = defaults.string(forKey: TouchButtonReach.settingKey), let reach = TouchButtonReach(rawValue: raw) {
            inherited.reach = reach
        }
        self.inherited = inherited
        let decoder = PropertyListDecoder()
        profiles = (defaults.dictionary(forKey: Self.settingKey) ?? [:]).compactMapValues { value in
            guard let data = value as? Data else { return nil }
            return try? decoder.decode(TouchControllerPreferences.self, from: data)
        }
    }

    func preferences(for system: SystemID) -> TouchControllerPreferences {
        profiles[system.rawValue] ?? inherited
    }

    func save(_ preferences: TouchControllerPreferences, for system: SystemID) {
        profiles[system.rawValue] = preferences
        let encoder = PropertyListEncoder()
        defaults.set(profiles.compactMapValues { try? encoder.encode($0) }, forKey: Self.settingKey)
    }

    func reset(_ system: SystemID) {
        save(TouchControllerPreferences(), for: system)
    }
}

enum TouchControllerTheme: String, Codable, CaseIterable {
    case automatic = "Auto (match console)"
    case classic = "Original translucent"
    case snes = "Super NES (purple)"
    case superFamicom = "Super Famicom (four-color)"
    case genesis = "Sega Genesis"
    case nes = "NES"
    case gameBoy = "Game Boy"
    case gameBoyColor = "Game Boy Color"
    case gameBoyAdvance = "Game Boy Advance"
    case n64 = "Nintendo 64"
    case playStation = "PlayStation"
    case playStation2 = "PlayStation 2"
    case dreamcast = "Dreamcast"

    func resolved(for system: SystemID) -> Self {
        guard self == .automatic else { return self }
        switch system {
        case .snes: return .snes
        case .genesis, .segacd, .sega32x: return .genesis
        case .gb: return .gameBoy
        case .gbc: return .gameBoyColor
        case .gba: return .gameBoyAdvance
        case .n64: return .n64
        case .psx: return .playStation
        case .ps2: return .playStation2
        case .dreamcast: return .dreamcast
        }
    }

    func color(for control: String) -> UInt32? {
        let direction = ["Up", "Down", "Left", "Right", "DPad", "Stick"].contains(control)
        switch self {
        case .automatic, .classic: return nil
        case .snes:
            if ["A", "B"].contains(control) { return 0x663AAD }
            if ["X", "Y"].contains(control) { return 0xB9A5E0 }
            return direction ? 0x353340 : 0xBDBAC7
        case .superFamicom:
            return ["A": 0xBE253E, "B": 0xF4CB37, "X": 0x315CBB, "Y": 0x328A56][control]
                ?? (direction ? 0x34343C : 0xC4C2CA)
        case .genesis:
            return ["A", "B", "C", "Start"].contains(control) ? 0xA82938 : 0x28282F
        case .nes:
            return ["A", "B"].contains(control) ? 0xB42835 : (direction ? 0x242428 : 0xB7B6B2)
        case .gameBoy:
            return ["A", "B"].contains(control) ? 0x862557 : (direction ? 0x303039 : 0xB6B1A6)
        case .gameBoyColor:
            return direction ? 0x2D263D : 0x6D449E
        case .gameBoyAdvance:
            return direction ? 0x423377 : 0xADA3D2
        case .n64:
            if control.hasPrefix("C-") { return 0xEFC236 }
            return ["A": 0x315CBB, "B": 0x328A56, "Start": 0xBE253E][control] ?? 0x85868C
        case .playStation, .playStation2:
            return ["Triangle": 0x237A6D, "Circle": 0xAC3644, "Cross": 0x415E9C, "Square": 0xA24880][control]
                ?? (self == .playStation ? 0x676572 : 0x27272F)
        case .dreamcast:
            return ["A": 0xB93240, "B": 0x315FBB, "X": 0xCCA330, "Y": 0x308658][control] ?? 0xC2C5CF
        }
    }
}
