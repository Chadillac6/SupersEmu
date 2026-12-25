import SupersEmuKit
import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct SupersEmuApp: App {
    @State private var library: GameLibrary
    @State private var server: ServerSession
    @State private var downloads: DownloadCenter
    @State private var bios: BIOSCenter

    init() {
        #if os(iOS)
        StartupReset.performIfRequested(root: AppPaths.root)
        #endif
        _library = State(initialValue: GameLibrary())
        _server = State(initialValue: ServerSession())
        _downloads = State(initialValue: DownloadCenter())
        _bios = State(initialValue: BIOSCenter())
        BrandFonts.register()
        #if os(macOS)
        ServerStatusMonitor.shared.startPolling()
        _ = AppUpdater.shared
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if os(iOS)
            IOSSceneLayout {
                RootView()
            }
            .environment(library)
            .environment(server)
            .environment(downloads)
            .environment(bios)
            #else
            RootView()
                .environment(library)
                .environment(server)
                .environment(downloads)
                .environment(bios)
                .serverModeLaunchHook()
            #endif
        }
        #if os(macOS)
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateMenu(updater: AppUpdater.shared)
            }
        }
        #endif
        #if os(macOS)
        ServerModeScene()
        ServerMenuBar()
        Settings {
            NavigationStack {
                ControlsView()
            }
            .environment(server)
        }
        #endif
    }
}

#if os(iOS)
private struct IOSSceneLayout<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var postureSource = ScenePostureSource()
    @State private var windowGeometry = SceneGeometry()
    @ViewBuilder let content: () -> Content

    private struct GeometrySample: Equatable {
        let geometry: SceneGeometry
        let hasActiveFold: Bool

        init(_ proxy: GeometryProxy) {
            geometry = SceneGeometry(usableSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
            #if SUPERSEMU_HAS_RESERVED_REGIONS
            if #available(iOS 27.1, *) {
                hasActiveFold = !proxy.reservedRegions(kind: .division).isEmpty
                return
            }
            #endif
            hasActiveFold = false
        }
    }

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.sceneGeometry, SceneGeometry(
                usableSize: windowGeometry.usableBounds.size, safeAreaInsets: windowGeometry.safeAreaInsets,
                horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass))
            .environment(postureSource)
            .background {
                Color.clear
                    .onGeometryChange(for: GeometrySample.self) { proxy in
                        GeometrySample(proxy)
                    } action: {
                        windowGeometry = $0.geometry
                        postureSource.update(sceneSize: $0.geometry.usableBounds.size, hasActiveFold: $0.hasActiveFold)
                    }
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
            .background {
                SceneWindowReader(onChange: postureSource.attach(to:))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .background {
                if postureSource.posture.isUnfolded {
                    Brand.Colors.paper.ignoresSafeArea()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.modeDidChangeNotification)) { _ in
                postureSource.update()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { postureSource.update() }
            }
    }
}

private struct SceneWindowReader: UIViewRepresentable {
    let onChange: (UIWindow?) -> Void

    func makeUIView(context: Context) -> WindowView {
        WindowView(onChange: onChange)
    }

    func updateUIView(_ view: WindowView, context: Context) {
        view.onChange = onChange
    }

    final class WindowView: UIView {
        var onChange: (UIWindow?) -> Void

        init(onChange: @escaping (UIWindow?) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                onChange(window)
            }
        }
    }
}
#endif

struct RootView: View {
    @Environment(GameLibrary.self) private var library
    @Environment(ServerSession.self) private var server
    @Environment(DownloadCenter.self) private var downloads
    @Environment(BIOSCenter.self) private var bios
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    @State private var showsUnfoldPrompt = false
    @State private var showsSuspendedGamePrompt = false
    #endif
    #if os(macOS)
    @State private var systemAppearance = SystemAppearance()
    @Environment(\.openWindow) private var openWindow
    @State private var pendingUpdateNotice: PendingUpdateNotice?
    #endif
    @AppStorage("onboardingSkipped") private var onboardingSkipped = false
    @State private var playing: GameSession?
    @State private var preparingLaunch: UUID?
    @State private var isClosingGame = false
    @State private var lifecycle = ScenePlayLifecycle()
    @State private var showsLaunchSplash = LaunchSplash.claimColdLaunch()

