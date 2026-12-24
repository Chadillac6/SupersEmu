import CryptoKit
import Foundation

/// Supplies the API client for the signed-in server. Returns nil in local-only mode: nothing syncs and nothing breaks.
/// The sign-in/client track owns where the URL and token come from.
public protocol SaveSyncServerProvider: Sendable {
    func currentClient() async -> APIClient?
    /// False when the app already knows the server is unreachable: uploads stay queued and launches don't wait on
    /// network timeouts. Saves are still queued while unreachable, as long as there's a client.
    func isReachable() async -> Bool
}

extension SaveSyncServerProvider {
    public func isReachable() async -> Bool { true }
}

/// One (game, kind, slot) line of revisions, e.g. the auto state of a game.
public struct SaveLine: Hashable, Codable, Sendable {
    public var gameID: String
    public var kind: SaveKind
    public var slot: String

    public init(gameID: String, kind: SaveKind, slot: String = "") {
        self.gameID = gameID; self.kind = kind; self.slot = slot
    }

    public var key: String { "\(gameID)/\(kind.rawValue)/\(slot)" }
}

public struct SaveCore: Hashable, Codable, Sendable {
    public var id: String
    public var version: String
    public init(id: String, version: String) { self.id = id; self.version = version }
    public static let unknown = SaveCore(id: "unknown", version: "unknown")

    /// The part of `version` that decides whether a state loads. Mupen64Plus-Next names its renderer in the version
    /// ("3.0-GLES3 git" on iPhone/iPad, "3.0-OpenGL git" on the Mac); the state format is the same for one commit.
    public static func stateFormat(id: String, version: String) -> String {
        guard id == "mupen64plus_next" else { return version }
        return version.replacingOccurrences(of: #"-(GLES2|GLES3|OpenGL|Vulkan)(?= |\(|$)"#, with: "",
                                            options: .regularExpression)
    }

    public func canLoadState(from revision: SaveRevision) -> Bool {
        revision.coreID == id
            && Self.stateFormat(id: id, version: revision.coreVersion) == Self.stateFormat(id: id, version: version)
    }
}

/// A save file on this device that should match its server line.
public struct LocalSaveFile: Sendable {
    public var line: SaveLine
    public var url: URL
    /// The core that writes this file now. Nil when it isn't known yet (native SRAM before the core loads).
    public var core: SaveCore?
    /// States only load in the exact core build that wrote them. Native SRAM is portable.
    public var requiresMatchingCore: Bool

    public init(line: SaveLine, url: URL, core: SaveCore?, requiresMatchingCore: Bool) {
        self.line = line; self.url = url; self.core = core; self.requiresMatchingCore = requiresMatchingCore
    }

    public func canLoad(_ revision: SaveRevision) -> Bool {
        guard requiresMatchingCore else { return true }
        guard let core else { return false }
        return core.canLoadState(from: revision)
    }
}

/// "A newer save from <device> is available": never resolved silently.
public struct SaveConflict: Codable, Equatable, Sendable, Identifiable {
    public var line: SaveLine
    public var remote: SaveRevision
    public var id: String { line.key }
    public var deviceName: String { remote.deviceName ?? "another device" }
    public var message: String { "A newer save from \(deviceName) is available" }
    public init(line: SaveLine, remote: SaveRevision) { self.line = line; self.remote = remote }
}

public enum SaveConflictChoice: Sendable {
    /// Replace this device's copy with the newer save. This device's copy stays on the server as a branch.
    case useRemote
    /// Keep playing this device's copy; it becomes the newest revision. The other save stays in history.
    case keepLocal
}

public enum SavePullOutcome: Equatable, Sendable {
    case localOnly
    case upToDate
    case downloaded(SaveRevision)
    case conflict(SaveConflict)
    /// The newer revision needs a different core build. Nothing was loaded; this device's copy was kept.
    case incompatible(SaveRevision)
    case failed(String)
}

