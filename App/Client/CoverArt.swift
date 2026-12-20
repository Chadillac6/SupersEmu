import SwiftUI
import Observation
import SupersEmuKit
import ImageIO

@MainActor @Observable
final class ArtworkRevision {
    static let shared = ArtworkRevision()
    private(set) var value = 0

    func increment() { value &+= 1 }
}

/// Cover art from the server (authenticated), cached on disk for offline use, with a generated fallback tile.
struct CoverArt: View {
    @Environment(ServerSession.self) private var server
    let item: LibraryItem
    @State private var image: Image?

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Brand.Colors.card)
            .overlay {
                LinearGradient(colors: ArtworkCache.palette(item.id).map { $0.opacity(0.22) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                if let image {
                    image.resizable().scaledToFit()
                        .padding(6)
                } else {
                    ViewThatFits {
                        VStack(spacing: 6) {
                            Image(systemName: "gamecontroller.fill").font(.title2)
                            Text(item.title).font(.caption2.bold())
                                .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 6)
                        }
                        Image(systemName: "gamecontroller.fill").font(.caption)
                    }
                    .foregroundStyle(Brand.Colors.ink2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .task(id: "\(item.id)|\(ArtworkCache.taskID(item.coverPath, server))") {
                guard !Task.isCancelled else { return }
                image = nil
                await ArtworkCache.load(item.coverPath, key: item.id, server: server) { image = $0 }
            }
    }
}

/// Wide art for heroes and cards: the backdrop/screenshot, else the cover over a blurred copy of itself, else a gradient.
struct WideArt: View {
    @Environment(ServerSession.self) private var server
    let item: LibraryItem
    var preferCover = false
    var onArtworkReady: (() -> Void)? = nil
    /// Widest the sharp cover gets in a hero, leaving the rest of the card for its text.
    static let heroCoverFraction: CGFloat = 0.42
    @State private var hero: Image?
    @State private var cover: Image?

    var body: some View {
        Rectangle()
            .fill(LinearGradient(colors: ArtworkCache.palette(item.id), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                if let hero {
                    hero.resizable().scaledToFill()
                } else if let cover {
                    cover.resizable().scaledToFill().blur(radius: 28).opacity(0.75)
                }
            }
            // A separate overlay so the oversized blurred fill can't stretch the sharp cover past the card.
            .overlay(alignment: .trailing) {
                if hero == nil, let cover {
                    GeometryReader { proxy in
                        cover.resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10)).shadow(radius: 12)
                            .padding(18)
                            .frame(maxWidth: proxy.size.width * (preferCover ? Self.heroCoverFraction : 1), maxHeight: proxy.size.height, alignment: .trailing)
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .trailing)
                    }
                }
            }
            .clipped()
            // Clipping the pixels alone does not clip SwiftUI mouse hit testing.
            .contentShape(Rectangle())
            .task(id: "\(item.id)|\(preferCover)|\(ArtworkCache.taskID(item.heroPath, server))|\(item.coverPath ?? "")") {
                guard !Task.isCancelled else { return }
                hero = nil
                cover = nil
                if !preferCover {
                    await ArtworkCache.load(item.heroPath, key: ArtworkCache.key(item.id, item.heroPath), server: server) {
                        onArtworkReady?()
                        hero = $0
                    }
                }
                if !Task.isCancelled, hero == nil {
                    await ArtworkCache.load(item.coverPath, key: item.id, server: server) {
                        onArtworkReady?()
                        cover = $0
                    }
                }
            }
    }
}

/// Any server artwork path (screenshots, logos), loaded like covers. The placeholder shows until the image loads.
struct RemoteArtwork<Placeholder: View>: View {
    @Environment(ServerSession.self) private var server
    let gameID: String
    let path: String
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                image.resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: "\(gameID)|\(ArtworkCache.taskID(path, server))") {
            guard !Task.isCancelled else { return }
            image = nil
            await ArtworkCache.load(path, key: ArtworkCache.key(gameID, path), server: server) { image = $0 }
        }
    }
}

extension RemoteArtwork where Placeholder == Color {
    init(gameID: String, path: String, contentMode: ContentMode = .fill) {
        self.init(gameID: gameID, path: path, contentMode: contentMode) { Brand.Colors.card }
    }
}

