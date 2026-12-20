import Foundation
import Observation
import SupersEmuKit

/// Per-game downloads into Application Support/SupersEmu/Cache/<gameID>/ with live progress.
@MainActor
@Observable
final class DownloadCenter {
    enum State: Equatable {
        case downloading(DownloadProgress)
        case failed(String)
    }

    /// Systems with a linked core; games for other systems can download but not launch.
    nonisolated static func isLaunchable(_ system: SystemID) -> Bool { CoreRegistry.core(forSystem: system.rawValue) != nil }

    /// Resolve the launch file once when the cache publishes a verified download.
    struct DownloadedGame: Equatable, Sendable {
        let detail: GameDetail
        let launchURL: URL?

        init(_ cached: CachedGame, cache: GameCache) {
            detail = cached.detail
            launchURL = cache.launchFileURL(for: cached)
        }

        func playableGame(hasResumePoint: Bool) -> Game? {
            let game = detail.game
            guard DownloadCenter.isLaunchable(game.system), let launchURL else { return nil }
            return Game(id: game.id, title: game.title, fileURL: launchURL, console: game.system.displayName,
                        hasResumePoint: hasResumePoint)
        }
    }

    /// Only the card and detail for this game need to redraw as bytes arrive.
    @Observable fileprivate final class Transfer {
        var state: State?
    }

    private var transfers: [String: Transfer] = [:]
    private func transfer(_ id: String) -> Transfer {
        if let transfer = transfers[id] { return transfer }
        let transfer = Transfer()
        transfers[id] = transfer
        return transfer
    }

    func state(for id: String) -> State? { transfers[id]?.state }

    let cache: GameCache
    private(set) var downloaded: [String: DownloadedGame] = [:]
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// Canceled downloads that may still be writing; a replacement waits for these before touching the folder.
    @ObservationIgnored private var stopping: [String: Task<Void, Never>] = [:]
    /// Bumped on start/remove so a task that finishes after Remove can't resurrect the game.
    @ObservationIgnored private var generations: [String: Int] = [:]
    @ObservationIgnored private var reloadToken = 0
    /// Changes made while a background reload is verifying, applied on top of its result.
    @ObservationIgnored private var editsDuringReload: [String: DownloadedGame?] = [:]

    init(cache: GameCache = GameCache(root: AppPaths.cache)) {
        self.cache = cache
        reload()
    }

    /// Re-verifies the cache off the main actor (hashing large disc images can take a while).
    func reload() {
        reloadToken += 1
        let token = reloadToken
        editsDuringReload = [:]
        let cache = cache
        Task { [weak self] in
            var fresh = await Task.detached(priority: .userInitiated) {
                Dictionary(cache.cachedGames().map { ($0.detail.game.id, DownloadedGame($0, cache: cache)) },
                           uniquingKeysWith: { first, _ in first })
            }.value
            guard let self, token == self.reloadToken else { return }
            for (id, edit) in self.editsDuringReload { fresh[id] = edit }
            // An active download owns its game until finish publishes (or re-verifies) it.
            for id in self.tasks.keys { fresh[id] = nil }
            self.downloaded = fresh
        }
    }

    private func setDownloaded(_ gameID: String, _ game: DownloadedGame?) {
        downloaded[gameID] = game
        editsDuringReload[gameID] = .some(game)
    }

    func isDownloaded(_ gameID: String) -> Bool { downloaded[gameID] != nil }

