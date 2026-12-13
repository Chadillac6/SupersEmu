import Foundation
import SupersEmuKit

/// One control on the emulated console's pad and where it goes in the RetroPad the core reads.
struct ConsoleControl: Identifiable, Equatable, Sendable {
    enum Output: Equatable, Sendable {
        case button(RetroButton)
        case analog(AnalogStick, StickDirection)
    }
    enum AnalogStick: Sendable { case left, right }
    enum StickDirection: Sendable { case up, down, left, right }

    let id: String
    let output: Output
    let defaultInput: PadInput
}

/// Consoles that share a pad and touch layout.
enum ControlFamily: Sendable {
    case snes, sega, n64, psx, handheld, dreamcast, ps2
}

extension SystemID {
    var controlFamily: ControlFamily {
        switch self {
        case .snes: .snes
        case .genesis, .segacd, .sega32x: .sega
        case .n64: .n64
        case .psx: .psx
        case .dreamcast: .dreamcast
        case .ps2: .ps2
        case .gb, .gbc, .gba: .handheld
        }
    }

    var isSegaFamily: Bool { controlFamily == .sega }
}

/// The console's controls with default positional bindings.
struct ConsoleLayout: Equatable, Sendable {
    let system: SystemID
    let title: String
    let controls: [ConsoleControl]
    /// Digital consoles also read the left stick as the d-pad unless something is bound to the stick.
    let leftStickDrivesDpad: Bool

    var defaults: [String: PadInput] {
        Dictionary(uniqueKeysWithValues: controls.map { ($0.id, $0.defaultInput) })
    }

    func control(_ id: String) -> ConsoleControl? { controls.first { $0.id == id } }

    var unfoldedTouchClusters: [[UnfoldedTouchCluster]] {
        let dpad = UnfoldedTouchCluster.dpad
        let stick = UnfoldedTouchCluster.stick
        let start = UnfoldedTouchCluster.pills([["Start"]])
        let selectStart = ["Select", "Start"]
        switch system.controlFamily {
        case .snes:
            return [[dpad], [.pills([["L", "R"], selectStart])], [.diamond(["X", "Y", "A", "B"])]]
        case .handheld:
            let rows = system == .gba ? [["L", "R"], selectStart] : [selectStart]
            return [[dpad], [.pills(rows)], [.buttons([["B", "A"]])]]
        case .sega:
            return [[dpad], [.pills([["Mode", "Start"]])], [.buttons([["X", "Y", "Z"], ["A", "B", "C"]])]]
        case .psx, .ps2:
            return [[dpad], [.pills([["L1", "R1"], ["L2", "R2"], ["L3", "R3"], selectStart])],
                    [.diamond(["Triangle", "Square", "Circle", "Cross"])]]
        case .n64:
            return [[stick, dpad], [.pills([["L", "R"], ["Z"], ["Start"]])],
                    [.cButtons, .buttons([["B", "A"]])]]
        case .dreamcast:
            return [[stick, dpad], [.pills([["L Trigger", "R Trigger"]]), start],
                    [.diamond(["Y", "X", "B", "A"])]]
        }
    }

    /// Order of the Controls screen's console picker.
    static let systems: [SystemID] = [.snes, .genesis, .n64, .psx, .dreamcast, .ps2, .gba, .gb, .gbc, .segacd, .sega32x]

    /// The picker's consoles that can be played on `platform` (PS2 is Mac only).
    static func systems(on platform: DevicePlatform) -> [SystemID] {
        systems.filter { $0.isShown(on: platform) }
    }

    static func title(for system: SystemID) -> String {
        switch system {
        case .snes: "Super Nintendo"
        case .gb: "Game Boy"
        case .gbc: "Game Boy Color"
        case .gba: "Game Boy Advance"
        case .genesis: "Genesis"
        case .segacd: "Sega CD"
        case .sega32x: "32X"
        case .psx: "PlayStation"
        case .n64: "Nintendo 64"
        case .dreamcast: "Dreamcast"
        case .ps2: "PlayStation 2"
        }
    }