/// Sync statuses shown to the user (`docs/specs/save-and-resume.md`).
public enum SaveSyncStatus: Equatable, Sendable {
    case savedLocally, waitingToUpload, uploading, synced, conflict
    case failed(String)

    public var label: String {
        switch self {
        case .savedLocally: return "Saved on this device"
        case .waitingToUpload: return "Waiting to upload"
        case .uploading: return "Uploading"
        case .synced: return "Synced"
        case .conflict: return "Conflict"
        case .failed: return "Upload failed, retrying"
        }
    }
}

public struct SaveFlushReport: Equatable, Sendable {
    public var uploaded: Int
    public var remaining: Int
    /// Set when the server couldn't be reached; remaining uploads stay queued on disk.
    public var offlineError: String?
}

/// Client save sync: an on-disk upload queue plus pull-before-launch with branch-safe conflict handling.
///
/// Rules: the server only ever gains revisions; this device's copy is never replaced unless it is already on
/// the server (or queued to be uploaded as a branch) and the user chose the newer save.
public actor SaveSyncEngine {
    struct LineState: Codable {
        /// The server revision this device's file was last identical to.
        var baseRevisionID: String?
        var baseSHA256: String?
        var lastCore: SaveCore?
        var conflict: SaveRevision?
        var discarded: Bool?
    }

    struct PendingUpload: Codable, Identifiable {
        var id: UUID
        var line: SaveLine
        var sha256: String
        var core: SaveCore
        var enqueuedAt: Date
        /// Detached uploads preserve a copy as a branch off `detachedParentID` and don't move the base.
        var detached: Bool = false
        var detachedParentID: String?
        var attempts = 0
        var lastError: String?
    }

    struct PersistedState: Codable {
        var lines: [String: LineState] = [:]
        var queue: [PendingUpload] = []
    }

    public nonisolated let directory: URL
    private var provider: any SaveSyncServerProvider
    private var state: PersistedState
    private var uploadingID: UUID?
    private var isFlushing = false
    private var flushAgain = false
    /// Bumped by `reset`; work that awaited across a reset must not write the old account's state back.
    private var epoch = 0

    private var stateURL: URL { directory.appendingPathComponent("sync-state.json") }
    private var blobs: URL { directory.appendingPathComponent("pending", isDirectory: true) }

    public init(directory: URL, provider: any SaveSyncServerProvider) {
        self.directory = directory
        self.provider = provider
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("pending", isDirectory: true),
                                                 withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("sync-state.json")
        state = SyncStateFile.read(PersistedState.self, from: url) ?? PersistedState()
    }

    public func setProvider(_ provider: any SaveSyncServerProvider) { self.provider = provider }

    /// Forgets queued uploads and per-line sync state, e.g. when this device disconnects from an account.
    public func reset() {
        for item in state.queue { try? FileManager.default.removeItem(at: blobURL(item.id)) }
        epoch += 1
        state = PersistedState()
        persistOrLog()
    }

    /// Records that the user intentionally removed this device's copy of a synced line.
    public func discardLocal(_ line: SaveLine) {
        let key = line.key
        var lineState = state.lines[key] ?? LineState()
        lineState.discarded = true
        state.lines[key] = lineState
        dropAttachedPending(key)
        persistOrLog()
    }

    public var pendingCount: Int { state.queue.count }

    public func status(of line: SaveLine) -> SaveSyncStatus {
        let key = line.key
        if state.lines[key]?.conflict != nil { return .conflict }
        if let pending = state.queue.last(where: { $0.line.key == key }) {
            if pending.id == uploadingID { return .uploading }
            if let error = pending.lastError { return .failed(error) }
            return .waitingToUpload
        }
        return state.lines[key]?.baseRevisionID != nil ? .synced : .savedLocally
    }

    // MARK: Upload queue

    /// Queues the file's current bytes for upload. Returns false when there is nothing new to send
    /// (no server signed in, missing file, or identical to what the server already has / what is queued).
    @discardableResult
    public func enqueueUpload(_ file: LocalSaveFile) async -> Bool {
        guard await provider.currentClient() != nil else { return false }
        return enqueue(file, detachedFrom: nil)
    }

    @discardableResult
    private func enqueue(_ file: LocalSaveFile, detachedFrom parent: String??) -> Bool {
        let itemID = UUID()
        let blob = blobURL(itemID)
        let temporary = blob.deletingLastPathComponent().appendingPathComponent(".\(itemID.uuidString).tmp")
        try? FileManager.default.removeItem(at: temporary)
        let sha: String
        do {
            // Copy first, then hash the snapshot so a concurrent autosave cannot mismatch item.sha256 and the blob.
            try FileManager.default.copyItem(at: file.url, to: temporary)
            sha = try Hashing.sha256Hex(ofFileAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        let key = file.line.key
        var line = state.lines[key] ?? LineState()
        if let core = file.core { line.lastCore = core }
        state.lines[key] = line
        let attached = state.queue.lastIndex { $0.line.key == key && !$0.detached }
        if parent == nil {
            if let attached, state.queue[attached].sha256 == sha {
                try? FileManager.default.removeItem(at: temporary)
                return false
            }
            if attached == nil, line.baseSHA256 == sha {
                try? FileManager.default.removeItem(at: temporary)
                return false
            }
        }
        let item = PendingUpload(id: itemID, line: file.line, sha256: sha, core: file.core ?? line.lastCore ?? .unknown,
                                 enqueuedAt: Date(), detached: parent != nil, detachedParentID: parent ?? nil)
        do {
            try FileManager.default.moveItem(at: temporary, to: blob)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        let unqueued = state
        // Only the newest attached copy of a line needs uploading; older queued copies are superseded.
        var superseded: UUID?
        if parent == nil, let attached, state.queue[attached].id != uploadingID {
            superseded = state.queue[attached].id
            state.queue.remove(at: attached)
        }
        state.queue.append(item)
        if parent == nil {
            line.discarded = false
            state.lines[key] = line
        }
        do {
            try persist()
        } catch {
            // A queue entry that isn't on disk would be lost on relaunch, so don't claim the save is queued.
            state = unqueued
            try? FileManager.default.removeItem(at: blobURL(item.id))
            return false
        }
        if let superseded { try? FileManager.default.removeItem(at: blobURL(superseded)) }
        return true
    }

    /// Uploads queued saves in order. Transport errors stop the flush (offline) and keep everything queued.
    @discardableResult
    public func flush() async -> SaveFlushReport {
        if isFlushing {
            flushAgain = true
            return SaveFlushReport(uploaded: 0, remaining: state.queue.count, offlineError: nil)
        }
        isFlushing = true
        defer { isFlushing = false }
        var uploaded = 0
        var offline: String?
        repeat {
            flushAgain = false
            guard let client = await provider.currentClient() else { break }
            guard await provider.isReachable() else {
                offline = "Server unreachable"
                break
            }
            var index = 0
            while index < state.queue.count {
                let item = state.queue[index]
                switch await upload(item, client: client) {
                case .done:
                    uploaded += 1
                case .retryLater:
                    index += 1
                case .offline(let message):
                    offline = message
                    index = state.queue.count
                case .stale:
                    flushAgain = true
                    index = state.queue.count
                }
            }
        } while flushAgain && offline == nil
        return SaveFlushReport(uploaded: uploaded, remaining: state.queue.count, offlineError: offline)
    }

    private enum UploadResult { case done, retryLater(String), offline(String), stale }

    private func upload(_ item: PendingUpload, client: APIClient) async -> UploadResult {
        let key = item.line.key
        let blob = blobURL(item.id)
        guard let blobSHA = try? Hashing.sha256Hex(ofFileAt: blob), blobSHA == item.sha256 else {
            remove(item.id)
            return .retryLater("Queued copy missing")
        }
        let parent = item.detached ? item.detachedParentID : state.lines[key]?.baseRevisionID
        let epoch = self.epoch
        uploadingID = item.id
        defer { uploadingID = nil }
        do {
            let response = try await client.uploadSave(gameID: item.line.gameID, kind: item.line.kind, slot: item.line.slot,
                                                       parentID: parent, coreID: item.core.id, coreVersion: item.core.version,
                                                       keepAsBranch: item.detached, onlyIfHead: !item.detached, fileURL: blob)
            guard epoch == self.epoch else { return .stale }
            guard response.revision.sha256 == item.sha256 else {
                return markFailed(item.id, "Server stored different bytes; will retry")
            }
            var line = state.lines[key] ?? LineState()
            if !item.detached, response.revision.isBranchCopy == true {
                // Another device moved this line while we were offline: our copy is kept as a branch copy and the
                // player chooses on next launch. The base stays put, so later saves also land as branch copies.
                let heads = (try? await client.saves(gameID: item.line.gameID).revisions) ?? []
                guard epoch == self.epoch else { return .stale }
                if let head = heads.last(where: { $0.kind == item.line.kind && $0.slot == item.line.slot && $0.isHead }) {
                    line.conflict = head
                }
                state.lines[key] = line
                remove(item.id)
                return .done
            }
            if !item.detached {
                line.baseRevisionID = response.revision.id
                line.baseSHA256 = item.sha256
            }
            if response.branched, line.conflict == nil, !item.detached {
                // We uploaded on top of a stale base: another device moved this line while we were offline.
                // The conflicting save is the head just before ours (listing is in upload order; branch copies never head).
                let lineHistory = ((try? await client.saves(gameID: item.line.gameID).revisions) ?? []).filter {
                    $0.kind == item.line.kind && $0.slot == item.line.slot && $0.isBranchCopy != true
                }
                guard epoch == self.epoch else { return .stale }
                if let index = lineHistory.firstIndex(where: { $0.id == response.revision.id }), index > 0 {
                    line.conflict = lineHistory[index - 1]
                }
            }
            state.lines[key] = line
            remove(item.id)
            return .done
        } catch let error as APIClientError {
            guard epoch == self.epoch else { return .stale }
            return markFailed(item.id, error.description)
        } catch {
            guard epoch == self.epoch else { return .stale }
            // Offline isn't a failure of this save: it stays "waiting to upload".
            if let index = state.queue.firstIndex(where: { $0.id == item.id }) {
                state.queue[index].attempts += 1
                persistOrLog()
            }
            return .offline(error.localizedDescription)
        }
    }

    private func markFailed(_ id: UUID, _ message: String) -> UploadResult {
        if let index = state.queue.firstIndex(where: { $0.id == id }) {
            state.queue[index].attempts += 1
            state.queue[index].lastError = message
            persistOrLog()
        }
        return .retryLater(message)
    }

    private func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: blobURL(id))
        state.queue.removeAll { $0.id == id }
        persistOrLog()
    }

    // MARK: Pull before launch

    /// Brings each local file up to date with the server before the game starts.
    /// Fast-forwards only when this device has nothing the server lacks; otherwise reports a conflict and
    /// queues this device's copy so it is kept on the server as a branch.
    public func prepare(_ files: [LocalSaveFile]) async -> [String: SavePullOutcome] {
        var outcomes: [String: SavePullOutcome] = [:]
        guard let client = await provider.currentClient(), await provider.isReachable() else {
            for file in files { outcomes[file.line.key] = .localOnly }
            return outcomes
        }
        let epoch = self.epoch
        var listings: [String: Result<[SaveRevision], Error>] = [:]
        for gameID in Set(files.map(\.line.gameID)) {
            do { listings[gameID] = .success(try await client.saves(gameID: gameID).revisions) } catch { listings[gameID] = .failure(error) }
        }
        for file in files {
            guard epoch == self.epoch else { outcomes[file.line.key] = .failed("Disconnected from the server"); continue }
            switch listings[file.line.gameID] {
            case .success(let revisions): outcomes[file.line.key] = await prepare(file, revisions: revisions, client: client, epoch: epoch)
            case .failure(let error): outcomes[file.line.key] = .failed(Self.describe(error))
            case nil: outcomes[file.line.key] = .failed("No listing")
            }
        }
        await flush()
        return outcomes
    }

    private func prepare(_ file: LocalSaveFile, revisions: [SaveRevision], client: APIClient, epoch: Int) async -> SavePullOutcome {
        let key = file.line.key
        var line = state.lines[key] ?? LineState()
        if let core = file.core { line.lastCore = core }
        defer { commitLine(line, key: key, epoch: epoch) }

        let lineRevisions = revisions.filter { $0.kind == file.line.kind && $0.slot == file.line.slot }
        let localSHA = try? Hashing.sha256Hex(ofFileAt: file.url)
        let hasPending = state.queue.contains { $0.line.key == key && !$0.detached }
        guard let head = lineRevisions.last(where: \.isHead) ?? lineRevisions.last else {
            // Nothing on the server yet: seed it with this device's copy.
            if localSHA != nil, !hasPending {
                line.discarded = false
                state.lines[key] = line
                enqueue(file, detachedFrom: nil)
            }
            return .upToDate
        }
        if head.id == line.baseRevisionID {
            if localSHA == nil, line.discarded == true { return .upToDate }
            if let conflict = line.conflict { return .conflict(SaveConflict(line: file.line, remote: conflict)) }
            if localSHA == nil, !hasPending {
                // The local copy went missing but the server still has it: restore instead of starting fresh.
                guard file.canLoad(head) else { return .incompatible(head) }
                do {
                    try await download(head, to: file.url, client: client)
                } catch {
                    return .failed(Self.describe(error))
                }
                line.baseSHA256 = head.sha256
                line.discarded = false
                return .downloaded(head)
            }
            if let localSHA, localSHA != line.baseSHA256, !hasPending {
                line.discarded = false
                state.lines[key] = line
                enqueue(file, detachedFrom: nil)
            }
            return .upToDate
        }
        if localSHA == head.sha256 {
            line.baseRevisionID = head.id
            line.baseSHA256 = head.sha256
            line.conflict = nil
            line.discarded = false
            return .upToDate
        }

        let localIsOnServer = localSHA == nil || (localSHA == line.baseSHA256 && !hasPending)
        let headDescendsFromBase: Bool = {
            guard let base = line.baseRevisionID else { return true }
            // The server keeps every device's base; if ours is gone, ancestry is unknown, so ask.
            guard lineRevisions.contains(where: { $0.id == base }) else { return false }
            var byID: [String: SaveRevision] = [:]
            for revision in lineRevisions { byID[revision.id] = revision }
            var cursor: SaveRevision? = head
            while let current = cursor {
                if current.id == base { return true }
                cursor = current.parentID.flatMap { byID[$0] }
            }
            return false
        }()

        if localIsOnServer && headDescendsFromBase {
            guard file.canLoad(head) else { return .incompatible(head) }
            do {
                try await download(head, to: file.url, client: client)
            } catch {
                return .failed(Self.describe(error))
            }
            line.baseRevisionID = head.id
            line.baseSHA256 = head.sha256
            line.conflict = nil
            line.discarded = false
            return .downloaded(head)
        }

        // This device has progress the server lacks, or the server moved to another branch: ask, never overwrite.
        if localSHA != nil, !hasPending, localSHA != line.baseSHA256 {
            // Keep this device's copy on the server as a branch without moving the line's base.
            state.lines[key] = line
            enqueue(file, detachedFrom: .some(line.baseRevisionID))
        }
        guard file.canLoad(head) else { return .incompatible(head) }
        line.conflict = head
        return .conflict(SaveConflict(line: file.line, remote: head))
    }

    /// Server heads that another device saved after this device's copy last synced, keyed by line. Changes nothing
    /// locally, so it is safe to call while a game is running or before one launches.
    public func newerRemote(_ files: [LocalSaveFile]) async -> [String: SaveRevision] {
        guard let client = await provider.currentClient(), await provider.isReachable() else { return [:] }
        var newer: [String: SaveRevision] = [:]
        for gameID in Set(files.map(\.line.gameID)) {
            guard let revisions = try? await client.saves(gameID: gameID).revisions else { continue }
            for file in files where file.line.gameID == gameID {
                let lineRevisions = revisions.filter { $0.kind == file.line.kind && $0.slot == file.line.slot }
                guard let head = lineRevisions.last(where: \.isHead) ?? lineRevisions.last,
                      head.id != state.lines[file.line.key]?.baseRevisionID,
                      // This device's own upload that hasn't been recorded as the base yet.
                      !state.queue.contains(where: { $0.line.key == file.line.key && $0.sha256 == head.sha256 }),
                      (try? Data(contentsOf: file.url)).map(Self.sha256) != head.sha256 else { continue }
                newer[file.line.key] = head
            }
        }
        return newer
    }

    private func commitLine(_ line: LineState, key: String, epoch: Int) {
        guard epoch == self.epoch else { return }
        state.lines[key] = line
        persistOrLog()
    }

    /// Applies the user's choice for a conflict reported by `prepare`.
    public func resolve(_ conflict: SaveConflict, choice: SaveConflictChoice, file: LocalSaveFile) async throws {
        let key = conflict.line.key
        switch choice {
        case .useRemote:
            guard file.canLoad(conflict.remote) else { throw SaveSyncError.incompatibleCore }
            let epoch = self.epoch
            guard let client = await provider.currentClient() else { throw SaveSyncError.noServer }
            // Preserve this device's copy as a branch before replacing it locally.
            if let localSHA = (try? Data(contentsOf: file.url)).map(Self.sha256), localSHA != state.lines[key]?.baseSHA256 || hasPending(key) {
                let base = state.lines[key]?.baseRevisionID
                guard enqueue(file, detachedFrom: .some(base)) else { throw SaveSyncError.couldNotKeepLocalCopy }
                dropAttachedPending(key)
            }
            try await download(conflict.remote, to: file.url, client: client)
            guard epoch == self.epoch else { throw SaveSyncError.noServer }
            var line = state.lines[key] ?? LineState()
            line.baseRevisionID = conflict.remote.id
            line.baseSHA256 = conflict.remote.sha256
            line.conflict = nil
            line.discarded = false
            state.lines[key] = line
        case .keepLocal:
            // Upload this copy on top of the other device's save so it becomes the newest revision, even if its
            // bytes match what this device last synced.
            var line = state.lines[key] ?? LineState()
            line.baseRevisionID = conflict.remote.id
            line.baseSHA256 = nil
            state.lines[key] = line
            if !hasPending(key) { enqueue(file, detachedFrom: nil) }
            line = state.lines[key] ?? line
            line.conflict = nil
            state.lines[key] = line
        }
        persistOrLog()
        await flush()
    }

    public func conflict(for line: SaveLine) -> SaveConflict? {
        state.lines[line.key]?.conflict.map { SaveConflict(line: line, remote: $0) }
    }

    private func hasPending(_ key: String) -> Bool { state.queue.contains { $0.line.key == key && !$0.detached } }

    private func dropAttachedPending(_ key: String) {
        for item in state.queue where item.line.key == key && !item.detached && item.id != uploadingID { remove(item.id) }
    }

    private func download(_ revision: SaveRevision, to url: URL, client: APIClient) async throws {
        let data = try await client.saveData(gameID: revision.gameID, revisionID: revision.id)
        guard Self.sha256(data) == revision.sha256 else { throw SaveSyncError.hashMismatch }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.modificationDate: revision.createdAt], ofItemAtPath: url.path)
    }

    // MARK: Helpers

    private func blobURL(_ id: UUID) -> URL { blobs.appendingPathComponent(id.uuidString) }

    private func persist() throws { try SyncStateFile.write(state, to: stateURL) }

    private func persistOrLog() { SyncStateFile.writeOrLog(state, to: stateURL) }

    static func describe(_ error: Error) -> String {
        (error as? APIClientError)?.description ?? error.localizedDescription
    }

    public static func sha256(_ data: Data) -> String {
        Hashing.sha256Hex(data)
    }
}

