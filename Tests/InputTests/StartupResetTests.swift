import Foundation
import XCTest

final class StartupResetTests: XCTestCase {
    private var root: URL!
    private var systemCaches: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("SupersEmuStartupResetTests-\(UUID().uuidString)", isDirectory: true)
        root = base.appendingPathComponent("SupersEmu", isDirectory: true)
        systemCaches = base.appendingPathComponent("SystemCaches", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: systemCaches, withIntermediateDirectories: true)

        suiteName = "StartupResetTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        if let base = root?.deletingLastPathComponent() {
            try? FileManager.default.removeItem(at: base)
        }
    }

    private func seedFiles() throws -> (cacheFile: URL, coverFile: URL, snapshot: URL, sysCacheFile: URL, syncFile: URL, saveFile: URL, stateFile: URL, libraryFile: URL) {
        let fm = FileManager.default
        let cacheDir = root.appendingPathComponent("Cache/sonic", isDirectory: true)
        let coversDir = root.appendingPathComponent("Covers", isDirectory: true)
        let syncDir = root.appendingPathComponent("Sync/pending", isDirectory: true)
        let savesDir = root.appendingPathComponent("Saves", isDirectory: true)
        let statesDir = root.appendingPathComponent("States/sonic", isDirectory: true)
        let libraryDir = root.appendingPathComponent("Library/SNES", isDirectory: true)

        for dir in [cacheDir, coversDir, syncDir, savesDir, statesDir, libraryDir] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let cacheFile = cacheDir.appendingPathComponent("sonic.chd")
        let coverFile = coversDir.appendingPathComponent("sonic.png")
        let snapshot = root.appendingPathComponent("ServerLibrary.json")
        let sysCacheFile = systemCaches.appendingPathComponent("urlcache.db")
        let syncFile = syncDir.appendingPathComponent("queued.bin")
        let saveFile = savesDir.appendingPathComponent("sonic.srm")
        let stateFile = statesDir.appendingPathComponent("auto.state")
        let libraryFile = libraryDir.appendingPathComponent("local.sfc")

        for file in [cacheFile, coverFile, snapshot, sysCacheFile, syncFile, saveFile, stateFile, libraryFile] {
            try Data("payload".utf8).write(to: file)
        }

        return (cacheFile, coverFile, snapshot, sysCacheFile, syncFile, saveFile, stateFile, libraryFile)
    }

    func testDoesNothingWhenFlagsAreUnset() throws {
        let files = try seedFiles()

        let result = StartupReset.performIfRequested(
            defaults: defaults,
            root: root,
            systemCachesDirectory: systemCaches)

        XCTAssertEqual(result, .init(clearedCache: false, clearedPendingSaves: false))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.cacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.coverFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.snapshot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.sysCacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.syncFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.saveFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.stateFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.libraryFile.path))
    }

    func testResetCacheClearsOnlyCachesAndResetsSwitch() throws {
        let files = try seedFiles()
        defaults.set(true, forKey: StartupReset.resetCacheKey)

        let result = StartupReset.performIfRequested(
            defaults: defaults,
            root: root,
            systemCachesDirectory: systemCaches)

        XCTAssertEqual(result, .init(clearedCache: true, clearedPendingSaves: false))
        XCTAssertFalse(defaults.bool(forKey: StartupReset.resetCacheKey))

        XCTAssertFalse(FileManager.default.fileExists(atPath: files.cacheFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.coverFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.snapshot.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.sysCacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Cache").path))

        XCTAssertTrue(FileManager.default.fileExists(atPath: files.syncFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.saveFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.stateFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.libraryFile.path))
    }

    func testClearPendingSaveUploadsRemovesQueueOnlyAndPreservesSyncLines() throws {
        let files = try seedFiles()
        let stateURL = root.appendingPathComponent("Sync/sync-state.json")
        let initialState: [String: Any] = [
            "lines": [
                "sonic:native": [
                    "baseRevisionID": "rev-1",
                    "baseSHA256": "abc123",
                    "discarded": true,
                ],
            ],
            "queue": [
                ["id": UUID().uuidString, "sha256": "deadbeef"],
            ],
        ]
        try JSONSerialization.data(withJSONObject: initialState).write(to: stateURL)
        defaults.set(true, forKey: StartupReset.resetPendingSavesKey)

        let result = StartupReset.performIfRequested(
            defaults: defaults,
            root: root,
            systemCachesDirectory: systemCaches)

        XCTAssertEqual(result, .init(clearedCache: false, clearedPendingSaves: true))
        XCTAssertFalse(defaults.bool(forKey: StartupReset.resetPendingSavesKey))

        XCTAssertFalse(FileManager.default.fileExists(atPath: files.syncFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stateURL.path))

        let updatedData = try Data(contentsOf: stateURL)
        let updated = try XCTUnwrap(JSONSerialization.jsonObject(with: updatedData) as? [String: Any])
        let queue = try XCTUnwrap(updated["queue"] as? [Any])
        let lines = try XCTUnwrap(updated["lines"] as? [String: [String: Any]])
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(lines["sonic:native"]?["baseRevisionID"] as? String, "rev-1")
        XCTAssertEqual(lines["sonic:native"]?["discarded"] as? Bool, true)

        XCTAssertTrue(FileManager.default.fileExists(atPath: files.cacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.saveFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.stateFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.libraryFile.path))
    }

    func testClearPendingSaveUploadsRemovesCorruptSyncStateFile() throws {
        _ = try seedFiles()
        let stateURL = root.appendingPathComponent("Sync/sync-state.json")
        try Data("not-valid-json".utf8).write(to: stateURL)
        defaults.set(true, forKey: StartupReset.resetPendingSavesKey)

        let result = StartupReset.performIfRequested(
            defaults: defaults,
            root: root,
            systemCachesDirectory: systemCaches)

        XCTAssertEqual(result, .init(clearedCache: false, clearedPendingSaves: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateURL.path))
    }
}
