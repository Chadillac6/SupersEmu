import Foundation
import SupersEmuKit
import SwiftUI

struct PlayerView: View {
    let session: GameSession
    let onExit: () -> Void
    #if os(iOS)
    @Environment(\.sceneGeometry) private var sceneGeometry
    @Environment(ScenePostureSource.self) private var postureSource
    @AppStorage(PlayerChrome.hideTouchControlsKey) private var hideTouchControls = true
    @AppStorage(HalfFoldedLayout.settingKey) private var halfFoldedMode = false
    @State private var touchControllerStore = TouchControllerStore.shared
    @State private var hub = ControllerHub.shared
    @State private var playerWidth: CGFloat = 0
    private var isUnfolded: Bool { postureSource.posture.isUnfolded }
    private var touchPreferences: TouchControllerPreferences {
        touchControllerStore.preferences(for: session.input.layout.system)
    }
    private static let touchDeckBackdrop = Color(white: 0.08)
    #endif
    @AppStorage(DiagnosticsSettings.Key.showPerformanceOverlay)
    private var showPerformanceOverlay = DiagnosticsSettings.Default.showPerformanceOverlay
    @State private var performanceOverlayText = ""
    @State private var topBarAutoHide = TopBarAutoHide()
    @State private var isPointerOnTopBar = false
    #if os(macOS)
    @State private var playerWindow = PlayerWindow()
    #endif

    private var chrome: PlayerChrome {
        #if os(iOS)
        PlayerChrome.resolve(
            controllerActive: hub.controller(at: 0) != nil,
            hideWhenControllerConnected: hideTouchControls, hasTouchControls: true,
            posture: postureSource.posture, hasConnectedController: hub.hasConnectedController,
            halfFoldedEnabled: halfFoldedMode, duoMode: postureSource.mode)
        #else
        PlayerChrome.resolve(controllerActive: false, hideWhenControllerConnected: false, hasTouchControls: false)
        #endif
    }

    private var playerBackdrop: Color {
        #if os(iOS)
        if chrome.usesEdgeToEdgeTouchBackdrop(posture: postureSource.posture) {
            return Self.touchDeckBackdrop
        }
        #endif
        return .black
    }

