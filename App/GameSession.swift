import Foundation
import Observation
import QuartzCore
import Darwin
import SupersEmuKit

#if os(macOS)
import AppKit
#endif

@MainActor
private final class DisplayLinkProxy: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) { self.action = action }
    @objc func tick() { action() }
}

@MainActor
@Observable
final class GameSession {
    let game: Game
    private(set) var status = ""
    private(set) var errorMessage: String?
    private(set) var hasManualState: Bool
    private(set) var isShowingSaveSlots = false
    private(set) var saveSlots: [SaveSlotInfo] = []
    /// A save another device made while this game is open; offered as a "Load" banner, never loaded on its own.
    private(set) var newerElsewhere: SaveRevision?
    @ObservationIgnored private var dismissedNewerSaves: Set<String> = []
    @ObservationIgnored private var newerSaveWatch: Task<Void, Never>?
    @ObservationIgnored private var lastAutoScreenshotUpload: Date?
    var slotNavigator = SaveSlotNavigator()
    /// A newer save from another device; the game waits until the player picks which copy to continue.
    private(set) var pendingConflict: SaveConflict?
    private(set) var isSyncing = false
    /// Discs the core can swap between (from the game's .m3u); the player offers "Swap disc" when > 1.
    private(set) var diskCount = 0
    /// Zero-based index of the inserted disc.
    private(set) var currentDisk = 0
    /// The disc picker is open; the game stays paused until it closes.
    private(set) var isChoosingDisc = false
    /// Highlighted row in the disc picker (zero-based).
    var discSelection = 0
    /// The in-game menu (Select+Start held 1 s, long-press Home/Guide, or the Menu button) is open; the game is paused.
    private(set) var isMenuOpen = false
    /// Saved cheats for this game (enabled or not) and what the core did with each enabled one.
    private var cheats: [CheatRecord] = []
    private var bundledCheats: [BundledCheat] = []
    private var bundledSelections: [UUID: CheatRecord] = [:]
    private(set) var cheatStates: [UUID: CheatRunState] = [:]
    /// The in-game Cheats list is open; the game stays paused until it closes.
    private(set) var isChoosingCheat = false
    var cheatSelection = 0
    private(set) var coreSupportsCheats = false
    var menuSelection = 0
    var isConfirmingRestart = false
    var isShowingControls = false {
        didSet {
            guard oldValue, !isShowingControls, controlsFromTopBar else { return }
            controlsFromTopBar = false
            closeMenu()
        }
    }
    /// Controls opened from the top bar go straight back to the game when closed, not to the menu.
    @ObservationIgnored private var controlsFromTopBar = false
    /// Set when the player picks "Exit to Library" from the in-game menu.
    private(set) var wantsExit = false
    /// A player's controller went away mid-game; the game stays paused until they resume.
    private(set) var disconnectedController: String?
    private(set) var reconnectedControllerID: String?
    var showsDisconnectPrompt: Bool {
        disconnectedController != nil && !isMenuOpen && !isChoosingDisc && !isChoosingCheat && !isShowingSaveSlots
    }

    @ObservationIgnored let input = GameInput()
    @ObservationIgnored private weak var displayLayer: CALayer?
    @ObservationIgnored private var lastFrame: CGImage?
    @ObservationIgnored private var host: SELibretroHost?
    @ObservationIgnored private var emulationLoop: EmulationLoop?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var displayLinkProxy: DisplayLinkProxy?
    #if os(macOS)
    @ObservationIgnored private weak var presentationScreen: NSScreen?
    #endif
    @ObservationIgnored private var lastAutosave = ContinuousClock.now
    @ObservationIgnored private var lastSuccessfulAutosave: ContinuousClock.Instant?
    @ObservationIgnored private let sync: SaveSync
    @ObservationIgnored private let conflictChoice = ScenePrompt<SaveConflictChoice>()
    @ObservationIgnored private var pendingDiscard: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var sceneReady: CheckedContinuation<Void, Never>?
    private(set) var allowsPlay = false
    private(set) var touchReset = 0
    @ObservationIgnored private var suppressHeldInput = false
    @ObservationIgnored private var needsCheatRefresh = false
    @ObservationIgnored private var cheatRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var scenePhase = ScenePlayLifecycle.Phase.inactive
    @ObservationIgnored private var lifecycleCheckpoint = LifecycleCheckpoint()
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var core: SaveCore?
    @ObservationIgnored private var performanceStats = PerformanceStats()
    @ObservationIgnored private var autoGraphicsWatch: AutoGraphicsWatch?
    @ObservationIgnored private var hostFramesPerSecond = 60.0
    @ObservationIgnored private var hostSampleRate = 48_000.0
    @ObservationIgnored private var diagnosticsLog: DiagnosticsLog?
    @ObservationIgnored private var lastLayoutDescription = ""
    @ObservationIgnored private var pendingDiagnosticsEvents: [String] = []
    @ObservationIgnored private var pickerTimer: Timer?
    @ObservationIgnored private var pickerOutputs: [PadOutput] = []

    var timeSinceLastAutosave: Duration? { lastSuccessfulAutosave.map { .now - $0 } }
    /// The chord opens the picker only after it has been released since it last fired.
    @ObservationIgnored private var chordArmed = true
    @ObservationIgnored private var hotkeyHeldSince: ContinuousClock.Instant?
    @ObservationIgnored private let startFresh: Bool
    /// Set by "Use this device's save" on the game page: this copy replaces the newer one from another device.
    @ObservationIgnored private let keepLocalOver: SaveRevision?
    @ObservationIgnored private var needsFreshCheckpoint = false
    @ObservationIgnored private var saveSlotsFromMenu = false
    /// False after the menu opens until the hotkey is released, so a still-held hotkey doesn't reopen it.
    @ObservationIgnored private var hotkeyArmed = true
    @ObservationIgnored private var overlayTimer: Timer?
    @ObservationIgnored private var overlayHeld: Set<PadInput> = []
    @ObservationIgnored private var controllerObservers: [NSObjectProtocol] = []

    private static let autosaveInterval = Duration.seconds(30)

    private var slotStore: SaveSlotStore {
        SaveSlotStore(directory: AppPaths.stateDirectory(for: game.id))
    }

    private var isPresentationRunning: Bool {
        displayLink != nil || timer != nil
    }

    init(game: Game, startFresh: Bool = false, keepLocalOver: SaveRevision? = nil, sync: SaveSync? = nil) {
        self.game = game
        self.startFresh = startFresh
        self.keepLocalOver = keepLocalOver
        self.sync = sync ?? .shared
        let initialSlots = SaveSlotStore(directory: AppPaths.stateDirectory(for: game.id)).slots()
        saveSlots = initialSlots
        hasManualState = initialSlots.contains { !$0.isEmpty }
        input.layout = ConsoleLayout.forSystem(SystemID(rawValue: Self.system(for: game)) ?? .snes)
        input.gameID = game.id
        #if DEBUG
        // UI-only stub for overlay screenshots of consoles without a test ROM: SUPERSEMU_DEBUG_LAYOUT=n64.
        if let raw = ProcessInfo.processInfo.environment["SUPERSEMU_DEBUG_LAYOUT"], let system = SystemID(rawValue: raw) {
            input.layout = ConsoleLayout.forSystem(system)
        }
        #endif
    }

    /// `SystemID` raw value for the game ("snes", "n64", ...), which picks the controller layout.
    static func system(for game: Game) -> String {
        CoreRegistry.systemID(forConsole: game.console)
            ?? CoreRegistry.core(forExtension: game.fileURL.pathExtension)?.systems.first
            ?? "snes"
    }

    private func start() {
        guard !isStopping, host == nil, startTask == nil, errorMessage == nil else { return }
        observeControllers()
        startTask = Task { await launch() }
    }

