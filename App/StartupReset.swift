import Foundation

/// One-shot recovery actions toggled from the iOS Settings app (`Settings.bundle`) so users can
/// clear local caches before startup subsystems touch disk if the app fails to open.
enum StartupReset {
    static let resetCacheKey = "reset_cache_on_next_launch"
    static let resetPendingSavesKey = "reset_pending_save_uploads_on_next_launch"

    struct Result: Equatable {
        let clearedCache: Bool
        let clearedPendingSaves: Bool
    }

    @discardableResult
    static func performIfRequested(
        defaults: UserDefaults = .standard,
        root: URL,
        systemCachesDirectory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
        fileManager: FileManager = .default
    ) -> Result {
        let resetCache = defaults.bool(forKey: resetCacheKey)
        let resetPendingSaves = defaults.bool(forKey: resetPendingSavesKey)

        if resetCache {
            defaults.set(false, forKey: resetCacheKey)
            clearCache(root: root, systemCachesDirectory: systemCachesDirectory, fileManager: fileManager)
        }

        if resetPendingSaves {
            defaults.set(false, forKey: resetPendingSavesKey)
            clearPendingSaveUploads(root: root, fileManager: fileManager)
        }

        return Result(clearedCache: resetCache, clearedPendingSaves: resetPendingSaves)
    }

    private static func clearPendingSaveUploads(root: URL, fileManager: FileManager) {
        let syncDir = root.appendingPathComponent("Sync", isDirectory: true)
        let pendingDir = syncDir.appendingPathComponent("pending", isDirectory: true)
        try? fileManager.removeItem(at: pendingDir)

        let stateURL = syncDir.appendingPathComponent("sync-state.json")
        guard fileManager.fileExists(atPath: stateURL.path) else { return }

        guard let data = try? Data(contentsOf: stateURL),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            try? fileManager.removeItem(at: stateURL)
            return
        }

        json["queue"] = []
        if let updated = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) {
            try? updated.write(to: stateURL, options: .atomic)
        }
    }

    private static func clearCache(root: URL, systemCachesDirectory: URL?, fileManager: FileManager) {
        let cacheDir = root.appendingPathComponent("Cache", isDirectory: true)
        let coversDir = root.appendingPathComponent("Covers", isDirectory: true)
        let librarySnapshot = root.appendingPathComponent("ServerLibrary.json")

        for item in [cacheDir, coversDir, librarySnapshot] {
            try? fileManager.removeItem(at: item)
        }
        try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        if let systemCachesDirectory,
           let entries = try? fileManager.contentsOfDirectory(at: systemCachesDirectory, includingPropertiesForKeys: nil) {
            for entry in entries {
                try? fileManager.removeItem(at: entry)
            }
        }

        URLCache.shared.removeAllCachedResponses()
    }
}