    var body: some View {
        @Bindable var session = session
        ZStack {
            playerBackdrop.ignoresSafeArea()
            Group {
                #if os(iOS)
                if chrome.isHalfFolded {
                    halfFoldedBody
                } else {
                    standardBody
                }
                #else
                standardBody
                #endif
            }
            #if os(iOS)
            .overlay(alignment: .bottomTrailing) {
                if chrome.needsPlayerOneAssignment && !keepsTopBarUp {
                    Button { session.openControls() } label: {
                        Label("controls.players.assign_player_one".localized, systemImage: "gamecontroller")
                            .font(.subheadline.weight(.semibold))
                            .padding(12)
                            .background(.black.opacity(0.8), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .accessibilityIdentifier("assign-player-one")
                }
            }
            #endif
            .overlay(alignment: .top) {
                if topBarAutoHide.isRevealed && session.pendingConflict == nil {
                    topBar
                        .onHover { isPointerOnTopBar = $0 }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            if session.isChoosingDisc {
                DiscPicker(session: session)
            }
            if session.isChoosingCheat {
                CheatPicker(session: session)
            }
            if session.isMenuOpen && !session.isShowingSaveSlots {
                InGameMenu(session: session)
            }
            if session.isShowingSaveSlots {
                SaveSlotsView(session: session)
            }
            if session.showsDisconnectPrompt, let name = session.disconnectedController {
                DisconnectPrompt(session: session, name: name)
            }
            if let newer = session.newerElsewhere, session.pendingConflict == nil, !session.isSyncing,
               !session.isMenuOpen, !session.isShowingSaveSlots {
                NewerSaveBanner(revision: newer, load: session.loadNewerSave, dismiss: session.dismissNewerSave)
                    .padding(.horizontal, 16)
                    // Clears the Library / Menu / Controls / Save bar.
                    .padding(.top, 56)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let conflict = session.pendingConflict {
                VStack(spacing: 0) {
                    topBar
                    SaveConflictPrompt(conflict: conflict) { session.resolveConflict(conflict, choice: $0) }
                        .disabled(!session.allowsPlay)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if session.isSyncing {
                ProgressView("Checking for newer saves…")
                    .padding(24)
                    .brandPanel()
                    .accessibilityIdentifier("save-sync-progress")
            }
            if let error = session.errorMessage {
                VStack(spacing: 12) {
                    Text("Couldn't start this game").font(.title3.bold())
                    Text(error).foregroundStyle(.secondary)
                    Button("Back to Library", action: onExit).buttonStyle(BrandPrimaryButtonStyle())
                }
                .padding(24)
                .brandPanel()
            }
        }
        .foregroundStyle(.white)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        session.recordLayout(width: geometry.size.width, height: geometry.size.height)
                    }
                    .onChange(of: geometry.size) { _, size in
                        session.recordLayout(width: size.width, height: size.height)
                    }
            }
        }
        .background { keyboardShortcuts }
        .preferredColorScheme(.dark)
        #if os(iOS)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            playerWidth = width
            guard !isUnfolded else { return }
            let system = session.input.layout.system
            let preferences = touchPreferences
            let scale = sceneGeometry.usesPortraitTouchControls
                ? TouchControlSizing.portrait(availableWidth: width, system: system, buttonSize: preferences.size).scale
                : TouchControlSizing.landscapeScale(availableWidth: width, system: system, buttonSize: preferences.size)
            let actualScale = preferences.usesCustomGeometry && !sceneGeometry.usesPortraitTouchControls
                ? compactBand(width: width, preferences: preferences).scale : scale
            session.recordEvent("touch-controls width=\(Int(width)) scale=\(String(format: "%.2f", actualScale))")
        }
        .defersSystemGestures(on: .all)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden(true)
        .animation(isUnfolded ? nil : .easeInOut(duration: 0.25), value: chrome)
        #else
        .background(PlayerWindowReader(playerWindow: playerWindow))
        .onContinuousHover { phase in
            if case .active = phase { topBarAutoHide.reveal() }
        }
        .onChange(of: topBarAutoHide.isRevealed) { _, revealed in
            if revealed { playerWindow.showCursor() } else { playerWindow.hideCursorUntilMouseMoves() }
        }
        .animation(.easeInOut(duration: 0.25), value: chrome)
        #endif
        .animation(.easeInOut(duration: 0.25), value: topBarAutoHide.isRevealed)
        .onChange(of: chrome.isFullScreen) { _, fullScreen in
            session.recordEvent("PlayerChrome full-screen \(fullScreen ? "on" : "off")")
            topBarAutoHide.reveal()
        }
        .onChange(of: keepsTopBarUp, initial: true) { _, pinned in
            topBarAutoHide.setPinned(pinned)
        }
        #if os(iOS)
        .onChange(of: hub.controllers.count) { oldCount, newCount in
            let event = newCount > oldCount ? "controller connected" : "controller disconnected"
            session.recordEvent("\(event) count=\(newCount)")
        }
        #endif
        .task(id: showPerformanceOverlay) {
            guard showPerformanceOverlay else {
                performanceOverlayText = ""
                return
            }
            while !Task.isCancelled {
                performanceOverlayText = session.performanceOverlayText
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    break
                }
            }
        }
        .onChange(of: chrome.showsTouchControls) { _, shows in
            if !shows { session.input.touchState = PadState() }
        }
        .sheet(isPresented: $session.isShowingControls) {
            NavigationStack {
                ControlsView(
                    fixedSystem: session.input.layout.system,
                    gameID: session.game.id,
                    gameTitle: session.game.title,
                    game: session.game)
            }
            .preferredColorScheme(.dark)
        }
        .onChange(of: session.wantsExit) { _, exit in
            if exit { onExit() }
        }
        .onAppear {
            session.recordEvent("PlayerChrome full-screen \(chrome.isFullScreen ? "on" : "off")")
            topBarAutoHide.reveal()
        }
        #if os(macOS)
        .onDisappear {
            playerWindow.detach()
        }
        #endif
    }

    /// Menus, prompts and the pointer resting on the bar keep the bar (and the Mac pointer) on screen.
    private var keepsTopBarUp: Bool {
        isPointerOnTopBar || session.isMenuOpen || session.isShowingSaveSlots || session.isChoosingDisc
            || session.isChoosingCheat || session.isShowingControls || session.isSyncing
            || session.pendingConflict != nil || session.errorMessage != nil || session.disconnectedController != nil
    }

    private var topBar: some View {
        #if os(iOS)
        let compact = sceneGeometry.usesCompactPlayerChrome
        #else
        let compact = false
        #endif
        return HStack(spacing: compact ? 8 : 16) {
            Button(action: onExit) {
                toolbarLabel("Library", systemImage: "chevron.left", compact: compact)
            }
            .fixedSize()
            .accessibilityLabel("Library")
            .accessibilityIdentifier("exit-game")
            if !compact { Spacer(minLength: 0) }
            Text(session.status)
                .font(.caption)
                .lineLimit(compact ? 1 : 2)
                .minimumScaleFactor(compact ? 1 : 0.75)
                .multilineTextAlignment(.center)
                .truncationMode(.tail)
                .layoutPriority(compact ? -1 : 0)
                .frame(maxWidth: compact ? .infinity : nil, alignment: .center)
                .foregroundStyle(.white.opacity(0.7))
                .accessibilityIdentifier("session-status")
            if session.cheatsActive {
                Text("Cheats on")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.85), in: Capsule())
                    .foregroundStyle(.black)
                    .fixedSize()
                    .accessibilityIdentifier("cheats-on-badge")
            }
            if !compact { Spacer(minLength: 0) }
            Button { session.openMenu() } label: {
                toolbarLabel("Menu", systemImage: "line.3.horizontal", compact: compact)
            }
            .fixedSize()
            .disabled(session.isSyncing || session.pendingConflict != nil)
            .help("In-game menu (hold Select + Start for 1 second, or hold Home on a controller)")
            .accessibilityLabel("Menu")
            .accessibilityIdentifier("open-menu")
            Button { session.openControls() } label: {
                toolbarLabel("Controls", systemImage: "gamecontroller", compact: compact)
            }
            .fixedSize()
            .disabled(session.isSyncing || session.pendingConflict != nil)
            .accessibilityLabel("Controls")
            .accessibilityIdentifier("open-controls")
            #if os(iOS)
            if isUnfolded && postureSource.mode != .off {
                Button { halfFoldedMode.toggle() } label: {
                    toolbarLabel(
                        "player.hud.half_fold".localizedString,
                        systemImage: chrome.isHalfFolded ? "rectangle.split.1x2.fill" : "rectangle.split.1x2",
                        compact: compact)
                }
                .fixedSize()
                .foregroundStyle(chrome.isHalfFolded ? Brand.Colors.redText : .white)
                .disabled(session.isSyncing || session.pendingConflict != nil || postureSource.posture.isHalfFolded)
                .accessibilityLabel("controls.duo.half_folded".localized)
                .accessibilityValue(chrome.isHalfFolded ? "On" : "Off")
                .accessibilityIdentifier("toggle-half-fold")
            }
            #endif
            Button { session.openSaveSlots(preferEmpty: true) } label: {
                toolbarLabel("Save", systemImage: "square.and.arrow.down", compact: compact)
            }
            .fixedSize()
            .disabled(session.isSyncing || session.pendingConflict != nil)
            .help("Save or load a save state")
            .accessibilityLabel("Save")
            .accessibilityIdentifier("save-state")
        }
        .buttonStyle(.borderless)
        .lineLimit(1)
        .padding(.horizontal, compact ? 8 : 16)
        .padding(.vertical, 10)
        .background(playerBackdrop, ignoresSafeAreaEdges: .all)
    }