public enum SaveSyncError: Error, Equatable, CustomStringConvertible {
    case noServer, hashMismatch, incompatibleCore, couldNotKeepLocalCopy
    public var description: String {
        switch self {
        case .noServer: return "Not connected to a SupersEmu Server"
        case .hashMismatch: return "Downloaded save failed its integrity check"
        case .incompatibleCore: return "That save needs a different core version"
        case .couldNotKeepLocalCopy: return "Couldn't keep a copy of this device's save"
        }
    }
}

extension APIClient {
    /// `uploadSave` plus `branch=1` (keep only as a branch copy, never the head) or `ifHead=1` (become the head
    /// only if `parentID` still is; otherwise kept as a branch copy). Additive to the Wave 0 contract (save sync track).
    public func uploadSave(gameID: String, kind: SaveKind, slot: String, parentID: String?, coreID: String, coreVersion: String,
                           keepAsBranch: Bool, onlyIfHead: Bool = false, data: Data) async throws -> SaveUploadResponse {
        let path = Self.uploadSavePath(gameID: gameID, kind: kind, slot: slot, parentID: parentID, coreID: coreID,
                                       coreVersion: coreVersion, keepAsBranch: keepAsBranch, onlyIfHead: onlyIfHead)
        let body = try await raw("PUT", path, body: data, contentType: "application/octet-stream")
        return try SupersEmuJSON.decoder().decode(SaveUploadResponse.self, from: body)
    }

