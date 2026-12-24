import SwiftUI
import SupersEmuKit
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Top-level Controls hub: player assignments plus drill-down pages for Virtual Controller,
/// Button Mapping, iPhone Duo, N64 Graphics, and Diagnostics.
struct ControlsView: View {
    var fixedSystem: SystemID?
    var gameID: String?
    var gameTitle: String?
    var game: Game?

    @State private var hub = ControllerHub.shared
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    @State private var touchControllerStore = TouchControllerStore.shared
    @AppStorage(HalfFoldedLayout.settingKey) private var halfFoldedMode = false
    #endif
    @Environment(\.dismiss) private var dismiss

    private var activeSystem: SystemID { fixedSystem ?? .snes }

    private var activeControllerName: String {
        if let controller = hub.controller(at: 0) ?? hub.controllers.first {
            return controller.name
        }
        return "Keyboard"
    }

    var body: some View {
        Form {
            playerAssignments

            Section("Customize") {
                #if os(iOS)
                NavigationLink {
                    VirtualControlsView(fixedSystem: fixedSystem)
                } label: {
                    hubRow(
                        title: "Virtual Controller",
                        subtitle: virtualControllerSummary,
                        systemImage: "hand.tap")
                }
                .accessibilityIdentifier("controls-virtual-controller")
                #endif

                NavigationLink {
                    ButtonMappingView(fixedSystem: fixedSystem, gameID: gameID, gameTitle: gameTitle)
                } label: {
                    hubRow(
                        title: "controls.mapping.title".localizedString,
                        subtitle: buttonMappingSummary,
                        systemImage: "gamecontroller")
                }
                .accessibilityIdentifier("controls-button-mapping")

                #if os(iOS)
                if showsDuoSection {
                    NavigationLink {
                        DuoSettingsView(fixedSystem: fixedSystem)
                    } label: {
                        hubRow(
                            title: "controls.duo.title".localizedString,
                            subtitle: duoSummary,
                            systemImage: "rectangle.split.1x2")
                    }
                    .accessibilityIdentifier("controls-duo")
                }
                #endif
            }

            Section("System") {
                NavigationLink {
                    GraphicsSettingsView(game: game)
                } label: {
                    Label("N64 Graphics", systemImage: "sparkles.tv")
                }
                .accessibilityIdentifier("controls-graphics")

                NavigationLink {
                    DiagnosticsView(game: game)
                } label: {
                    Label("Diagnostics", systemImage: "waveform.path.ecg")
                }
                .accessibilityIdentifier("controls-diagnostics")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Controls")
        .toolbar {
            if fixedSystem != nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("controls-done")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #endif
    }

    private func hubRow(title: String, subtitle: String, systemImage: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
        }
    }

    private var buttonMappingSummary: String {
        if let fixedSystem {
            return "\(activeControllerName) · \(ConsoleLayout.title(for: fixedSystem))"
        }
        return "\(activeControllerName) · All consoles"
    }

    #if os(iOS)
    private var virtualControllerSummary: String {
        let prefs = touchControllerStore.preferences(for: activeSystem)
        let sizeLabel: String = switch prefs.size {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
        if fixedSystem != nil {
            return "\(sizeLabel) · \(prefs.theme.rawValue)"
        }
        return "\(ConsoleLayout.title(for: activeSystem)) · \(sizeLabel) · \(prefs.theme.rawValue)"
    }

    private var showsDuoSection: Bool {
        fixedSystem == nil || (postureSource.mode != .off && postureSource.posture.isDuoDevice)
    }

    private var duoSummary: String {
        if postureSource.mode != .off && postureSource.posture.isDuoDevice && halfFoldedMode {
            return "\(postureSource.mode.title) · Half-Folded"
        }
        return postureSource.mode.title
    }
    #endif

    private var playerAssignments: some View {
        Section {
            ForEach(hub.assignments.slots.indices, id: \.self) { port in
                playerRow(port)
                    .accessibilityIdentifier("controls-player-\(port + 1)")
            }
            DisclosureGroup("controls.players.connect".localized) {
                connectionHelp
            }
            .accessibilityIdentifier("controls-connect-help")
        } header: {
            Text("controls.players.title".localized)
        } footer: {
            if !hub.controllers.isEmpty {
                Text("controls.players.assignment_help".localized)
            }
        }
    }

    @ViewBuilder private func playerRow(_ port: Int) -> some View {
        let player = String.localizedStringWithFormat("controls.players.player_name".localizedString, port + 1)
        if hub.controllers.isEmpty {
            LabeledContent {
                Text("controls.players.no_controller".localized)
            } label: {
                Text(player)
            }
        } else {
            Picker(selection: Binding(
                get: { hub.assignments.slots[port] },
                set: { hub.assignController($0, to: port) }
            )) {
                Text("controls.players.no_controller".localized).tag(nil as String?)
                ForEach(hub.controllers) { controller in
                    Text(controllerName(controller)).tag(Optional(controller.id))
                }
            } label: {
                Text(player)
            }
            .pickerStyle(.menu)
        }
    }

    private var connectionHelp: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("controls.players.bluetooth_help".localized)
            Text("controls.players.usb_help".localized)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private func controllerName(_ controller: ControllerHub.Controller) -> String {
        let matching = hub.controllers.filter { $0.name == controller.name }
        guard matching.count > 1, let index = matching.firstIndex(of: controller) else { return controller.name }
        return String.localizedStringWithFormat("controls.players.numbered_controller".localizedString,
                                                controller.name, index + 1)
    }

    static func displayName(for type: String) -> String {
        ButtonMappingView.displayName(for: type)
    }
}

#if os(iOS)
/// Dedicated page for customizing on-screen touch controller layout, feel, visibility, and auto-hide behavior.
private struct VirtualControlsView: View {
    var fixedSystem: SystemID?

    @Environment(ScenePostureSource.self) private var postureSource
    @AppStorage(PlayerChrome.hideTouchControlsKey) private var hideTouchControls = true
    @State private var touchControllerStore = TouchControllerStore.shared
    @State private var touchSystem: SystemID = .snes

    private var target: SystemID { fixedSystem ?? touchSystem }

    var body: some View {
        Form {
            Section("Console & Theme") {
                if fixedSystem == nil {
                    Picker("Console", selection: $touchSystem) {
                        ForEach(ConsoleLayout.systems(on: .current), id: \.self) {
                            Text(ConsoleLayout.title(for: $0)).tag($0)
                        }
                    }
                    .accessibilityIdentifier("controls-touch-console")
                } else {
                    LabeledContent("Console", value: ConsoleLayout.title(for: target))
                }
                Picker("Controller Theme", selection: touchBinding(\.theme, for: target)) {
                    ForEach(TouchControllerTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .accessibilityIdentifier("controls-touch-theme")
            }

            Section {
                Picker("Button Size", selection: touchBinding(\.size, for: target)) {
                    Text("Small").tag(TouchButtonSize.small)
                    Text("Medium").tag(TouchButtonSize.medium)
                    Text("Large").tag(TouchButtonSize.large)
                }
                .accessibilityIdentifier("controls-touch-button-size")

                Picker("Thumb Reach", selection: touchBinding(\.reach, for: target)) {
                    Text("Natural").tag(TouchButtonReach.natural)
                    Text("Inward").tag(TouchButtonReach.inward)
                }
                .accessibilityIdentifier("controls-touch-button-reach")

                touchSlider("Inward Position", field: \.extraInset, range: 0...1, system: target)
                    .disabled(touchControllerStore.preferences(for: target).reach == .inward)
                touchSlider("Face Button Size", field: \.faceScale, range: 0.65...1.45, system: target)
                touchSlider("D-pad and Stick Size", field: \.directionScale, range: 0.65...1.45, system: target)
                touchSlider("Shoulder and Menu Button Size", field: \.utilityScale, range: 0.65...1.45, system: target)
                touchSlider("Button Spacing", field: \.spacing, range: 0.5...1.8, system: target)
            } header: {
                Text("Size and Reach")
            } footer: {
                Text("The controls fit the available screen space. Choose Natural reach to fine-tune the inward position.")
            }

            Section("Feel and Visibility") {
                Picker("D-pad Style", selection: touchBinding(\.dpadStyle, for: target)) {
                    ForEach(TouchDpadStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                touchSlider("D-pad Dead Zone", field: \.deadzone, range: 0...0.45, step: 0.01, system: target)
                touchSlider("Opacity", field: \.opacity, range: 0.25...1, system: target)
                Picker("Haptics", selection: touchBinding(\.haptics, for: target)) {
                    ForEach(TouchHaptics.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Toggle("Highlight Pressed Buttons", isOn: touchBinding(\.highlightsPresses, for: target))
            }

            if postureSource.posture.isUnfolded {
                Section("With a Physical Controller") {
                    Text("controls.touch.unfolded_policy".localized)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Toggle("controls.touch.hide_with_player_one".localized, isOn: $hideTouchControls)
                        .accessibilityIdentifier("controls-hide-touch-with-controller")
                } header: {
                    Text("With a Physical Controller")
                } footer: {
                    Text("The game fills the screen. Tap the game any time to show the toolbar.")
                }
            }

            Section {
                Button("Reset Virtual Controls", role: .destructive) { touchControllerStore.reset(target) }
                    .accessibilityIdentifier("controls-touch-reset")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Virtual Controller")
    }

    private func touchBinding<Value>(_ keyPath: WritableKeyPath<TouchControllerPreferences, Value>,
                                     for system: SystemID) -> Binding<Value> {
        Binding {
            touchControllerStore.preferences(for: system)[keyPath: keyPath]
        } set: { value in
            var preferences = touchControllerStore.preferences(for: system)
            preferences[keyPath: keyPath] = value
            touchControllerStore.save(preferences, for: system)
        }
    }

    private func touchSlider(_ title: LocalizedStringKey, field: WritableKeyPath<TouchControllerPreferences, Double>,
                             range: ClosedRange<Double>, step: Double = 0.05, system: SystemID) -> some View {
        let preference = touchBinding(field, for: system)
        let percent = preference.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
        let slider = TouchSliderPercent(range: range, step: step)
        let units = Binding {
            slider.units(for: preference.wrappedValue)
        } set: { value in
            preference.wrappedValue = slider.value(for: value)
        }
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent {
                Text(percent).monospacedDigit()
            } label: {
                Text(title)
            }
            .accessibilityHidden(true)
            Slider(value: units, in: slider.unitsRange, step: slider.unitsStep) {
                Text(title)
            }
            .accessibilityValue(percent)
        }
    }
}

/// Dedicated page for iPhone Duo posture and half-folded tabletop settings.
private struct DuoSettingsView: View {
    var fixedSystem: SystemID?

    @Environment(ScenePostureSource.self) private var postureSource
    @AppStorage(HalfFoldedLayout.settingKey) private var halfFoldedMode = false

    var body: some View {
        @Bindable var postureSource = postureSource
        let showsHalfFolded = postureSource.mode != .off && postureSource.posture.isDuoDevice
        Form {
            Section {
                if fixedSystem == nil {
                    Picker("iPhone Duo Mode", selection: $postureSource.mode) {
                        ForEach(DuoMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings-duo-mode")
                }

                if showsHalfFolded {
                    Toggle("controls.duo.half_folded".localized, isOn: $halfFoldedMode)
                        .accessibilityIdentifier("controls-half-folded-mode")
                }
            } footer: {
                if showsHalfFolded {
                    Text("controls.duo.half_folded_help".localized)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("controls.duo.title".localized)
    }
}
#endif

/// Dedicated page for remapping physical controller and keyboard buttons per console or per game.
private struct ButtonMappingView: View {
    var fixedSystem: SystemID?
    var gameID: String?
    var gameTitle: String?

    @State private var store = InputMappingStore.shared
    @State private var hub = ControllerHub.shared
    @State private var system = SystemID.snes
    @State private var controllerType = ControllerType.keyboard
    @State private var thisGameOnly = false
    @State private var capturing: String?
    @State private var captureHeld: Set<PadInput> = []
    @State private var captureTimer: Timer?
    #if os(macOS)
    @State private var keyMonitor: Any?
    #endif

    private var layout: ConsoleLayout { .forSystem(system) }
    private var scope: MappingScope {
        if thisGameOnly, let gameID { .game(gameID) } else { .controllerType(controllerType) }
    }
    private var bindings: [String: PadInput] {
        store.bindings(for: layout, controllerType: controllerType, gameID: gameID)
    }

    /// Keyboard, connected pads and any pad type that already has remappings.
    private var controllerTypes: [(type: String, name: String)] {
        var result: [(String, String)] = [(ControllerType.keyboard, "Keyboard")]
        for controller in hub.controllers where !result.contains(where: { $0.0 == controller.type }) {
            result.append((controller.type, controller.name))
        }
        for type in store.mappings.controllerOverrides.keys.sorted() where !result.contains(where: { $0.0 == type }) {
            result.append((type, Self.displayName(for: type)))
        }
        return result
    }

    var body: some View {
        Form {
            Section {
                Picker("Controller", selection: $controllerType) {
                    ForEach(controllerTypes, id: \.type) { Text($0.name).tag($0.type) }
                }
                .accessibilityIdentifier("controls-controller")
                #if os(macOS)
                hidPresetPicker
                #endif
                if fixedSystem == nil {
                    Picker("Console", selection: $system) {
                        ForEach(ConsoleLayout.systems(on: .current), id: \.self) { Text(ConsoleLayout.title(for: $0)).tag($0) }
                    }
                    .accessibilityIdentifier("controls-console")
                }
                if let gameTitle, gameID != nil {
                    Toggle("Only for \(gameTitle)", isOn: $thisGameOnly)
                        .accessibilityIdentifier("controls-this-game")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("controls.mapping.shared_by_model".localized)
                    Text("Controls map by position: \"Bottom button\" is the bottom face button on any pad, whatever it's labelled. "
                         + "Per-game changes win over controller changes, which win over the console's defaults.")
                }
            }

            Section(layout.title) {
                ForEach(layout.controls) { control in row(control) }
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    stopCapture()
                    store.reset(system: system, scope: scope)
                }
                .accessibilityIdentifier("controls-reset")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("controls.mapping.title".localized)
        .onAppear {
            system = fixedSystem ?? system
            if let controller = hub.controller(at: 0) ?? hub.controllers.first {
                controllerType = controller.type
            }
        }
        .onDisappear(perform: stopCapture)
        .onChange(of: controllerType) { stopCapture() }
        .onChange(of: system) { stopCapture() }
        .onChange(of: controllerTypes.map(\.type)) { _, types in
            if !types.contains(controllerType) { controllerType = ControllerType.keyboard }
        }
    }

    private func row(_ control: ConsoleControl) -> some View {
        let input = bindings[control.id] ?? control.defaultInput
        let isCapturing = capturing == control.id
        return Button {
            isCapturing ? stopCapture() : startCapture(control.id)
        } label: {
            HStack {
                Text(control.id)
                Spacer()
                if isCapturing {
                    Text("Press a button…").foregroundStyle(Color.accentColor)
                } else {
                    Text(input.label).foregroundStyle(input == .unbound ? .tertiary : .secondary)
                    if let origin = origin(of: control) {
                        Text(origin).font(.caption2).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("controls-row-\(control.id)")
        .accessibilityValue(isCapturing ? "Waiting for input" : input.label)
    }

    /// Which layer the binding comes from, when it isn't the console default.
    private func origin(of control: ConsoleControl) -> String? {
        if let gameID, store.mappings.gameOverrides[gameID]?[control.id] != nil { return "This game" }
        if store.mappings.controllerOverrides[controllerType]?[system.rawValue]?[control.id] != nil { return "Custom" }
        return nil
    }

    #if os(macOS)
    @ViewBuilder private var hidPresetPicker: some View {
        if let controller = hub.controllers.first(where: { $0.type == controllerType && $0.kind == .hid }),
           let device = hub.hidDevice(for: controller) {
            let current = hub.preset(for: device, console: system)
            Picker("Layout", selection: Binding(
                get: { store.mappings.hidPresets[controllerType] ?? current.id },
                set: { store.setHIDPreset($0, for: controllerType) })) {
                ForEach(HIDPreset.all) { preset in
                    Text(preset.source == .unverified ? "\(preset.name) (unverified)" : preset.name).tag(preset.id)
                }
            }
            .accessibilityIdentifier("controls-hid-layout")
            Text(String(format: "USB %04X:%04X · %@", device.vendorID, device.productID, device.productName))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    #endif

    private func startCapture(_ control: String) {
        stopCapture()
        capturing = control
        captureHeld = currentPhysical()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { pollCapture() }
        }
        RunLoop.main.add(timer, forMode: .common)
        captureTimer = timer
        #if os(macOS)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc cancels.
                stopCapture()
                return nil
            }
            guard controllerType == ControllerType.keyboard, let input = GameInput.keyCodeMap[event.keyCode] else { return event }
            assign(input)
            return nil
        }
        #endif
    }

    private func pollCapture() {
        let state = currentPhysical()
        let fresh = state.subtracting(captureHeld)
        captureHeld = state
        #if os(macOS)
        if controllerType == ControllerType.keyboard { return }  // The key monitor captures keys.
        #endif
        guard let input = PadInput.allCases.first(where: { fresh.contains($0) }) else { return }
        assign(input)
    }

    /// Held inputs on pads of the selected type, with sticks counted once pushed past 60%.
    private func currentPhysical() -> Set<PadInput> {
        var held: Set<PadInput> = []
        #if os(iOS)
        if controllerType == ControllerType.keyboard { held = GameInput.hardwareKeyboardPressed() }
        #endif
        for controller in hub.controllers where controller.type == controllerType {
            let state = hub.state(of: controller, console: system)
            held.formUnion(state.pressed)
            held.formUnion(PadInput.allCases.filter { $0.isStick && state.value(of: $0) > 0.6 })
        }
        return held
    }

    private func assign(_ input: PadInput) {
        guard let capturing else { return }
        store.set(input, for: capturing, system: system, scope: scope)
        stopCapture()
    }

    private func stopCapture() {
        capturing = nil
        captureTimer?.invalidate()
        captureTimer = nil
        #if os(macOS)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        #endif
    }

    static func displayName(for type: String) -> String {
        if type == ControllerType.keyboard { return "Keyboard" }
        let parts = type.split(separator: ":", maxSplits: 2).map(String.init)
        if parts.first == "hid", parts.count == 3 {
            let ids = "\(parts[1]):\(parts[2])".uppercased()
            if let vid = Int(parts[1], radix: 16), let pid = Int(parts[2], radix: 16),
               let preset = HIDPreset.all.first(where: { $0.vendorID == vid && $0.productID == pid }) {
                return "\(preset.name) (USB \(ids))"
            }
            return "USB gamepad \(ids)"
        }
        return parts.last ?? type
    }
}