    private func waitForPlayableScene() async -> Bool {
        guard !Task.isCancelled else { return false }
        while !allowsPlay, !Task.isCancelled {
            await withCheckedContinuation { sceneReady = $0 }
        }
        return !Task.isCancelled
    }

    private func releaseSceneWaiter() {
        sceneReady?.resume()
        sceneReady = nil
    }

    /// Pulls newer saves from the server (if signed in) before the core reads them, then starts the game.
    private func launch() async {
        isSyncing = true
        status = "Checking for newer saves…"
        let autoState = AppPaths.autoState(for: game.id)
        // Battery saves are read when the core loads the game, so they sync before the host exists.
        await pull([SaveSync.nativeFile(for: game.id)])
        guard await waitForPlayableScene() else { return }
        let coreID = CoreRegistry.coreID(for: game.fileURL, console: game.console)
        let n64Preset = coreID == SECoreIDMupen64PlusNext
            ? N64Preset.selectedPreset(forGameID: game.id)
            : nil
        if DiagnosticsSettings.recordLogs {
            diagnosticsLog = try? DiagnosticsLog(title: game.title)
        }
        installCoreLogHandler()
        let loop = EmulationLoop(
            performanceStats: performanceStats,
            diagnosticsLog: diagnosticsLog,
            logsFrameTime: Self.logsFrameTime,
            requestAudioRestart: { [weak self] host in
                DispatchQueue.main.async { [weak self, weak host] in
                    guard let self, let host, self.host === host, self.isPresentationRunning else { return }
                    host.recoverStalledAudio()
                }
            })
        self.emulationLoop = loop
        let host: SELibretroHost
        let romURL = game.fileURL
        let gameID = game.id
        do {
            var coreOptionOverrides = n64Preset?.coreOptionOverrides ?? [:]
            if n64Preset != nil {
                let graphics = N64Graphics.load(forGameID: gameID)
                let autoCap = N64Graphics.autoCap(forGameID: gameID)
                coreOptionOverrides.merge(graphics.coreOptionOverrides(autoCap: autoCap)) { _, graphics in graphics }
                displayAspectRatio = N64Graphics.isWidescreen(forGameID: gameID) ? 16.0 / 9.0 : 4.0 / 3.0
                let resolution = graphics.effectiveResolution(autoCap: autoCap)
                autoGraphicsWatch = graphics.isAutoResolution && resolution > .native
                    ? AutoGraphicsWatch(resolution: resolution) : nil
            }
            SELibretroHost.pendingCoreOptionOverrides = coreOptionOverrides
            host = try await loop.createHost {
                try SELibretroHost(
                    coreID: coreID,
                    romURL: romURL,
                    saveRAMURL: AppPaths.saveRAM(for: gameID),
                    systemDirectory: AppPaths.system)
            }
        } catch {
            abortLaunch(loop, event: "start failed", errorMessage: error.localizedDescription)
            return
        }
        guard !Task.isCancelled else {
            abortLaunch(loop)
            return
        }
        self.host = host
        guard let hostInfo = loop.perform({ $0.map(HostInfo.init) }) ?? nil else {
            abortLaunch(loop)
            return
        }
        hostSampleRate = hostInfo.sampleRate
        hostFramesPerSecond = hostInfo.framesPerSecond
        loop.setFramesPerSecond(hostInfo.framesPerSecond)
        startDiagnostics(
            coreName: hostInfo.coreName,
            coreVersion: hostInfo.coreVersion,
            sampleRate: hostInfo.sampleRate,
            framesPerSecond: hostInfo.framesPerSecond,
            coreOptions: hostInfo.coreOptions,
            n64Preset: n64Preset)
        coreSupportsCheats = hostInfo.supportsCheats && CheatCodec.supportsCheats(systemID)
        if coreSupportsCheats {
            async let bundled = BundledCheatLibrary.shared.matches(gameID: gameID, system: systemID, romURL: romURL)
            let saved = await CheatLibrary.shared.load(gameID)
            setSavedCheats(saved)
            bundledCheats = await bundled
        }
        diskCount = hostInfo.diskCount
        currentDisk = hostInfo.currentDisk
        #if DEBUG
        if diskCount < 2, let stub = Self.debugDiscCount { diskCount = stub }
        #endif
        let core = SaveCore(id: hostInfo.coreID, version: hostInfo.coreVersion)
        self.core = core
        InstalledCores.record(core)
        guard await waitForPlayableScene() else { return }
        let stateFiles = SaveSlotStore.slots.map { SaveSync.manualFile(for: game.id, slot: $0, core: core) }
        if !startFresh, let remote = keepLocalOver, FileManager.default.fileExists(atPath: autoState.path) {
            let file = SaveSync.autoFile(for: game.id, core: core)
            try? await sync.engine.resolve(SaveConflict(line: file.line, remote: remote), choice: .keepLocal, file: file)
        }
        let pulled = await pull(startFresh
            ? stateFiles
            : [SaveSync.autoFile(for: game.id, core: core)] + stateFiles)
        guard await waitForPlayableScene() else { return }
        isSyncing = false
        completeLifecycleCheckpoint()
        refreshSaveSlots()
        if startFresh {
            do {
                try AutoStateCheckpoint.moveAside(autoState)
            } catch {
                abortLaunch(loop, event: "stop",
                            errorMessage: "Couldn't preserve the previous resume point: \(error.localizedDescription)")
                return
            }
            // If the app exits before this checkpoint, the old resume point can return on the next launch.
            needsFreshCheckpoint = true
            _ = loop.perform { _ in loop.markCheckpointChanged() }
            status = "Started over"
        } else {
            status = pulled ?? ""
            let autoState = AppPaths.autoState(for: game.id)
            if FileManager.default.fileExists(atPath: autoState.path) {
                do {
                    try loop.perform { try $0?.loadState(from: autoState) }
                    diagnosticsLog?.appendEvent("save-state load auto")
                    if let modified = try? autoState.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                        lastSuccessfulAutosave = .now - .seconds(max(0, Date().timeIntervalSince(modified)))
                    }
                    status = pulled ?? "Resumed where you left off"
                } catch {
                    preserveIncompatibleState(at: autoState)
                    status = "Couldn't resume; old save kept, started fresh"
                }
            }
        }
        applyCheats()
        host.audioEventHandler = { [weak self] event in
            DispatchQueue.main.async { self?.recordEvent(event) }
        }
        lastAutosave = .now
        hasStarted = true
        resume()
        watchForNewerSaves()
    }

    /// What `launch()` reads from the new host on the emulation thread.
    private struct HostInfo {
        let supportsCheats: Bool
        let diskCount: Int
        let currentDisk: Int
        let coreID: String
        let coreVersion: String
        let coreName: String
        let sampleRate: Double
        let framesPerSecond: Double
        let coreOptions: [String: String]

        init(_ host: SELibretroHost) {
            supportsCheats = host.supportsCheats
            diskCount = host.diskCount
            currentDisk = host.currentDisk
            coreID = host.coreID
            coreVersion = host.coreVersion
            coreName = host.coreName
            sampleRate = host.sampleRate
            framesPerSecond = host.framesPerSecond
            coreOptions = host.coreOptions
        }
    }

    /// A failed launch disposes of its host unless the scene is already closing the session.
    private func abortLaunch(_ loop: EmulationLoop, event: String? = nil, errorMessage message: String? = nil) {
        guard !isStopping else { return }
        loop.stop()
        if let message { errorMessage = message }
        guard emulationLoop === loop else { return }
        if let event { diagnosticsLog?.appendEvent(event) }
        emulationLoop = nil
        host = nil
        SELibretroHost.logHandler = nil
        diagnosticsLog?.stop()
        diagnosticsLog = nil
        isSyncing = false
        startTask = nil
    }

    // MARK: Cheats

    var systemID: SystemID { SystemID(rawValue: Self.system(for: game)) ?? .snes }
    var supportsCheats: Bool { coreSupportsCheats }

    private func setSavedCheats(_ records: [CheatRecord]) {
        cheats = records.filter { !BundledCheat.isSelection($0) }
        bundledSelections = Dictionary(uniqueKeysWithValues: records.filter(BundledCheat.isSelection).map { ($0.id, $0) })
    }

    private func refreshCheatsAfterFold() {
        guard cheatRefreshTask == nil else { return }
        needsCheatRefresh = false
        cheatRefreshTask = Task { [weak self, gameID = game.id] in
            let records = await CheatLibrary.shared.load(gameID)
            guard let self, !self.isStopping else { return }
            self.cheatRefreshTask = nil
            self.setSavedCheats(records)
            self.applyCheats()
            self.resume()
        }
    }
    /// At least one cheat is changing the game right now (shown as a "Cheats on" badge).
    var cheatsActive: Bool { cheatStates.values.contains { $0 == .applied || $0 == .sent } }

    var cheatRows: [PlayerCheatRow] {
        bundledCheats.map { cheat in
            PlayerCheatRow(id: cheat.id, label: cheat.match.label, codes: cheat.match.codes,
                           enabled: bundledSelections[cheat.id]?.enabled ?? false, quality: cheat.match.quality)
        } + cheats.map {
            PlayerCheatRow(id: $0.id, label: $0.label, codes: [$0.code], enabled: $0.enabled, quality: nil)
        }
    }

    /// Sends every enabled, valid cheat to the core (clearing the old set first). Called after load, a state load,
    /// a restart and every toggle, so the core always holds exactly the enabled list.
    private func applyCheats() {
        guard host != nil, coreSupportsCheats else { return }
        let system = systemID
        var states: [UUID: CheatRunState] = [:]
        var ids: [UUID] = []
        var groups: [[String]] = []
        for cheat in cheatRows {
            if !cheat.enabled { states[cheat.id] = .off; continue }
            let codes = cheat.codes.compactMap { raw -> String? in
                guard case .valid(_, let code, _, _) = CheatCodec.parse(raw, system: system) else { return nil }
                return CheatCodec.coreCode(code)
            }
            guard codes.count == cheat.codes.count else {
                states[cheat.id] = .invalid
                continue
            }
            ids.append(cheat.id)
            groups.append(codes)
        }
        let outcomes = emulationLoop?.perform { host in
            CheatApplicationOutcome.replace(groups, system: system) { codes in
                (host?.applyCheats(codes) ?? []).map {
                    switch CheatOutcome(rawValue: $0.intValue) {
                    case .applied: .applied
                    case .unverified: .sent
                    default: .rejected
                    }
                }
            }
        } ?? []
        for (id, outcome) in zip(ids, outcomes) {
            switch outcome {
            case .applied: states[id] = .applied
            case .sent: states[id] = .sent
            case .rejected: states[id] = .rejected
            case .capacityExceeded: states[id] = .capacityExceeded
            }
        }
        cheatStates = states
    }

    func setCheat(_ id: UUID, enabled: Bool) {
        guard allowsPlay, !isSyncing else { return }
        let record: CheatRecord
        if let bundled = bundledCheats.first(where: { $0.id == id }) {
            var selection = bundledSelections[id] ?? bundled.selection(gameID: game.id, enabled: enabled)
            selection.setEnabled(enabled)
            bundledSelections[id] = selection
            record = selection
        } else if let index = cheats.firstIndex(where: { $0.id == id }) {
            cheats[index].setEnabled(enabled)
            record = cheats[index]
        } else {
            return
        }
        applyCheats()
        status = enabled ? "\(record.label) on" : "\(record.label) off"
        if let loop = emulationLoop {
            _ = loop.perform { _ in loop.markCheckpointChanged() }
        }
        if cheatStates[id] == .rejected { status = "\(record.label): the core didn't accept this code" }
        if cheatStates[id] == .capacityExceeded { status = "\(record.label): too many enabled cheats" }
        Task {
            do {
                try await CheatLibrary.shared.save([record])
            } catch {
                status = "\(record.label): couldn't save (\(error.localizedDescription))"
            }
        }
    }

    func openCheatPicker() {
        guard allowsPlay, !isSyncing, hasStarted, coreSupportsCheats, pendingConflict == nil,
              !isChoosingDisc, !isShowingSaveSlots else { return }
        pause()
        isMenuOpen = false
        isChoosingCheat = true
        cheatSelection = 0
        overlayHeld = navigationInputs()
        if overlayTimer == nil { startOverlayPolling() }
    }

    func closeCheatPicker() {
        guard isChoosingCheat else { return }
        isChoosingCheat = false
        if disconnectedController == nil { stopOverlayPolling() }
        #if os(macOS)
        input.releaseAll()
        #endif
        resume()
    }

    /// Fetches the server's heads for `files`, downloads newer compatible revisions and asks about conflicts.
    /// Returns a status line when a save came from another device.
    @discardableResult
    private func pull(_ files: [LocalSaveFile]) async -> String? {
        let outcomes = await sync.engine.prepare(files)
        var message: String?
        for file in files {
            guard !Task.isCancelled else { return message }
            switch outcomes[file.line.key] {
            case .downloaded(let revision) where file.line.kind == .auto:
                message = "Resumed from \(revision.deviceName ?? "another device")"
            case .downloaded(let revision) where file.line.kind == .manual:
                if let slot = manualSlot(for: file) { await recordRemoteSlot(slot, revision) }
            case .incompatible(let revision) where file.line.kind == .auto:
                // Same rule as local incompatible states: never load it, keep it, and say so.
                message = "Newer save from \(revision.deviceName ?? "another device") needs \(revision.coreID) \(revision.coreVersion); kept on server"
            case .conflict(let conflict):
                let answer = await conflictChoice.wait { pendingConflict = conflict }
                pendingConflict = nil
                // Leaving the game without answering keeps both copies untouched; we ask again next launch.
                guard let choice = answer else { return message }
                do {
                    if file.line.kind == .manual {
                        let discard = pendingDiscard
                        await discard?.value
                    }
                    try await sync.engine.resolve(conflict, choice: choice, file: file)
                    if choice == .useRemote, file.line.kind == .auto { message = "Resumed from \(conflict.deviceName)" }
                    if choice == .useRemote, file.line.kind == .manual, let slot = manualSlot(for: file) {
                        await recordRemoteSlot(slot, conflict.remote)
                    }
                } catch {
                    message = "Kept this device's save (\(error.localizedDescription))"
                }
            default:
                break
            }
        }
        refreshSaveSlots()
        return message
    }

    private func recordRemoteSlot(_ slot: Int, _ revision: SaveRevision) async {
        let screenshot = await sync.screenshot(for: revision)
        do {
            try slotStore.recordRemote(slot, savedAt: revision.createdAt, deviceName: revision.deviceName ?? "Another device",
                                       screenshotPNG: screenshot)
        } catch {
            diagnosticsLog?.appendEvent("save-state slot=\(slot) remote details not recorded: \(error.localizedDescription)")
        }
    }

    private func manualSlot(for file: LocalSaveFile) -> Int? {
        guard file.line.kind == .manual else { return nil }
        return SaveSlotStore.slot(fromLine: file.line.slot)
    }

    private func refreshSaveSlots() {
        saveSlots = slotStore.slots()
        hasManualState = saveSlots.contains { !$0.isEmpty }
    }

    /// Answers the "A newer save from <device> is available" prompt.
    func resolveConflict(_ conflict: SaveConflict, choice: SaveConflictChoice) {
        guard pendingConflict == conflict else { return }
        conflictChoice.answer(choice, allowed: allowsPlay && !isStopping)
    }

    private func startPresentation() {
        let proxy = DisplayLinkProxy { [weak self] in self?.tick() }
        let newDisplayLink: CADisplayLink?
        #if os(macOS)
        let screen = presentationScreen ?? NSScreen.main
        newDisplayLink = screen?.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick))
        #else
        newDisplayLink = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick))
        #endif
        var presentation = "timer"
        if let newDisplayLink {
            newDisplayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            newDisplayLink.add(to: .main, forMode: .common)
            displayLinkProxy = proxy
            displayLink = newDisplayLink
            presentation = "displaylink"
        } else {
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        #if os(macOS)
        let screenDescription = screen.map { " screen=\($0.localizedName)" } ?? ""
        diagnosticsLog?.appendEvent("presentation=\(presentation)\(screenDescription)")
        #else
        diagnosticsLog?.appendEvent("presentation=\(presentation)")
        #endif
    }

    private func stopPresentation() {
        timer?.invalidate()
        timer = nil
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    func attachDisplay(_ layer: CALayer?) {
        displayLayer = layer
        layer?.contents = lastFrame
    }

    func detachDisplay(_ layer: CALayer) {
        if displayLayer === layer { displayLayer = nil }
    }

    #if os(macOS)
    func setPresentationScreen(_ screen: NSScreen?) {
        guard screen != presentationScreen else { return }
        presentationScreen = screen
        guard isPresentationRunning else { return }
        stopPresentation()
        startPresentation()
    }
    #endif

    func resume() {
        // Never run frames while saves are still syncing or a conflict is waiting for an answer.
        guard allowsPlay, !isStopping, !isSyncing, let host, hasStarted, !isPresentationRunning,
              !isChoosingDisc, !isChoosingCheat, !isShowingSaveSlots, !isMenuOpen, disconnectedController == nil
        else { return }
        if needsCheatRefresh || cheatRefreshTask != nil {
            if needsCheatRefresh { refreshCheatsAfterFold() }
            return
        }
        performanceStats.resetBaseline()
        autoGraphicsWatch?.restartGracePeriod()
        if host.audioEnabled { host.startAudioEngineIfNeeded() }
        else { host.audioEnabled = true }
        emulationLoop?.setRunning(true)
        diagnosticsLog?.appendEvent("resume")
        startPresentation()
    }

    func pause() {
        let wasRunning = isPresentationRunning
        stopPresentation()
        emulationLoop?.setRunning(false)
        if wasRunning { diagnosticsLog?.appendEvent("pause") }
        #if os(macOS)
        input.releaseAll()
        #endif
    }

    private func tick() {
        guard let host else { return }
        if suppressHeldInput, input.sourceStates().allSatisfy({ state in
            state.pressed.isEmpty && [state.leftStick, state.rightStick].allSatisfy {
                abs($0.x) <= 0.15 && abs($0.y) <= 0.15
            }
        }) {
            suppressHeldInput = false
        }
        if !suppressHeldInput, menuHotkeyHeld() {
            clearHostInput()
            openMenu()
            return
        }
        let outputs = suppressHeldInput ? Array(repeating: PadOutput(), count: Int(SEInputPortCount)) : input.outputs()
        let buttons = SEJoypadButtons(rawValue: outputs[0].buttons)
        if buttons.isSuperset(of: Self.discPickerChord) {
            if diskCount > 1, chordArmed {
                chordArmed = false
                clearHostInput()
                openDiscPicker()
                return
            }
        } else {
            chordArmed = true
        }
        for (port, output) in outputs.enumerated() {
            host.setButtons(SEJoypadButtons(rawValue: output.buttons), port: port)
            host.setAnalog(.left, x: output.leftStick.x, y: output.leftStick.y, port: port)
            host.setAnalog(.right, x: output.rightStick.x, y: output.rightStick.y, port: port)
        }
        if let image = emulationLoop?.takeFrameImage() {
            lastFrame = image
            displayLayer?.contents = image
        }
        checkAutoGraphics()
        if needsFreshCheckpoint {
            needsFreshCheckpoint = false
            scheduleAutosave(preservingStatus: true)
        } else if ContinuousClock.now - lastAutosave >= Self.autosaveInterval {
            scheduleAutosave()
        }
    }

    /// Screen look for this game; non-N64 consoles keep sharp pixels.
    func screenLook(_ rawValue: String) -> N64ScreenLook {
        guard Self.system(for: game) == "n64" else { return .sharp }
        return N64ScreenLook(rawValue: rawValue) ?? N64Graphics.defaultScreenLook
    }

    /// Aspect of the picture the running core produces; fixed at launch because Shape is a core option.
    private(set) var displayAspectRatio: CGFloat = 4.0 / 3.0

    /// Auto N64 graphics: if the game can't hold full speed for several seconds, Auto steps down one level for
    /// this game. The new resolution applies the next time the game opens.
    private func checkAutoGraphics() {
        guard var watch = autoGraphicsWatch else { return }
        let now = ContinuousClock.now
        guard now >= watch.nextCheck else { return }
        watch.nextCheck = now + .seconds(1)
        let speed = performanceStats.summary(framesPerSecond: hostFramesPerSecond, sampleRate: hostSampleRate).speedPercent
        watch.slowChecks = speed < AutoGraphicsWatch.slowSpeedPercent ? watch.slowChecks + 1 : 0
        guard watch.slowChecks >= AutoGraphicsWatch.slowChecksBeforeLowering else {
            autoGraphicsWatch = watch
            return
        }
        autoGraphicsWatch = nil
        guard let lower = N64Graphics.lowerAutoCap(forGameID: game.id) else { return }
        recordEvent(String(format: "auto graphics lowered %d× → %d× (speed %.0f%%)",
                           locale: Locale(identifier: "en_US_POSIX"),
                           watch.resolution.rawValue, lower.rawValue, speed))
        status = "Auto graphics lowered to \(lower.title) to keep full speed. Applies next time you open the game."
    }

    /// `SUPERSEMU_LOG_FRAME_TIME=1`: prints a five-second performance summary to stdout.
    private static let logsFrameTime = ProcessInfo.processInfo.environment["SUPERSEMU_LOG_FRAME_TIME"] == "1"

    var performanceOverlayText: String {
        let summary = performanceStats.summary(framesPerSecond: hostFramesPerSecond, sampleRate: hostSampleRate)
        return String(
            format: "%.0f%% · %.1f ms · gaps %.0f ms",
            locale: Locale(identifier: "en_US_POSIX"),
            summary.speedPercent,
            summary.averageRunMilliseconds,
            summary.audioUnderrunMilliseconds)
    }

    func recordEvent(_ event: String) {
        if let diagnosticsLog {
            diagnosticsLog.appendEvent(event)
        } else if DiagnosticsSettings.recordLogs {
            pendingDiagnosticsEvents.append(event)
        }
    }

    func recordLayout(width: CGFloat, height: CGFloat) {
        let orientation = width >= height ? "landscape" : "portrait"
        let description = "layout \(Int(width.rounded()))x\(Int(height.rounded())) \(orientation)"
        guard description != lastLayoutDescription else { return }
        lastLayoutDescription = description
        recordEvent(description)
    }

    func updateScene(allowsPlay: Bool, phase: ScenePlayLifecycle.Phase, transition: ScenePlayLifecycle.Transition) {
        guard !isStopping else { return }
        let wasAllowed = self.allowsPlay
        let previousPhase = scenePhase
        if wasAllowed != allowsPlay { self.allowsPlay = allowsPlay }
        scenePhase = phase
        if !allowsPlay, wasAllowed || transition.folded {
            pause()
            host?.audioEnabled = false
            clearHostInput()
            input.touchState = PadState()
            touchReset += 1
            suppressHeldInput = true
            hotkeyHeldSince = nil
            overlayTimer?.invalidate()
            overlayTimer = nil
            pickerTimer?.invalidate()
            pickerTimer = nil
        }
        if transition.folded {
            recordEvent("scene folded")
            needsCheatRefresh = coreSupportsCheats
            isMenuOpen = false
            isShowingControls = false
            isConfirmingRestart = false
            isShowingSaveSlots = false
            saveSlotsFromMenu = false
            slotNavigator.confirmation = nil
            isChoosingCheat = false
            isChoosingDisc = false
            disconnectedController = nil
            reconnectedControllerID = nil
        }
        if transition.checkpoint {
            lifecycleCheckpoint.request()
            completeLifecycleCheckpoint()
        }
        if phase == .background, previousPhase != .background {
            recordEvent("app background")
            diagnosticsLog?.flush()
        }
        guard allowsPlay, !wasAllowed else { return }
        releaseSceneWaiter()
        start()
        if isChoosingDisc { startDiscPolling() }
        if isMenuOpen || isShowingSaveSlots || isChoosingCheat || showsDisconnectPrompt { startOverlayPolling() }
        if previousPhase != .active {
            recordEvent("app foreground")
            if hasStarted { Task { await checkForNewerSaves() } }
        }
        resume()
    }

    private func completeLifecycleCheckpoint() {
        if lifecycleCheckpoint.take(hasStarted: hasStarted, isSyncing: isSyncing) {
            autosave(force: true)
        }
    }

    private func startDiagnostics(
        coreName: String,
        coreVersion: String,
        sampleRate: Double,
        framesPerSecond: Double,
        coreOptions: [String: String],
        n64Preset: N64Preset?
    ) {
        guard let diagnosticsLog else {
            SELibretroHost.logHandler = nil
            return
        }
        let info = Bundle.main.infoDictionary ?? [:]
        diagnosticsLog.writeHeader(DiagnosticsLog.Header(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "unknown",
            appBuild: info["CFBundleVersion"] as? String ?? "unknown",
            deviceModel: Self.deviceModel,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            gameTitle: game.title,
            gameID: game.id,
            system: Self.system(for: game),
            coreName: coreName,
            coreVersion: coreVersion,
            sampleRate: sampleRate,
            framesPerSecond: framesPerSecond,
            n64Preset: n64Preset?.rawValue ?? "n/a",
            coreOptions: coreOptions))
        diagnosticsLog.appendEvent("start")
        for event in pendingDiagnosticsEvents {
            diagnosticsLog.appendEvent(event)
        }
        pendingDiagnosticsEvents.removeAll(keepingCapacity: true)
    }

    private func installCoreLogHandler() {
        guard let diagnosticsLog else {
            SELibretroHost.logHandler = nil
            return
        }
        SELibretroHost.logHandler = { [weak diagnosticsLog] level, message in
            diagnosticsLog?.appendCoreLog(level: Int(level), message: message,
                                          detailedCoreLogging: DiagnosticsSettings.detailedCoreLogs)
        }
    }

    private static var deviceModel: String {
        var information = utsname()
        uname(&information)
        let capacity = MemoryLayout.size(ofValue: information.machine)
        return withUnsafePointer(to: &information.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }

    private func autosave(preservingStatus: Bool = false, force: Bool = false) {
        lastAutosave = .now
        // Before the game has started (still syncing) there's nothing new to save, and a fresh state would replace the resume point.
        guard host != nil, let loop = emulationLoop, hasStarted else { return }
        let stateURL = AppPaths.autoState(for: game.id)
        let saveRAMError: Error?
        do {
            guard let written = try loop.perform({ host in
                try loop.writeCheckpoint { try Self.writeAutosave(host, to: stateURL) }
            }) else { return }
            saveRAMError = written
        } catch {
            autosaveFailed(error)
            return
        }
        autosaveSucceeded(preservingStatus: preservingStatus, force: force, saveRAMError: saveRAMError)
    }

    private func scheduleAutosave(preservingStatus: Bool = false) {
        lastAutosave = .now
        guard autosaveTask == nil else { return }
        autosaveTask = Task { [weak self] in
            guard let self else { return }
            await self.autosaveAsynchronously(preservingStatus: preservingStatus)
            self.autosaveTask = nil
        }
    }

    private func autosaveAsynchronously(preservingStatus: Bool, force: Bool = false) async {
        guard !isSyncing, host != nil, let loop = emulationLoop, hasStarted else { return }
        let stateURL = AppPaths.autoState(for: game.id)
        let saveRAMError: Error?
        do {
            guard !isStopping, let written = try await loop.performAsync({ host in
                try loop.writeCheckpoint { try Self.writeAutosave(host, to: stateURL) }
            }) else { return }
            saveRAMError = written
        } catch EmulationLoopError.stopped {
            // The session stopped while this was queued; stop() runs its own final autosave.
            return
        } catch {
            autosaveFailed(error)
            return
        }
        autosaveSucceeded(preservingStatus: preservingStatus, force: force, saveRAMError: saveRAMError)
    }

    /// A failed auto-state write, carrying any battery-save failure from the same autosave.
    private struct AutosaveWriteError: Error {
        let state: Error
        let saveRAM: Error?
    }

    /// Runs on the emulation thread. A failed battery save doesn't stop the state save; it's returned instead.
    nonisolated private static func writeAutosave(_ host: SELibretroHost?, to stateURL: URL) throws -> Error? {
        guard let host else { throw CocoaError(.fileNoSuchFile) }
        var saveRAMError: Error?
        do {
            try host.flushSaveRAM()
        } catch {
            saveRAMError = error
        }
        do {
            try host.saveState(to: stateURL)
        } catch {
            throw AutosaveWriteError(state: error, saveRAM: saveRAMError)
        }
        return saveRAMError
    }

    private func autosaveSucceeded(preservingStatus: Bool, force: Bool, saveRAMError: Error?) {
        lastSuccessfulAutosave = .now
        diagnosticsLog?.appendEvent("save-state save auto")
        if let saveRAMError {
            reportSaveRAMFailure(saveRAMError)
        } else if !preservingStatus {
            status = "Auto-saved on this device"
        }
        upload([SaveSync.nativeFile(for: game.id)] + autoScreenshotFiles(force: force)
                + (core.map { [SaveSync.autoFile(for: game.id, core: $0)] } ?? []),
               saved: "Auto-saved")
    }

    private func autosaveFailed(_ error: Error) {
        if let saveRAMError = (error as? AutosaveWriteError)?.saveRAM {
            reportSaveRAMFailure(saveRAMError, updatingStatus: false)
        }
        status = "Auto-save failed"
        // The battery save is written before the state save; sync it on its own.
        upload([SaveSync.nativeFile(for: game.id)], saved: "Auto-save failed")
    }

    private func reportSaveRAMFailure(_ error: Error, updatingStatus: Bool = true) {
        diagnosticsLog?.appendEvent("battery save write failed: \(error.localizedDescription)")
        if updatingStatus { status = "Battery save failed: \(error.localizedDescription)" }
    }

    /// The resume point's screenshot for the game page on other devices: at most every 5 minutes, and always on exit.
    private func autoScreenshotFiles(force: Bool) -> [LocalSaveFile] {
        guard core != nil, force || lastAutoScreenshotUpload.map({ Date().timeIntervalSince($0) >= 300 }) ?? true,
              let loop = emulationLoop,
              let png = (loop.perform { $0?.copyFrameImage() } ?? nil).flatMap(SaveSlotStore.pngData(from:)) else { return [] }
        let url = SaveSync.autoScreenshotURL(for: game.id)
        guard (try? png.write(to: url, options: .atomic)) != nil else { return [] }
        lastAutoScreenshotUpload = Date()
        return [SaveSync.screenshotFile(for: SaveLine(gameID: game.id, kind: .auto), url: url)]
    }

    // MARK: Newer saves from other devices

    private func watchForNewerSaves() {
        newerSaveWatch?.cancel()
        newerSaveWatch = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkForNewerSaves()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Looks for a resume point or slot another device saved since this one last synced.
    func checkForNewerSaves() async {
        guard allowsPlay, !isStopping, hasStarted, let core, newerElsewhere == nil else { return }
        let files = [SaveSync.autoFile(for: game.id, core: core)]
            + SaveSlotStore.slots.map { SaveSync.manualFile(for: game.id, slot: $0, core: core) }
        let newer = await sync.engine.newerRemote(files).values
            .filter { core.canLoadState(from: $0) && !dismissedNewerSaves.contains($0.id) }
            .max { $0.createdAt < $1.createdAt }
        guard allowsPlay, !isStopping, hasStarted, newerElsewhere == nil, let newer else { return }
        newerElsewhere = newer
        diagnosticsLog?.appendEvent("newer save elsewhere kind=\(newer.kind.rawValue) slot=\(newer.slot)")
    }

    func dismissNewerSave() {
        guard allowsPlay, let newer = newerElsewhere else { return }
        dismissedNewerSaves.insert(newer.id)
        newerElsewhere = nil
    }

    /// Loads the save from the banner. This device's copy is kept on the server as a branch.
    func loadNewerSave() {
        guard allowsPlay, !isStopping, !isSyncing, loadTask == nil,
              let revision = newerElsewhere, let core, hasStarted, pendingConflict == nil else { return }
        newerElsewhere = nil
        dismissedNewerSaves.insert(revision.id)
        let device = revision.deviceName ?? "another device"
        if isMenuOpen { closeMenu() }
        pause()
        isSyncing = true
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isSyncing = false
                self.loadTask = nil
                self.completeLifecycleCheckpoint()
                self.resume()
            }
            let slot = SaveSlotStore.slots.first { SaveSlotStore.lineSlot($0) == revision.slot }
            let file = revision.kind == .manual
                ? slot.map { SaveSync.manualFile(for: self.game.id, slot: $0, core: core) }
                : SaveSync.autoFile(for: self.game.id, core: core)
            guard let file else { return }
            self.status = "Loading save from \(device)…"
            do {
                if file.line.kind == .manual { await self.pendingDiscard?.value }
                // Tapping Load is the user's choice, so take the newer save without asking again. Resolving keeps
                // this device's copy on the server as a branch when it has unsynced progress.
                try await self.sync.engine.resolve(
                    SaveConflict(line: file.line, remote: revision), choice: .useRemote, file: file)
                if let slot {
                    await self.recordRemoteSlot(slot, revision)
                    self.refreshSaveSlots()
                }
            } catch {
                self.diagnosticsLog?.appendEvent("save-state load remote failed: \(error.localizedDescription)")
            }
            // Keep the downloaded slot, but do not replace live progress that Save & Quit is about to checkpoint.
            guard slot == nil || !self.isStopping else { return }
            guard self.hasStarted, let loop = self.emulationLoop,
                  (try? Data(contentsOf: file.url)).map(SaveSyncEngine.sha256) == revision.sha256 else {
                if self.hasStarted { self.status = "Kept this device's save" }
                return
            }
            do {
                try loop.perform {
                    try $0?.loadState(from: file.url)
                    loop.markCheckpointChanged()
                }
                self.applyCheats()
                self.diagnosticsLog?.appendEvent("save-state load remote kind=\(revision.kind.rawValue)")
                self.status = slot.map { "Loaded Slot \($0) from \(device)" } ?? "Loaded save from \(device)"
            } catch {
                self.status = "Load failed: \(error.localizedDescription)"
            }
        }
    }

    /// Uploads files right after they're written locally; offline copies stay queued on disk and retry later.
    private func upload(_ files: [LocalSaveFile], saved: String) {
        let sync = sync
        let discard = pendingDiscard
        Task { [weak self] in
            await discard?.value
            guard let result = await sync.uploadAfterWrite(files) else { return }
            let text: String
            switch result {
            case .synced: text = "\(saved) · synced"
            case .conflict: text = "\(saved) · newer save on another device"
            case .failed, .waitingToUpload, .uploading: text = "\(saved) · will sync later"
            case .savedLocally: return
            }
            if let self, self.status.hasPrefix(saved) { self.status = text }
        }
    }

    /// Moves an auto state the current core can't load aside so later autosaves never overwrite it.
    private func preserveIncompatibleState(at url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let destination = url.deletingLastPathComponent().appendingPathComponent("auto.incompatible-\(stamp).state")
        try? FileManager.default.moveItem(at: url, to: destination)
    }

    func restart() {
        guard allowsPlay, !isSyncing, host != nil, let loop = emulationLoop, hasStarted else { return }
        #if os(macOS)
        input.releaseAll()
        #endif
        _ = loop.perform {
            $0?.reset()
            loop.markCheckpointChanged()
        }
        applyCheats()
        status = "Restarted"
    }

    func discLabel(_ index: Int) -> String? {
        emulationLoop?.perform { $0?.label(forDisk: index) ?? nil } ?? nil
    }

    private func clearHostInput() {
        guard emulationLoop != nil else { return }
        for port in 0..<SEInputPortCount {
            host?.setButtons([], port: port)
            host?.setAnalog(.left, x: 0, y: 0, port: port)
            host?.setAnalog(.right, x: 0, y: 0, port: port)
        }
    }

    // MARK: In-game menu

    enum MenuItem: String, CaseIterable, Identifiable, Equatable {
        case resume = "Resume", restart = "Restart Game", save = "Save State", load = "Load State", swapDisc = "Swap Disc"
        case cheats = "Cheats", controls = "Controls", exit = "Exit to Library"
        var id: String { rawValue }
        var displayTitle: String { self == .exit ? "Save & Quit" : rawValue }
    }

    static func autosaveLabel(_ age: Duration?) -> String {
        guard let age else { return "NOT AUTOSAVED YET" }
        let seconds = max(0, age.components.seconds)
        return seconds < 60 ? "AUTOSAVED \(seconds)S AGO" : "AUTOSAVED \(seconds / 60)M AGO"
    }

    var menuItems: [MenuItem] {
        MenuItem.allCases.filter { item in
            switch item {
            case .swapDisc: diskCount > 1
            case .cheats: coreSupportsCheats
            case .load: hasManualState
            default: true
            }
        }
    }

    private static let menuChordDuration = Duration.seconds(1)
    private static let homeLongPress = Duration.milliseconds(600)

    /// Select+Start held for 1 s, or Home/Guide held, on an assigned pad or the keyboard (Tab+Return).
    private func menuHotkeyHeld() -> Bool {
        let sources = input.sourceStates().map(\.pressed)
        let chord = sources.contains { $0.isSuperset(of: [.select, .start]) }
        let home = sources.contains { $0.contains(.home) }
        guard chord || home else {
            hotkeyHeldSince = nil
            hotkeyArmed = true
            return false
        }
        guard hotkeyArmed else { return false }
        let since = hotkeyHeldSince ?? .now
        hotkeyHeldSince = since
        return ContinuousClock.now - since >= (chord ? Self.menuChordDuration : Self.homeLongPress)
    }

    func openMenu() {
        guard allowsPlay, !isSyncing, hasStarted, !isMenuOpen, !isChoosingDisc, !isChoosingCheat,
              !isShowingSaveSlots, pendingConflict == nil else { return }
        pause()
        hotkeyHeldSince = nil
        hotkeyArmed = false
        menuSelection = 0
        isMenuOpen = true
        startOverlayPolling()
        Task { await checkForNewerSaves() }
    }

    func closeMenu() {
        guard isMenuOpen else { return }
        isMenuOpen = false
        isConfirmingRestart = false
        isShowingControls = false
        if disconnectedController == nil { stopOverlayPolling() }
        resume()
    }

    func openControls() {
        guard allowsPlay, !isSyncing else { return }
        openMenu()
        guard isMenuOpen else { return }
        controlsFromTopBar = true
        isShowingControls = true
    }

    func choose(_ item: MenuItem) {
        guard allowsPlay, !isSyncing else { return }
        switch item {
        case .resume:
            closeMenu()
        case .restart:
            isConfirmingRestart = true
        case .save:
            openSaveSlots(preferEmpty: true)
        case .load:
            openSaveSlots(preferEmpty: false)
        case .swapDisc:
            isMenuOpen = false
            stopOverlayPolling()
            openDiscPicker()
        case .cheats:
            openCheatPicker()
        case .controls:
            isShowingControls = true
        case .exit:
            isMenuOpen = false
            stopOverlayPolling()
            wantsExit = true
        }
    }

    func openSaveSlots(preferEmpty: Bool) {
        guard allowsPlay, !isSyncing, hasStarted, !isChoosingDisc, pendingConflict == nil, !isShowingSaveSlots else { return }
        pause()
        refreshSaveSlots()
        slotNavigator.reset(occupied: saveSlots.map { !$0.isEmpty }, preferEmpty: preferEmpty)
        saveSlotsFromMenu = isMenuOpen
        isShowingSaveSlots = true
        startOverlayPolling()
    }

    func closeSaveSlots() {
        guard isShowingSaveSlots else { return }
        isShowingSaveSlots = false
        slotStore.markSeen()
        refreshSaveSlots()
        slotNavigator.confirmation = nil
        if saveSlotsFromMenu, isMenuOpen {
            saveSlotsFromMenu = false
            return
        }
        saveSlotsFromMenu = false
        if disconnectedController == nil { stopOverlayPolling() }
        resume()
    }

    func activateSlot(_ slot: Int, _ action: SaveSlotAction) {
        guard allowsPlay, !isSyncing else { return }
        guard let command = slotNavigator.activate(row: slot - 1, action: action, occupied: saveSlots.map { !$0.isEmpty }) else { return }
        perform(command)
    }

    func perform(_ command: SaveSlotCommand) {
        guard allowsPlay, !isSyncing else { return }
        if command == .close {
            closeSaveSlots()
            return
        }
        switch command {
        case .save(let slot), .overwrite(let slot):
            guard host != nil, hasStarted else {
                status = "Save failed: Game is not running"
                return
            }
            do {
                guard let loop = emulationLoop else { throw CocoaError(.fileNoSuchFile) }
                let screenshot = (loop.perform { $0?.copyFrameImage() } ?? nil).flatMap(SaveSlotStore.pngData(from:))
                let writeState: (URL) throws -> Void = { url in
                    try loop.perform { host in
                        guard let host else { throw CocoaError(.fileNoSuchFile) }
                        try host.saveState(to: url)
                    }
                }
                var saved = "Saved to Slot \(slot)"
                do {
                    if case .save = command {
                        try slotStore.save(into: slot, savedAt: Date(), screenshotPNG: screenshot, writeState: writeState)
                    } else {
                        try slotStore.overwrite(slot, savedAt: Date(), screenshotPNG: screenshot, writeState: writeState)
                    }
                } catch SaveSlotError.metadataNotRecorded(_, let reason) {
                    // The state itself landed, so it still counts as saved and syncs.
                    diagnosticsLog?.appendEvent("save-state slot=\(slot) details not recorded: \(reason)")
                    saved = "Saved to Slot \(slot) (date and picture not saved)"
                }
                diagnosticsLog?.appendEvent("save-state save slot=\(slot)")
                do {
                    try loop.perform { try $0?.flushSaveRAM() }
                } catch {
                    reportSaveRAMFailure(error, updatingStatus: false)
                    saved += " (battery save failed)"
                }
                refreshSaveSlots()
                status = saved
                if let core {
                    let stateFile = SaveSync.manualFile(for: game.id, slot: slot, core: core)
                    let shot = screenshot == nil ? [] : [SaveSync.screenshotFile(for: stateFile.line, url: slotStore.screenshotURL(slot))]
                    upload([SaveSync.nativeFile(for: game.id)] + shot + [stateFile], saved: saved)
                }
                closeSaveSlots()
                if isMenuOpen { closeMenu() }
            } catch {
                status = "Save failed: \(error.localizedDescription)"
            }
        case .load(let slot):
            guard host != nil, let loop = emulationLoop, hasStarted else {
                status = "Load failed: Game is not running"
                return
            }
            do {
                let stateURL = slotStore.stateURL(slot)
                try loop.perform { host in
                    guard let host else { throw CocoaError(.fileNoSuchFile) }
                    try host.loadState(from: stateURL)
                    loop.markCheckpointChanged()
                }
                applyCheats()
                diagnosticsLog?.appendEvent("save-state load slot=\(slot)")
                refreshSaveSlots()
                status = "Loaded Slot \(slot)"
                closeSaveSlots()
                if isMenuOpen { closeMenu() }
            } catch {
                status = "Load failed: \(error.localizedDescription)"
            }
        case .delete(let slot):
            do {
                try slotStore.delete(slot)
                refreshSaveSlots()
                let line = SaveLine(gameID: game.id, kind: .manual, slot: SaveSlotStore.lineSlot(slot))
                let engine = sync.engine
                let previous = pendingDiscard
                pendingDiscard = Task {
                    await previous?.value
                    await engine.discardLocal(line)
                }
                status = "Deleted Slot \(slot)"
            } catch {
                status = "Delete failed: \(error.localizedDescription)"
            }
        case .close:
            break
        }
    }

    // MARK: Controller disconnects

    private func observeControllers() {
        guard controllerObservers.isEmpty else { return }
        let center = NotificationCenter.default
        controllerObservers.append(center.addObserver(forName: .gamepadDisconnected, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.controllerDisconnected(note.object as? String ?? "Controller") }
        })
        controllerObservers.append(center.addObserver(forName: .gamepadConnected, object: nil, queue: .main) { [weak self] note in
            guard let id = note.object as? String else { return }
            MainActor.assumeIsolated {
                guard let self, self.disconnectedController != nil else { return }
                self.reconnectedControllerID = id
            }
        })
    }

    private func controllerDisconnected(_ name: String) {
        guard allowsPlay, !isStopping, hasStarted, disconnectedController == nil else { return }
        pause()
        clearHostInput()
        disconnectedController = name
        if showsDisconnectPrompt { startOverlayPolling() }
    }

    /// Continues after a disconnect, with the reconnected pad, another pad, touch or the keyboard.
    func dismissDisconnect() {
        guard disconnectedController != nil else { return }
        disconnectedController = nil
        reconnectedControllerID = nil
        if !isMenuOpen, !isShowingSaveSlots {
            stopOverlayPolling()
            resume()
        }
    }

    // MARK: Menu navigation with a controller or the keyboard

    private func startOverlayPolling() {
        guard allowsPlay, !isStopping else { return }
        overlayTimer?.invalidate()
        // Buttons still held from the hotkey must be released before they count as menu input.
        overlayHeld = navigationInputs()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollOverlay() }
        }
        RunLoop.main.add(timer, forMode: .common)
        overlayTimer = timer
    }

    private func stopOverlayPolling() {
        overlayTimer?.invalidate()
        overlayTimer = nil
        #if os(macOS)
        input.releaseAll()
        #endif
    }

    private func navigationInputs() -> Set<PadInput> {
        var state = input.physicalState()
        if state.leftStick.y > 0.5 { state.pressed.insert(.dpadUp) }
        if state.leftStick.y < -0.5 { state.pressed.insert(.dpadDown) }
        if state.leftStick.x < -0.5 { state.pressed.insert(.dpadLeft) }
        if state.leftStick.x > 0.5 { state.pressed.insert(.dpadRight) }
        return state.pressed
    }

    /// Up/down move, bottom face button or Start chooses, right face button or Select backs out.
    private func pollOverlay() {
        guard allowsPlay, !isStopping else { return }
        let held = navigationInputs()
        let pressed = held.subtracting(overlayHeld)
        overlayHeld = held
        if isShowingControls { return }
        if isChoosingCheat {
            if pressed.contains(.dpadUp) { cheatSelection = max(cheatSelection - 1, 0) }
            if pressed.contains(.dpadDown) { cheatSelection = min(cheatSelection + 1, max(bundledCheats.count + cheats.count - 1, 0)) }
            if !pressed.isDisjoint(with: [.south, .start]) {
                let rows = cheatRows
                if rows.indices.contains(cheatSelection) {
                    let cheat = rows[cheatSelection]
                    setCheat(cheat.id, enabled: !cheat.enabled)
                }
            } else if !pressed.isDisjoint(with: [.east, .select, .home]) {
                closeCheatPicker()
            }
            return
        }
        if isShowingSaveSlots {
            if let command = slotNavigator.handle(pressed, occupied: saveSlots.map { !$0.isEmpty }) {
                command == .close ? closeSaveSlots() : perform(command)
            }
            return
        }
        if isMenuOpen {
            if isConfirmingRestart {
                if !pressed.isDisjoint(with: [.south, .start]) {
                    restart()
                    closeMenu()
                } else if !pressed.isDisjoint(with: [.east, .select, .home]) {
                    isConfirmingRestart = false
                }
                return
            }
            let items = menuItems
            if pressed.contains(.dpadUp) { menuSelection = max(menuSelection - 1, 0) }
            if pressed.contains(.dpadDown) { menuSelection = min(menuSelection + 1, items.count - 1) }
            if !pressed.isDisjoint(with: [.south, .start]), items.indices.contains(menuSelection) {
                choose(items[menuSelection])
            } else if !pressed.isDisjoint(with: [.east, .select, .home]) {
                closeMenu()
            }
        } else if showsDisconnectPrompt, !pressed.isDisjoint(with: [.south, .start]) {
            dismissDisconnect()
        }
    }

    /// L + R + Select opens the disc picker from a controller (keyboard: Command-D).
    private static let discPickerChord: SEJoypadButtons = [.l, .r, .select]

    func openDiscPicker() {
        guard allowsPlay, !isSyncing, hasStarted, diskCount > 1, pendingConflict == nil,
              !isChoosingDisc, !isShowingSaveSlots else { return }
        pause()
        isChoosingDisc = true
        chordArmed = false
        discSelection = currentDisk
        startDiscPolling()
    }

    private func startDiscPolling() {
        guard allowsPlay, !isStopping else { return }
        pickerTimer?.invalidate()
        // Buttons still held from the chord must be released before they count as picker input.
        pickerOutputs = input.outputs()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollDiscPicker() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pickerTimer = timer
    }

    /// Controller/keyboard navigation of the open picker: up/down to move, bottom face button or Start
    /// to insert, right face button or Select to cancel.
    private func pollDiscPicker() {
        guard allowsPlay, !isStopping else { return }
        let outputs = input.outputs()
        let pressed = SEJoypadButtons(rawValue: PadOutput.newlyPressedButtons(from: pickerOutputs, to: outputs))
        pickerOutputs = outputs
        if pressed.contains(.up) { discSelection = max(discSelection - 1, 0) }
        if pressed.contains(.down) { discSelection = min(discSelection + 1, diskCount - 1) }
        if !pressed.isDisjoint(with: [.b, .start]) {
            closeDiscPicker(inserting: discSelection)
        } else if !pressed.isDisjoint(with: [.a, .select]) {
            closeDiscPicker(inserting: nil)
        }
    }

    /// Closes the picker, swapping to `disc` (zero-based) if given, and resumes the game.
    func closeDiscPicker(inserting disc: Int?) {
        guard isChoosingDisc else { return }
        pickerTimer?.invalidate()
        pickerTimer = nil
        isChoosingDisc = false
        if allowsPlay, let disc, disc != currentDisk {
            insert(disc)
        }
        #if os(macOS)
        input.releaseAll()
        #endif
        resume()
        if disconnectedController != nil, overlayTimer == nil { startOverlayPolling() }
    }

    private func insert(_ disc: Int) {
#if DEBUG
        if (emulationLoop?.perform { $0?.diskCount ?? 0 } ?? 0) < 2, Self.debugDiscCount != nil {
            currentDisk = disc
            status = "Inserted disc \(disc + 1)"
            return
        }
        #endif
        guard host != nil, let loop = emulationLoop else { return }
        do {
            try loop.perform { host in
                guard let host else { throw CocoaError(.fileNoSuchFile) }
                try host.insertDisk(disc)
                loop.markCheckpointChanged()
            }
            status = "Inserted disc \(disc + 1)"
        } catch {
            status = error.localizedDescription
        }
        currentDisk = loop.perform { $0?.currentDisk ?? 0 } ?? 0
    }

    #if DEBUG
    /// UI-only stub for screenshots without a disc core: SUPERSEMU_DEBUG_DISC_COUNT=3 fakes a 3-disc game.
    private static var debugDiscCount: Int? {
        ProcessInfo.processInfo.environment["SUPERSEMU_DEBUG_DISC_COUNT"].flatMap(Int.init)
    }
    #endif

    func stop() async {
        guard !isStopping else { return }
        isStopping = true
        allowsPlay = false
        startTask?.cancel()
        releaseSceneWaiter()
        conflictChoice.abandon()
        diagnosticsLog?.appendEvent("stop")
        newerSaveWatch?.cancel()
        newerSaveWatch = nil
        newerElsewhere = nil
        pause()
        host?.audioEnabled = false
        clearHostInput()
        input.touchState = PadState()
        pickerTimer?.invalidate()
        pickerTimer = nil
        overlayTimer?.invalidate()
        overlayTimer = nil
        await startTask?.value
        await loadTask?.value
        await autosaveTask?.value
        autosave(force: true)
        startTask = nil
        hasStarted = false
        isSyncing = false
        isChoosingDisc = false
        isShowingSaveSlots = false
        slotNavigator.confirmation = nil
        saveSlotsFromMenu = false
        isMenuOpen = false
        isChoosingCheat = false
        disconnectedController = nil
        controllerObservers.forEach { NotificationCenter.default.removeObserver($0) }
        controllerObservers = []
        emulationLoop?.stop()
        emulationLoop = nil
        host = nil
        lastFrame = nil
        SELibretroHost.logHandler = nil
        diagnosticsLog?.stop()
        diagnosticsLog = nil
        if coreSupportsCheats { Task { await CheatLibrary.shared.sync() } }
    }
}

struct AutoGraphicsWatch {
    static let slowSpeedPercent = 92.0
    static let slowChecksBeforeLowering = 8
    static let gracePeriod = Duration.seconds(10)

    let resolution: N64Resolution
    var nextCheck = ContinuousClock.now + gracePeriod
    var slowChecks = 0

    mutating func restartGracePeriod() {
        nextCheck = ContinuousClock.now + Self.gracePeriod
        slowChecks = 0
    }
}
