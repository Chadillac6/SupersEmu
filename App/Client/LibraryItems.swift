import Foundation
import SupersEmuKit

/// Only these changes need a fresh pass over save dates and local file sizes.
struct LibrarySource: Equatable, Sendable {
    let server: [GameSummary]
    let firstSeen: [String: Date]
    let local: [Game]
    let refresh: Int
}

/// Inputs are value snapshots. Selection and byte progress never invalidate the shelves.
struct LibraryRequest: Equatable, Sendable {
    let source: LibrarySource
    let downloaded: [String: DownloadCenter.DownloadedGame]
    let online: Bool
    let selectedSystem: String
    let query: String

    @concurrent func build(reusing previous: LibrarySnapshot?) async throws -> LibrarySnapshot {
        let catalog: LibraryCatalog
        if let previous, previous.request.source == source {
            catalog = previous.catalog
        } else {
            catalog = try LibraryCatalog(source: source)
        }
        try Task.checkCancellation()
        let items = catalog.items.map { $0.withDownload(downloaded[$0.id]) }
        let all = LibraryShelves.home(items, system: nil, online: online)
        let system = SystemID(rawValue: selectedSystem).flatMap { all.systems.contains($0) ? $0 : nil }
        let home = system == nil ? all : LibraryShelves.home(items, system: system, online: online)
        try Task.checkCancellation()
        let results = query.isEmpty ? [] : LibraryShelves.search(items, query: query, online: online)
        let quickItems = home.currentlyPlaying.isEmpty
            ? home.downloaded.filter { $0.id != home.featured?.id }
            : home.currentlyPlaying
        return LibrarySnapshot(request: self, catalog: catalog, system: system, home: home, gameCount: all.allGames.count,
                               unavailableCount: LibraryShelves.offlineUnavailableCount(items),
                               quickItems: quickItems, results: results)
    }
}

struct LibrarySnapshot: Sendable {
    let request: LibraryRequest
    let catalog: LibraryCatalog
    let system: SystemID?
    let home: HomeSections
    let gameCount: Int
    let unavailableCount: Int
    let quickItems: [LibraryItem]
    let results: [LibraryItem]
}

extension LibraryItem {
    /// Apply current availability to the catalog entry, which retains the local fallback after removal.
    func withDownload(_ download: DownloadCenter.DownloadedGame?) -> LibraryItem {
        guard source == .server, let download else { return self }
        var item = self
        item.isDownloaded = true
        item.playable = download.playableGame(hasResumePoint: lastPlayed != nil) ?? playable
        return item
    }
}

struct LibraryCatalog: Sendable {
    let items: [LibraryItem]
    let byID: [String: LibraryItem]

    init(source: LibrarySource) throws {
        // A local copy of a server game shows once and keeps the server's metadata.
        let localByID = Dictionary(source.local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let serverIDs = Set(source.server.map(\.id))
        let serverItems = try source.server.map { summary in
            try Task.checkCancellation()
            return LibraryItem(
                id: summary.id, title: summary.title, console: summary.system.displayName, system: summary.system,
                year: summary.year, genre: summary.genre, coverPath: summary.coverPath, size: summary.totalSize,
                addedAt: summary.addedAt ?? source.firstSeen[summary.id], source: .server,
                isDownloaded: false, playable: localByID[summary.id], lastPlayed: Self.lastPlayed(summary.id),
                heroPath: summary.heroPath ?? summary.backdropPath,
                logoPath: summary.logoPath, genres: summary.genres, players: summary.players, criticScore: summary.criticScore?.score,
                hasLocalCopy: localByID[summary.id] != nil)
        }
        let localItems = try source.local.filter { !serverIDs.contains($0.id) }.map { game in
            try Task.checkCancellation()
            return LibraryItem(
                id: game.id, title: game.title, console: game.console, system: CoreRegistry.systemID(forConsole: game.console).flatMap(SystemID.init(rawValue:)), year: nil, genre: nil, coverPath: nil,
                size: (try? FileManager.default.attributesOfItem(atPath: game.fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0,
                addedAt: nil, source: .local, isDownloaded: true, playable: game, lastPlayed: Self.lastPlayed(game.id))
        }
        items = LibraryShelves.visible(serverItems + localItems)
        byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private static func lastPlayed(_ gameID: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: AppPaths.autoState(for: gameID).path)[.modificationDate]) as? Date
    }
}