    /// M0 flows (and test launches with SUPERSEMU_IMPORT_DIR) go straight to the local library.
    private var showsOnboarding: Bool {
        let env = ProcessInfo.processInfo.environment
        return !server.isPaired && !onboardingSkipped && env["SUPERSEMU_IMPORT_DIR"] == nil && env["SUPERSEMU_SKIP_ONBOARDING"] == nil
    }

    var body: some View {
        ZStack {
            if let session = playing, !lifecycle.needsResume {
                PlayerView(session: session, onExit: endGame)
                    .disabled(isClosingGame)
            } else if showsOnboarding && !lifecycle.needsResume {
                OnboardingView { onboardingSkipped = true }
            } else {
                LibraryView(
                    onPlay: { game in Task { await launch(game) } },
                    onStartFresh: { game in Task { await launch(game, startFresh: true) } },
                    onKeepLocal: { game, remote in Task { await launch(game, keepLocalOver: remote) } }
                )
                #if os(iOS)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if lifecycle.needsResume { foldResumeBanner }
                }
                #endif
            }
        }
        #if os(iOS)
        .alert("Unfold to play", isPresented: $showsUnfoldPrompt) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Open your device, then choose the game again.")
        }
        .alert("Game paused", isPresented: $showsSuspendedGamePrompt) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Resume or end the paused session from the library before starting another game.")
        }
        #if DEBUG
        .onOpenURL { url in
            postureSource.inject(url)
            updatePlayContext()
        }
        #endif
        #endif
        #if os(macOS)
        .environment(\.colorScheme, playing != nil ? .dark : systemAppearance.colorScheme)
        #endif
        .overlay {
            if showsLaunchSplash && playing == nil {
                LaunchSplash {
                    showsLaunchSplash = false
                }
            }
        }
        .task {
            #if os(macOS)
            AppUpdater.shared.finishServerUpdateIfNeeded()
            #if DEBUG
            if UpdateStatus.previewName(arguments: ProcessInfo.processInfo.arguments) == "whatsNew" {
                pendingUpdateNotice = PendingUpdateNotice(
                    version: "0.0.6",
                    build: "preview",
                    notes: "• Improved frame pacing\n• Clearer update status\n• Bug fixes and performance improvements"
                )
            } else {
                pendingUpdateNotice = AppUpdater.shared.consumePendingUpdateNotice()
            }
            #else
            pendingUpdateNotice = AppUpdater.shared.consumePendingUpdateNotice()
            #endif
            #endif
            SaveSync.shared.provider.use({ [server] in server.client() }, reachable: { [server] in server.isReachable })
            await server.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { FreezeMonitor.shared.stop() }
            if phase == .active {
                library.refresh()
                Task { await server.refresh() }
            }
        }
        .onChange(of: playing != nil) { _, isPlaying in
            if isPlaying { showsLaunchSplash = false }
        }
        .onChange(of: playContext, initial: true) { _, _ in updatePlayContext() }
        .onDisappear {
            preparingLaunch = nil
            if playing == nil { lifecycle.clearGame() }
            endGame()
        }
        // Every successful refresh (including a LAN -> public URL switch) retries queued saves; overlapping
        // flushes coalesce inside the engine.
        .onChange(of: server.lastRefreshed) { _, refreshed in
            if refreshed != nil { server.freezeSharing.flush(using: server) }
            if refreshed != nil { Task { await SaveSync.shared.engine.flush() } }
            if refreshed != nil { Task { await bios.sync(using: server) } }
            if refreshed != nil { Task { await CheatLibrary.shared.sync() } }
        }
        #if os(macOS)
        .onOpenURL { url in
            guard url.host == "server-mode" else { return }
            ServerModeNavigation.shared.requested = .server
            openWindow(id: ServerModeScene.windowID)
        }
        .sheet(item: $pendingUpdateNotice) { notice in
            UpdateWhatsNewSheet(notice: notice)
        }
        #endif
    }

    /// Disc games need their BIOS in the system directory before the core loads them.
    private func launch(_ game: Game, startFresh: Bool = false, keepLocalOver: SaveRevision? = nil) async {
        updatePlayContext()
        #if os(iOS)
        if lifecycle.needsResume, lifecycle.offersResume {
            showsSuspendedGamePrompt = true
            return
        }
        #endif
        guard playing == nil, preparingLaunch == nil, !isClosingGame else { return }
        guard lifecycle.allowsPlay else {
            #if os(iOS)
            showsUnfoldPrompt = !playContext.posture.allowsGameLaunch
            #endif
            return
        }
        server.watchForFreeze(.launch, system: GameSession.system(for: game), downloaded: true)
        let request = UUID()
        preparingLaunch = request
        defer {
            if preparingLaunch == request { preparingLaunch = nil }
        }
        if let system = downloads.downloaded[game.id]?.detail.game.system, system.requiresBIOS {
            await bios.sync(using: server)
            guard preparingLaunch == request else { return }
            updatePlayContext()
            guard !bios.isMissing(system) else {
                lifecycle.clearGame()
                return
            }
        }
        playing = GameSession(game: game, startFresh: startFresh, keepLocalOver: keepLocalOver)
        updatePlayContext()
    }

    private var playContext: ScenePlayLifecycle.Context {
        #if os(iOS)
        .init(phase: scenePhase == .active ? .active : scenePhase == .background ? .background : .inactive,
              posture: postureSource.posture)
        #else
        .init(phase: scenePhase == .background ? .background : .active, posture: .unknown)
        #endif
    }

    private func updatePlayContext() {
        let update = lifecycle.update(playContext, hasGame: playing != nil || preparingLaunch != nil)
        playing?.updateScene(allowsPlay: lifecycle.allowsPlay, phase: lifecycle.context.phase, transition: update)
        if update.folded { library.refresh() }
    }

    private func endGame() {
        guard !isClosingGame, let session = playing else { return }
        isClosingGame = true
        Task {
            await session.stop()
            playing = nil
            lifecycle.clearGame()
            isClosingGame = false
            library.refresh()
            downloads.reload()
        }
    }

    #if os(iOS)
    private var foldResumeBanner: some View {
        HStack {
            if let session = playing {
                Text(session.game.title).lineLimit(1)
            } else {
                Text("Game launch paused")
            }
            Spacer()
            if lifecycle.offersResume {
                Button("Resume") {
                    updatePlayContext()
                    guard lifecycle.resume() else { return }
                    updatePlayContext()
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .disabled(isClosingGame || playing == nil)
                .accessibilityIdentifier("resume-folded-game")
                Button("End session") {
                    if playing != nil { endGame() }
                    else {
                        preparingLaunch = nil
                        lifecycle.clearGame()
                    }
                }
                .disabled(isClosingGame)
            } else {
                Label("Unfold to play", systemImage: "rectangle.expand.vertical")
            }
        }
        .padding(12)
        .background(Brand.Colors.surface)
        .foregroundStyle(Brand.Colors.ink)
    }
    #endif
}

#if os(macOS)
private struct UpdateWhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss
    let notice: PendingUpdateNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Updated to \(notice.version)")
                .font(.title2.bold())
            ScrollView {
                Text(notice.notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(minWidth: 420, minHeight: 280)
    }
}
#endif

#if os(macOS)
/// The app-wide light/dark setting, read from AppKit rather than the SwiftUI environment.
/// SwiftUI kept the library window dark after the player's dark scheme went away, so RootView sets the scheme itself.
@MainActor @Observable
final class SystemAppearance {
    private(set) var colorScheme: ColorScheme
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init(application: NSApplication = .shared) {
        colorScheme = Self.colorScheme(of: application.effectiveAppearance)
        observation = application.observe(\.effectiveAppearance) { [weak self] application, _ in
            MainActor.assumeIsolated {
                self?.colorScheme = Self.colorScheme(of: application.effectiveAppearance)
            }
        }
    }

    nonisolated static func colorScheme(of appearance: NSAppearance) -> ColorScheme {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
}
#endif