    static func describe(_ error: Error) -> String {
        guard let error = error as? URLError else { return error.localizedDescription }
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
            return "Lost the connection to your server. Try again when it's back."
        default:
            return error.localizedDescription
        }
    }

    func start(_ gameID: String, total: Int64, session: ServerSession) {
        guard tasks[gameID] == nil, !isDownloaded(gameID) else { return }
        guard GameCache.isSafeID(gameID) else {
            transfer(gameID).state = .failed(DownloadError.invalidFile(gameID).description)
            return
        }
        guard session.isReachable, let downloader = session.downloader(cache: cache) else {
            transfer(gameID).state = .failed("Unavailable offline. Connect to \(session.serverName) to download it.")
            return
        }
        // A pending startup scan must not publish the old copy while this replaces it.
        setDownloaded(gameID, nil)
        let cache = cache
        transfer(gameID).state = .downloading(.init(receivedBytes: 0, totalBytes: total))
        let generation = (generations[gameID] ?? 0) + 1
        generations[gameID] = generation
        let previous = stopping[gameID]
        tasks[gameID] = Task { [weak self] in
            await previous?.value
            do {
                let received = await Task.detached { cache.bytesOnDisk(for: gameID) }.value
                try Task.checkCancellation()
                self?.report(.init(receivedBytes: received, totalBytes: total), for: gameID, generation: generation)
                let cached = try await downloader.download(gameID: gameID) { [weak self] progress in
                    Task { @MainActor in self?.report(progress, for: gameID, generation: generation) }
                }
                let game = await Task.detached { DownloadedGame(cached, cache: cache) }.value
                self?.finish(gameID, cached: game, generation: generation)
            } catch is CancellationError {
                self?.finish(gameID, error: nil, generation: generation)
            } catch let error as URLError where error.code == .cancelled {
                self?.finish(gameID, error: nil, generation: generation)
            } catch {
                self?.finish(gameID, error: error, generation: generation)
            }
        }
    }

    func cancel(_ gameID: String) {
        tasks[gameID]?.cancel()
    }

    func remove(_ gameID: String) {
        if let task = tasks.removeValue(forKey: gameID) { retire(task, for: gameID) }
        generations[gameID, default: 0] += 1
        do {
            try cache.remove(gameID)
        } catch {
            transfer(gameID).state = .failed("Couldn't remove the download: \(error.localizedDescription)")
            return
        }
        transfer(gameID).state = nil
        setDownloaded(gameID, nil)
    }

    /// Downloads belong to the account that made them; called when this device disconnects.
    func removeAll() {
        // Also invalidates pending restoreIfIntact work for games with no active task.
        for id in Set(generations.keys).union(downloaded.keys) { generations[id, default: 0] += 1 }
        for (id, task) in tasks {
            generations[id, default: 0] += 1
            retire(task, for: id)
        }
        tasks = [:]
        transfers.removeAll()
        for id in downloaded.keys { try? cache.remove(id) }
        if let leftovers = try? FileManager.default.contentsOfDirectory(at: cache.root, includingPropertiesForKeys: nil) {
            for url in leftovers { try? FileManager.default.removeItem(at: url) }
        }
        reloadToken += 1
        editsDuringReload = [:]
        downloaded = [:]
    }

    private func retire(_ task: Task<Void, Never>, for gameID: String) {
        task.cancel()
        let waitFor = stopping[gameID]
        let done = Task<Void, Never> {
            await waitFor?.value
            await task.value
        }
        stopping[gameID] = done
        Task { [weak self] in
            await done.value
            if self?.stopping[gameID] == done { self?.stopping[gameID] = nil }
        }
    }

    private func report(_ progress: DownloadProgress, for gameID: String, generation: Int) {
        guard generations[gameID] == generation, tasks[gameID] != nil else { return }
        if case .downloading(let current) = transfer(gameID).state,
           progress.receivedBytes < progress.totalBytes, progress.fraction - current.fraction < 0.002 { return }
        transfer(gameID).state = .downloading(progress)
    }

    private func finish(_ gameID: String, cached: DownloadedGame, generation: Int) {
        guard generations[gameID] == generation else {
            // Removed while finishing: drop what the stale task wrote unless a new download owns the folder.
            if tasks[gameID] == nil { try? cache.remove(gameID) }
            return
        }
        let verifiedID = cached.detail.game.id
        guard verifiedID == gameID else { return finish(gameID, error: DownloadError.invalidFile(verifiedID), generation: generation) }
        tasks[gameID] = nil
        transfer(gameID).state = nil
        setDownloaded(verifiedID, cached)
        let system = cached.detail.game.system
        if BundledCheatCatalog.supports(system), let url = cached.launchURL {
            Task { _ = await BundledCheatLibrary.shared.matches(gameID: verifiedID, system: system, romURL: url) }
        }
    }

    /// A canceled or failed replacement may have left the previous copy untouched; show it again if it still verifies.
    private func restoreIfIntact(_ gameID: String, generation: Int) {
        let cache = cache
        Task { [weak self] in
            let game = await Task.detached(priority: .userInitiated) {
                cache.cachedGame(gameID).map { DownloadedGame($0, cache: cache) }
            }.value
            guard let self, let game, self.generations[gameID] == generation, self.tasks[gameID] == nil else { return }
            self.transfer(gameID).state = nil
            self.setDownloaded(gameID, game)
        }
    }

    private func finish(_ gameID: String, error: Error?, generation: Int) {
        guard generations[gameID] == generation else {
            if tasks[gameID] == nil { try? cache.remove(gameID) }
            return
        }
        tasks[gameID] = nil
        restoreIfIntact(gameID, generation: generation)
        if let error {
            transfer(gameID).state = .failed((error as? DownloadError)?.description ?? Self.describe(error))
        } else {
            transfer(gameID).state = nil
        }
    }
}

extension SystemID {
    var displayName: String {
        switch self {
        case .snes: return "Super Nintendo"
        case .gb: return "Game Boy"
        case .gbc: return "Game Boy Color"
        case .gba: return "Game Boy Advance"
        case .genesis: return "Sega Genesis"
        case .segacd: return "Sega CD"
        case .sega32x: return "Sega 32X"
        case .psx: return "PlayStation"
        case .n64: return "Nintendo 64"
        case .dreamcast: return "Sega Dreamcast"
        case .ps2: return "PlayStation 2"
        }
    }
}