    /// Cheats and Swap Disc live in the in-game menu; their keyboard shortcuts still work from the game.
    private var keyboardShortcuts: some View {
        ZStack {
            if session.supportsCheats {
                Button("Cheats") { session.openCheatPicker() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            if session.diskCount > 1 {
                Button("Swap disc") { session.openDiscPicker() }
                    .keyboardShortcut("d", modifiers: .command)
            }
        }
        .disabled(session.isSyncing || session.pendingConflict != nil)
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func toolbarLabel(_ title: String, systemImage: String, compact: Bool) -> some View {
        if compact {
            Image(systemName: systemImage).frame(width: 32, height: 32)
        } else {
            Label(title, systemImage: systemImage)
        }
    }

    private var screenView: some View {
        EmulatorScreen(session: session)
            .accessibilityIdentifier("emulator-screen")
            .overlay(alignment: .topLeading) {
                if showPerformanceOverlay {
                    Text(performanceOverlayText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.58), in: Capsule())
                        .accessibilityIdentifier("performance-overlay")
                        .padding(.top, 8)
                        .padding(.leading, 8)
                        .allowsHitTesting(false)
                }
            }
            #if os(iOS)
            .contentShape(Rectangle())
            .onTapGesture { topBarAutoHide.toggle() }
            #endif
    }

    #if os(iOS)
    private func compactBand(width: CGFloat, preferences: TouchControllerPreferences) -> TouchControlSizing.UnfoldedBand {
        TouchControlSizing.compactCustomBand(layout: session.input.layout,
            availableSize: CGSize(width: width, height: sceneGeometry.usableBounds.height),
            preferences: preferences)
    }
    #endif

    private var standardBody: some View {
        VStack(spacing: 0) {
            screenView
                #if os(iOS)
                .frame(maxWidth: isUnfolded ? .infinity : nil, maxHeight: isUnfolded ? .infinity : nil)
                .ignoresSafeArea(edges: !isUnfolded && chrome.isFullScreen ? .all : [])
                #endif
            #if os(iOS)
            if chrome.showsTouchControls {
                let preferences = touchPreferences
                if isUnfolded {
                    let band = TouchControlSizing.unfoldedBand(
                        layout: session.input.layout, posture: postureSource.posture,
                        availableSize: sceneGeometry.usableBounds.size, buttonSize: preferences.size, reach: preferences.reach,
                        preferences: preferences)
                    TouchControls(input: session.input, availableWidth: sceneGeometry.usableBounds.width,
                                  preferences: preferences,
                                  band: band, touchReset: session.touchReset)
                        .frame(height: band.size.height)
                        .transition(.identity)
                } else {
                    let width = playerWidth > 0 ? playerWidth : 375
                    let band = preferences.usesCustomGeometry && !sceneGeometry.usesPortraitTouchControls
                        ? compactBand(width: width, preferences: preferences) : nil
                    TouchControls(input: session.input, availableWidth: width, preferences: preferences, band: band,
                                  touchReset: session.touchReset)
                        .containerRelativeFrame(.horizontal)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            #endif
        }
    }

    #if os(iOS)
    private var halfFoldedBody: some View {
        let metrics = HalfFoldedLayout.Metrics.compute(
            usableSize: sceneGeometry.usableBounds.size,
            safeAreaInsets: sceneGeometry.safeAreaInsets)
        let quickStripHeight: CGFloat = 40
        let controlsHeight = max(0, metrics.bottomHeight - quickStripHeight)
        return VStack(spacing: 0) {
            screenView
                .frame(maxWidth: .infinity, minHeight: metrics.topHeight, maxHeight: metrics.topHeight)
                .clipped()

            ZStack {
                Color.black
                Rectangle()
                    .fill(.white.opacity(0.10))
                    .frame(height: 1)
            }
            .frame(maxWidth: .infinity, minHeight: metrics.hingeClearance, maxHeight: metrics.hingeClearance)
            .accessibilityIdentifier("half-fold-hinge")

            if chrome.showsTouchControls {
                let preferences = touchPreferences
                let band = TouchControlSizing.halfFoldedBand(
                    layout: session.input.layout,
                    availableSize: CGSize(width: metrics.totalSize.width, height: controlsHeight),
                    buttonSize: preferences.size, reach: preferences.reach, preferences: preferences)
                VStack(spacing: 0) {
                    halfFoldQuickStrip
                        .frame(height: quickStripHeight)
                    Spacer(minLength: 0)
                    TouchControls(input: session.input, availableWidth: metrics.totalSize.width,
                                  preferences: preferences,
                                  band: band, touchReset: session.touchReset)
                        .frame(height: band.size.height)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: metrics.bottomHeight, maxHeight: metrics.bottomHeight)
                .background(Self.touchDeckBackdrop)
                .accessibilityIdentifier("half-fold-touch-deck")
            } else {
                Color.black
                    .frame(maxWidth: .infinity, minHeight: metrics.bottomHeight, maxHeight: metrics.bottomHeight)
                    .accessibilityIdentifier("half-fold-tabletop-base")
            }
        }
    }

    private var halfFoldQuickStrip: some View {
        HStack(spacing: 12) {
            Button { session.openMenu() } label: {
                Label("Menu", systemImage: "line.3.horizontal")
            }
            .accessibilityIdentifier("half-fold-menu")
            Button { session.openSaveSlots(preferEmpty: true) } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier("half-fold-save")
            Spacer(minLength: 0)
            Button { session.openControls() } label: {
                Label("Controls", systemImage: "gamecontroller")
            }
            .accessibilityIdentifier("half-fold-controls")
            if postureSource.posture != .halfFolded {
                Button { halfFoldedMode = false } label: {
                    Label("Exit Half-Fold", systemImage: "rectangle.expand.vertical")
                }
                .accessibilityIdentifier("half-fold-exit")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white.opacity(0.75))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .background(Color(white: 0.11))
        .overlay(alignment: .bottom) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("half-fold-quick-strip")
    }
    #endif
}

/// "Swap disc" sheet over the paused game. Arrow keys / d-pad move, Return / A inserts, Esc / B cancels;
/// number keys pick a disc directly.
struct DiscPicker: View {
    @Bindable var session: GameSession

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Swap disc").font(.title3.bold())
            Text("Disc \(session.currentDisk + 1) of \(session.diskCount) is in the tray.")
                .font(.callout)
                .foregroundStyle(.secondary)
            VStack(spacing: 6) {
                ForEach(0..<session.diskCount, id: \.self) { index in
                    row(index)
                }
            }
            HStack {
                Text("↑↓ choose · Return/A insert · Esc/B cancel")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { session.closeDiscPicker(inserting: nil) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("swap-disc-cancel")
            }
        }
        .padding(22)
        .frame(width: 340)
        .brandPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Swap disc")
        .accessibilityIdentifier("swap-disc-picker")
    }

    private func row(_ index: Int) -> some View {
        let isSelected = index == session.discSelection
        let inTray = index == session.currentDisk
        return Button { session.closeDiscPicker(inserting: index) } label: {
            HStack {
                Image(systemName: inTray ? "opticaldisc.fill" : "opticaldisc")
                Text(session.discLabel(index) ?? "Disc \(index + 1) of \(session.diskCount)")
                Spacer()
                if inTray { Text("In tray").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(isSelected ? .white : Brand.Colors.ink)
            .background(isSelected ? Brand.Colors.red : Brand.Colors.card,
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(index < 9 ? KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: []) : nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(inTray ? "Already in the tray" : "Inserts this disc")
        .accessibilityIdentifier("swap-disc-\(index + 1)")
    }
}

/// Pause menu over the game. D-pad/stick moves, bottom face button or Start chooses, right face button,
/// Select or Home closes.
struct InGameMenu: View {
    @Bindable var session: GameSession
    @State private var autosavedAgo = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.game.title).font(.title3.bold()).lineLimit(1)
            Text(autosavedAgo).font(Brand.eyebrow).tracking(1.2).foregroundStyle(Brand.Colors.ink3)
            VStack(spacing: 6) {
                ForEach(Array(session.menuItems.enumerated()), id: \.element) { index, item in
                    Button { session.choose(item) } label: {
                        Text(item.displayTitle)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(index == session.menuSelection ? .white : Brand.Colors.ink)
                            .background(index == session.menuSelection ? Brand.Colors.red : Brand.Colors.card,
                                        in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == session.menuSelection ? .isSelected : [])
                    .accessibilityIdentifier(item == .restart ? "menu-restart" : "menu-\(item.rawValue)")
                }
            }
            HStack {
                Text("↑↓ choose · A/Start select · B/Select close")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { session.closeMenu() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("menu-close")
            }
        }
        .padding(22)
        .frame(width: 320)
        .brandPanel()
        .onAppear {
            autosavedAgo = GameSession.autosaveLabel(session.timeSinceLastAutosave)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("in-game-menu")
        .confirmationDialog("Restart the game?", isPresented: $session.isConfirmingRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                session.restart()
                session.closeMenu()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Unsaved progress since your last in-game save will be lost. In-game saves are kept.")
        }
    }
}

/// Shown when a player's controller disconnects mid-game; the game stays paused until they continue.
struct DisconnectPrompt: View {
    let session: GameSession
    let name: String
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    #endif

    private var reconnectedPort: Int? {
        guard let id = session.reconnectedControllerID else { return nil }
        return ControllerHub.shared.assignments.slots.firstIndex(of: id)
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "gamecontroller").font(.largeTitle)
            Text(reconnectedPort == nil ? "Reconnect controller" : "controls.disconnect.connected".localized)
                .font(.title3.bold())
            Group {
                if let port = reconnectedPort {
                    Text(String.localizedStringWithFormat("controls.disconnect.new_assignment".localizedString, port + 1))
                } else {
                    fallbackMessage
                }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            Button("Continue") { session.dismissDisconnect() }
                .buttonStyle(BrandPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("disconnect-continue")
        }
        .padding(24)
        .frame(width: 320)
        .brandPanel()
        .accessibilityIdentifier("disconnect-prompt")
    }

    private var fallbackMessage: Text {
        #if os(iOS)
        let fallback = "the touch controls"
        if postureSource.posture.isUnfolded && ControllerHub.shared.hasConnectedController {
            return Text(String.localizedStringWithFormat("controls.disconnect.continue_without_touch".localizedString, name))
        }
        #else
        let fallback = "the keyboard"
        #endif
        return Text("\(name) disconnected. Reconnect it, or continue with \(fallback).")
    }
}

#if os(macOS)
/// The Mac player's window: full screen while a game runs (back to a window on exit if the game put it there),
/// and the pointer hides with the top bar.
@MainActor
final class PlayerWindow {
    private weak var window: NSWindow?
    private var enteredFullScreen = false

    func attach(_ newWindow: NSWindow?) {
        guard let newWindow, newWindow !== window else { return }
        window = newWindow
        guard !newWindow.styleMask.contains(.fullScreen),
              ProcessInfo.processInfo.environment["SUPERSEMU_PLAYER_FULLSCREEN"] != "off" else { return }
        enteredFullScreen = true
        // Next run loop pass: the window may still be laying out the new player view.
        DispatchQueue.main.async { [weak newWindow] in
            guard let newWindow, !newWindow.styleMask.contains(.fullScreen) else { return }
            newWindow.toggleFullScreen(nil)
        }
    }

    func detach() {
        defer { enteredFullScreen = false }
        guard enteredFullScreen, let window, window.styleMask.contains(.fullScreen) else { return }
        window.toggleFullScreen(nil)
    }

    func hideCursorUntilMouseMoves() {
        guard NSApp.isActive, let window, window.isKeyWindow, window.frame.contains(NSEvent.mouseLocation) else { return }
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    /// A menu or prompt opened from the keyboard brings the pointer back with the bar.
    func showCursor() {
        NSCursor.setHiddenUntilMouseMoves(false)
    }
}

struct PlayerWindowReader: NSViewRepresentable {
    let playerWindow: PlayerWindow

    final class ReaderView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onWindow = { [playerWindow] in playerWindow.attach($0) }
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) {
        view.onWindow = nil
    }
}
#endif
