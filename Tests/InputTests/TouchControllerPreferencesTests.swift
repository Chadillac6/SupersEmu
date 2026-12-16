import Foundation
import SupersEmuKit
import XCTest

final class TouchControllerPreferencesTests: XCTestCase {
    @MainActor
    func testProfilesPersistIndependentlyAndResetOnlyOneSystem() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(TouchButtonSize.large.rawValue, forKey: TouchButtonSize.settingKey)
        defaults.set(TouchButtonReach.inward.rawValue, forKey: TouchButtonReach.settingKey)
        let store = TouchControllerStore(defaults: defaults)
        var snes = store.preferences(for: .snes)
        XCTAssertEqual(snes.size, .large)
        XCTAssertEqual(snes.reach, .inward)
        snes.theme = .superFamicom
        snes.faceScale = 1.2
        snes.dpadStyle = .cross
        snes.haptics = .off
        store.save(snes, for: .snes)
        var genesis = store.preferences(for: .genesis)
        genesis.opacity = 0.65
        store.save(genesis, for: .genesis)

        let reloaded = TouchControllerStore(defaults: defaults)
        XCTAssertEqual(reloaded.preferences(for: .snes), snes)
        XCTAssertEqual(reloaded.preferences(for: .genesis), genesis)
        reloaded.reset(.snes)
        let reset = TouchControllerStore(defaults: defaults)
        XCTAssertEqual(reset.preferences(for: .snes), TouchControllerPreferences())
        XCTAssertEqual(reset.preferences(for: .genesis), genesis)
        XCTAssertEqual(reset.preferences(for: .gba).size, .large)
    }

    func testAutomaticThemesAndManualOverride() {
        let automatic = TouchControllerTheme.automatic
        XCTAssertEqual(automatic.resolved(for: .snes), .snes)
        XCTAssertEqual(automatic.resolved(for: .genesis), .genesis)
        XCTAssertEqual(automatic.resolved(for: .segacd), .genesis)
        XCTAssertEqual(automatic.resolved(for: .sega32x), .genesis)
        XCTAssertEqual(automatic.resolved(for: .gbc), .gameBoyColor)
        XCTAssertTrue(SystemID.allCases.allSatisfy { automatic.resolved(for: $0).color(for: "A") != nil })
        XCTAssertEqual(TouchControllerTheme.superFamicom.resolved(for: .genesis), .superFamicom)
        XCTAssertEqual(Set(["A", "B", "X", "Y"].compactMap { TouchControllerTheme.superFamicom.color(for: $0) }).count, 4)
        XCTAssertNil(TouchControllerTheme.classic.resolved(for: .snes).color(for: "A"))
    }
}