enum ArtworkCache {
    /// Covers keep the bare game ID (older caches); other kinds add their path, e.g. `<id>-screenshot-0`.
    static func key(_ gameID: String, _ path: String?) -> String {
        guard let path, let range = path.range(of: "/artwork/") else { return gameID }
        let suffix = path[range.upperBound...].map { $0 == "/" || $0 == "\\" || $0 == ":" ? "-" : String($0) }.joined()
        return gameID + "-" + suffix
    }

    /// Keys come from server-supplied game IDs and paths; only plain names directly inside Covers are used.
    static func fileURL(forKey key: String) -> URL? {
        guard GameCache.isSafeID(key) else { return nil }
        let file = AppPaths.covers.appendingPathComponent(key)
        return GameCache.isDirectChild(file, of: AppPaths.covers) ? file : nil
    }

    /// Reruns artwork tasks on reconnect, so art that couldn't load offline appears.
    @MainActor static func taskID(_ path: String?, _ server: ServerSession) -> String {
        "\(path ?? "")|\(server.credential?.deviceID ?? "")|\(server.isOnline)|\(ArtworkRevision.shared.value)"
    }

    private static let disk = ArtworkDisk()

    /// Pull to refresh: art is fetched again as views next load it.
    @MainActor static func revalidateAll() {
        ArtworkRevision.shared.increment()
    }

    /// The disk copy straight away (works offline), then once per launch the server's, as replaced art keeps its path.
    @MainActor static func load(_ path: String?, key: String, server: ServerSession, show: (Image?) -> Void) async {
        guard !Task.isCancelled, let path else { return }
        let request = taskID(path, server)
        guard let cached = await disk.read(key: key, request: request, online: server.isOnline),
              !Task.isCancelled, request == taskID(path, server) else { return }
        if let image = cached.image { show(Image(decorative: image, scale: 1)) }
        guard server.isOnline, !cached.revalidated,
              let data = try? await server.data(atPath: path),
              !Task.isCancelled, request == taskID(path, server),
              let image = await disk.update(data, cached: cached, key: key, request: request),
              !Task.isCancelled, request == taskID(path, server) else { return }
        show(Image(decorative: image, scale: 1))
    }

    /// Looking up the newest valid screenshot can hash several full save states.
    @concurrent static func saveScreenshot(for id: String) async -> CGImage? {
        guard !Task.isCancelled,
              let url = SaveSlotStore(directory: AppPaths.stateDirectory(for: id)).latestScreenshotURL(),
              !Task.isCancelled, let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    @concurrent static func remoteScreenshot(_ data: Data) async -> CGImage? {
        decode(data)
    }

    static func palette(_ id: String) -> [Color] {
        let hue = Double(UInt8(id.prefix(2), radix: 16) ?? UInt8(abs(id.hashValue) % 255)) / 255
        return [
            Color(hue: hue, saturation: 0.75, brightness: 0.9),
            Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.8, brightness: 0.55),
        ]
    }

    /// ImageIO prepares pixels (including EXIF orientation) before SwiftUI sees the image.
    fileprivate static func decode(_ data: Data) -> CGImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            // Limit decoded memory for oversized server artwork.
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Serialize reads and atomic replacements so a slow response cannot overwrite a newer request.
private actor ArtworkDisk {
    struct Cached {
        let file: URL
        let data: Data?
        let image: CGImage?
        let revalidated: Bool
    }

    private var latest: [String: String] = [:]
    private var validated: [String: String] = [:]

    func read(key: String, request: String, online: Bool) -> Cached? {
        guard !Task.isCancelled, let file = ArtworkCache.fileURL(forKey: key) else { return nil }
        latest[key] = request
        if !online { validated.removeAll() }
        let data = try? Data(contentsOf: file)
        let image = data.flatMap(ArtworkCache.decode)
        return Cached(file: file, data: data, image: image, revalidated: image != nil && validated[key] == request)
    }

    func update(_ data: Data, cached: Cached, key: String, request: String) -> CGImage? {
        guard !Task.isCancelled, latest[key] == request else { return nil }
        if validated[key] == request, let current = try? Data(contentsOf: cached.file),
           let image = ArtworkCache.decode(current) {
            return image
        }
        if cached.image != nil, cached.data == data {
            validated[key] = request
            return nil
        }
        guard let image = ArtworkCache.decode(data), !Task.isCancelled else { return nil }
        do {
            try FileManager.default.createDirectory(at: AppPaths.covers, withIntermediateDirectories: true)
            try data.write(to: cached.file, options: .atomic)
            validated[key] = request
        } catch {
            // Still show the fetched image and retry caching next time.
        }
        return image
    }
}