    static func forSystem(_ system: SystemID) -> ConsoleLayout {
        let title = title(for: system)
        switch system.controlFamily {
        case .handheld where system == .gba:
            return ConsoleLayout(system: system, title: title, controls: dpad + [
                button("B", .b, .south), button("A", .a, .east), button("L", .l, .l1), button("R", .r, .r1),
                button("Select", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: true)
        case .handheld:
            return ConsoleLayout(system: system, title: title, controls: dpad + [
                button("B", .b, .south), button("A", .a, .east),
                button("Select", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: true)
        case .sega:
            // Genesis Plus GX and PicoDrive: RetroPad Y/B/A = A/B/C, L/X/R = X/Y/Z, Select = Mode.
            return ConsoleLayout(system: system, title: title, controls: dpad + [
                button("A", .y, .west), button("B", .b, .south), button("C", .a, .east),
                button("X", .l, .l1), button("Y", .x, .north), button("Z", .r, .r1),
                button("Mode", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: true)
        case .psx:
            return ConsoleLayout(system: system, title: title, controls: dpad + [
                button("Cross", .b, .south), button("Circle", .a, .east), button("Square", .y, .west), button("Triangle", .x, .north),
                button("L1", .l, .l1), button("R1", .r, .r1), button("L2", .l2, .l2), button("R2", .r2, .r2),
                button("L3", .l3, .l3), button("R3", .r3, .r3),
                button("Select", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: true)
        case .dreamcast:
            // Flycast: RetroPad B/A/Y/X = A/B/X/Y, L2/R2 = the analog triggers, left analog = the stick.
            return ConsoleLayout(system: system, title: title, controls: dpad + leftStick("Stick") + [
                button("A", .b, .south), button("B", .a, .east), button("X", .y, .west), button("Y", .x, .north),
                button("L Trigger", .l2, .l2), button("R Trigger", .r2, .r2), button("Start", .start, .start),
            ], leftStickDrivesDpad: false)
        case .ps2:
            // LRPS2: DualShock 2 on the standard RetroPad (Cross/Circle/Square/Triangle = B/A/Y/X), both analog sticks.
            return ConsoleLayout(system: system, title: title, controls: dpad + leftStick("Left Stick") + [
                analog("Right Stick Up", .right, .up, .rightStickUp), analog("Right Stick Down", .right, .down, .rightStickDown),
                analog("Right Stick Left", .right, .left, .rightStickLeft), analog("Right Stick Right", .right, .right, .rightStickRight),
                button("Cross", .b, .south), button("Circle", .a, .east), button("Square", .y, .west), button("Triangle", .x, .north),
                button("L1", .l, .l1), button("R1", .r, .r1), button("L2", .l2, .l2), button("R2", .r2, .r2),
                button("L3", .l3, .l3), button("R3", .r3, .r3),
                button("Select", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: false)
        case .n64:
            // libretro N64 cores read the stick as the left analog and the C buttons as the right analog;
            // A/B/Z sit on RetroPad B/Y/L2.
            return ConsoleLayout(system: system, title: title, controls: [
                analog("Stick Up", .left, .up, .leftStickUp), analog("Stick Down", .left, .down, .leftStickDown),
                analog("Stick Left", .left, .left, .leftStickLeft), analog("Stick Right", .left, .right, .leftStickRight),
                button("A", .b, .south), button("B", .y, .west), button("Z", .l2, .l2),
                button("L", .l, .l1), button("R", .r, .r1), button("Start", .start, .start),
                analog("C-Up", .right, .up, .rightStickUp), analog("C-Down", .right, .down, .rightStickDown),
                analog("C-Left", .right, .left, .rightStickLeft), analog("C-Right", .right, .right, .rightStickRight),
            ] + dpad, leftStickDrivesDpad: false)
        case .snes:
            return ConsoleLayout(system: system, title: title, controls: dpad + [
                button("B", .b, .south), button("A", .a, .east), button("Y", .y, .west), button("X", .x, .north),
                button("L", .l, .l1), button("R", .r, .r1),
                button("Select", .select, .select), button("Start", .start, .start),
            ], leftStickDrivesDpad: true)
        }
    }

    private static let dpad = [
        button("Up", .up, .dpadUp), button("Down", .down, .dpadDown),
        button("Left", .left, .dpadLeft), button("Right", .right, .dpadRight),
    ]

    private static func leftStick(_ name: String) -> [ConsoleControl] {
        [
            analog("\(name) Up", .left, .up, .leftStickUp), analog("\(name) Down", .left, .down, .leftStickDown),
            analog("\(name) Left", .left, .left, .leftStickLeft), analog("\(name) Right", .left, .right, .leftStickRight),
        ]
    }

    private static func button(_ id: String, _ output: RetroButton, _ input: PadInput) -> ConsoleControl {
        ConsoleControl(id: id, output: .button(output), defaultInput: input)
    }

    private static func analog(_ id: String, _ stick: ConsoleControl.AnalogStick, _ direction: ConsoleControl.StickDirection,
                               _ input: PadInput) -> ConsoleControl {
        ConsoleControl(id: id, output: .analog(stick, direction), defaultInput: input)
    }
}

enum UnfoldedTouchCluster: Equatable {
    case dpad, stick, cButtons
    case pills([[String]]), buttons([[String]]), diamond([String])

    var rows: [[String]] {
        switch self {
        case .dpad: [["Up", "Down", "Left", "Right"]]
        case .stick: [["Stick Up", "Stick Down", "Stick Left", "Stick Right"]]
        case .cButtons: [["C-Up"], ["C-Left", "C-Right"], ["C-Down"]]
        case .pills(let rows), .buttons(let rows): rows
        case .diamond(let controls): [[controls[0]], [controls[1], controls[2]], [controls[3]]]
        }
    }
}