    /// File-backed variant that streams large save states directly from disk without holding them in memory.
    public func uploadSave(gameID: String, kind: SaveKind, slot: String, parentID: String?, coreID: String, coreVersion: String,
                           keepAsBranch: Bool, onlyIfHead: Bool = false, fileURL: URL) async throws -> SaveUploadResponse {
        let path = Self.uploadSavePath(gameID: gameID, kind: kind, slot: slot, parentID: parentID, coreID: coreID,
                                       coreVersion: coreVersion, keepAsBranch: keepAsBranch, onlyIfHead: onlyIfHead)
        let body = try await rawUpload("PUT", path, fileURL: fileURL, contentType: "application/octet-stream")
        return try SupersEmuJSON.decoder().decode(SaveUploadResponse.self, from: body)
    }

    private static func uploadSavePath(gameID: String, kind: SaveKind, slot: String, parentID: String?, coreID: String,
                                       coreVersion: String, keepAsBranch: Bool, onlyIfHead: Bool) -> String {
        var query = URLComponents()
        query.queryItems = [.init(name: "slot", value: slot), .init(name: "core", value: coreID),
                            .init(name: "coreVersion", value: coreVersion)]
        if keepAsBranch { query.queryItems?.append(.init(name: "branch", value: "1")) }
        if onlyIfHead { query.queryItems?.append(.init(name: "ifHead", value: "1")) }
        if let parentID { query.queryItems?.append(.init(name: "parent", value: parentID)) }
        return "/v1/saves/\(gameID)/\(kind.rawValue)?\(query.percentEncodedQuery ?? "")"
    }
}
