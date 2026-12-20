import SupersEmuKit
import SwiftUI

struct GameDetailView: View {
    @Environment(ServerSession.self) private var server
    @Environment(DownloadCenter.self) private var downloads
    @Environment(BIOSCenter.self) private var bios
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sceneGeometry) private var sceneGeometry
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    #endif
    let item: LibraryItem
    let onPlay: (Game) -> Void
    let onStartFresh: (Game) -> Void
    var onKeepLocal: (Game, SaveRevision) -> Void = { _, _ in }
    @State private var detail: GameDetail?
    @State private var remoteProgress: RemoteProgress?
    @State private var isConfirmingStartOver = false
    @State private var isShowingCheats = false
    @State private var containerWidth: CGFloat = 0

    var body: some View {
        let layout = detailLayout
        let effectiveWidth = containerWidth > 0 ? containerWidth : sceneGeometry.usableBounds.width
        let showSideBySide = layout.usesSideBySideDetail && effectiveWidth >= 560
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showSideBySide {
                    sideBySideTop(layout: layout, containerWidth: effectiveWidth)
                        .padding(contentPadding)
                    Rectangle()
                        .fill(Brand.Colors.line)
                        .frame(height: 1)
                        .padding(.horizontal, contentPadding)
                    VStack(alignment: .leading, spacing: 18) {
                        tags
                        detailBodySections
                    }
                    .padding(contentPadding)
                } else {
                    header
                    VStack(alignment: .leading, spacing: short ? 12 : 18) {
                        if !short { tags }
                        notices
                        actions
                        if short { tags }
                        detailBodySections
                    }
                    .padding(contentPadding)
                }
            }
        }
        .background(Brand.Colors.paper.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 680, minHeight: 360, idealHeight: 760)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("detail-done") }
        }
        .task(id: item.id) {
            server.watchForFreeze(.details, system: item.system?.rawValue, downloaded: item.isDownloaded)
            if item.system?.requiresBIOS == true { await bios.sync(using: server) }
        }
        .task(id: "\(item.id)|\(server.isOnline)") {
            guard item.source == .server, server.isOnline,
                  let response = try? await server.detail(for: item.id),
                  !Task.isCancelled, response.game.id == item.id else { return }
            detail = response
        }
        // Re-checks once a download finishes, since a cloud-only game has no local save to compare against.
        .task(id: server.isOnline ? playableGame : nil) { await loadRemoteProgress() }
        .onChange(of: mustUnfold) { _, folded in
            if folded { isConfirmingStartOver = false }
        }
    }

    private func artworkReady() {
        guard downloads.state(for: item.id) == nil else { return }
        server.watchForFreeze(.artwork, system: item.system?.rawValue, downloaded: item.isDownloaded)
    }

    private var short: Bool { sceneGeometry.capacity.isShort }
    private var contentPadding: CGFloat { detailLayout.contentPadding }

    private var currentPosture: ScenePosture {
        #if os(iOS)
        postureSource.posture
        #else
        .unknown
        #endif
    }

    private var detailLayout: DuoHomeLayout {
        DuoHomeLayout.resolve(posture: currentPosture, geometry: sceneGeometry)
    }

    @ViewBuilder private var notices: some View {
        if let system = item.system, system.isBeta() {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BetaBadge()
                Text("\(system.displayName) on iPhone and iPad is in beta. Games may run slowly or not start.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("system-beta")
        }
        if let system = item.system, bios.isMissing(system) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(system.missingBIOSMessage).font(.headline)
                    Text("Add the BIOS file to \(server.serverName) and it will sync to this device automatically.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("needs-bios")
        }
    }

    @ViewBuilder private var detailBodySections: some View {
        if let detail = gameDetail, detail.discCount > 1 {
            Label("\(detail.discCount) discs · \(Self.size(detail.totalFileSize)) total", systemImage: "opticaldisc")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("disc-count")
        }
        if let summary = gameDetail?.summary, !summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary).foregroundStyle(.secondary).accessibilityIdentifier("detail-intro")
                if let source = gameDetail?.summarySource, let url = source.url.flatMap(URL.init(string:)) {
                    Link("From \(source.name)", destination: url).font(.caption)
                }
            }
        }
        reviews
        screenshots
        if let files = gameDetail?.files, files.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Files").font(.headline)
                ForEach(files) { file in
                    Text("\(file.filename) · \(Self.size(file.size))").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func sideBySideTop(layout: DuoHomeLayout, containerWidth: CGFloat) -> some View {
        let available = max(0, containerWidth - contentPadding * 2)
        let gap: CGFloat = 24
        let minActionWidth: CGFloat = 200
        let maxArtWidth = max(180, available - gap - minActionWidth)
        let artWidth = available > 0
            ? min(max(180, (available - gap) * layout.detailArtWidthFraction), maxArtWidth)
            : 280
        return HStack(alignment: .top, spacing: gap) {
            WideArt(item: item, onArtworkReady: artworkReady)
                .aspectRatio(4 / 3, contentMode: .fill)
                .frame(width: artWidth)
                .clipShape(RoundedRectangle(cornerRadius: Brand.Radii.card))
                .overlay {
                    RoundedRectangle(cornerRadius: Brand.Radii.card)
                        .stroke(Brand.Colors.line, lineWidth: 1)
                }
                .overlay(alignment: .topLeading) {
                    if let logo = item.logoPath ?? gameDetail?.logoPath {
                        RemoteArtwork(gameID: item.id, path: logo, contentMode: .fit) { EmptyView() }
                            .frame(maxWidth: 220, maxHeight: 70, alignment: .leading)
                            .padding(16)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("detail-hero")

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(Brand.displayTitle)
                        .foregroundStyle(Brand.Colors.ink)
                        .lineLimit(3)
                        .accessibilityIdentifier("detail-title")
                    Text(metadata)
                        .font(Brand.eyebrow)
                        .tracking(0.8)
                        .foregroundStyle(Brand.Colors.ink2)
                    AvailabilityBadge(item: item, state: downloads.state(for: item.id))
                        .padding(.top, 2)
                }
                notices
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        Group {
            if short {
                headerSummary
                    .padding(contentPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                detailArtwork
                    .overlay(alignment: .bottomLeading) {
                        headerSummary
                            .padding(.horizontal, contentPadding)
                            .offset(y: 40)
                    }
                    .padding(.bottom, 40)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail-hero")
    }

    private var detailArtwork: some View {
        WideArt(item: item, onArtworkReady: artworkReady)
            .frame(height: sceneGeometry.capacity.isNarrow ? 220 : 260)
            .overlay {
                LinearGradient(colors: [.clear, Brand.Colors.paper], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .topLeading) {
                if let logo = item.logoPath ?? gameDetail?.logoPath {
                    RemoteArtwork(gameID: item.id, path: logo, contentMode: .fit) { EmptyView() }
                        .frame(maxWidth: 260, maxHeight: 80, alignment: .leading)
                        .padding(20)
                        .accessibilityHidden(true)
                }
            }
    }

    private var headerSummary: some View {
        HStack(alignment: short ? .center : .bottom, spacing: short ? 12 : 18) {
            CoverArt(item: item).frame(width: short ? 76 : 110).shadow(radius: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(short ? .title2.bold() : Brand.displayTitle)
                    .foregroundStyle(Brand.Colors.ink).lineLimit(3)
                    .accessibilityIdentifier("detail-title")
                Text(metadata).font(Brand.eyebrow).tracking(0.8).foregroundStyle(Brand.Colors.ink2)
                AvailabilityBadge(item: item, state: downloads.state(for: item.id))
            }
        }
    }

    private var tags: some View {
        let values = facts
        return VStack(spacing: 0) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, fact in
                HStack(alignment: .firstTextBaseline) {
                    Text(fact.label.uppercased())
                        .font(Brand.eyebrow)
                        .tracking(0.8)
                        .foregroundStyle(Brand.Colors.ink3)
                    Spacer(minLength: 20)
                    Text(fact.value)
                        .foregroundStyle(Brand.Colors.ink)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 10)
                if index < values.count - 1 {
                    Rectangle().fill(Brand.Colors.line).frame(height: 1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail-tags")
    }

    private var facts: [(label: String, value: String)] {
        var rows: [(String, String)] = [("System", item.console)]
        if let year = item.year { rows.append(("Year", String(year))) }
        let genres = item.genres ?? item.genre.map { [$0] } ?? []
        if !genres.isEmpty { rows.append(("Genre", genres.joined(separator: ", "))) }
        if let players = item.players { rows.append(("Players", players > 1 ? "1–\(players)" : "1")) }
        if let publisher = gameDetail?.game.publisher, !publisher.isEmpty { rows.append(("Publisher", publisher)) }
        if let region = gameDetail?.game.region, !region.isEmpty { rows.append(("Region", region)) }
        return rows.map { (label: $0.0, value: $0.1) }
    }

    /// Critic score (IGDB, only when the server has a key), the Wikipedia reception summary and an IGN link.
    @ViewBuilder private var reviews: some View {
        let score = gameDetail?.game.criticScore
        let reception = gameDetail?.reception
        let link = gameDetail?.reviewLink.flatMap { link in URL(string: link.url).map { (link.name, $0) } }
        if score != nil || reception != nil || link != nil {
            VStack(alignment: .leading, spacing: 12) {
                Text("Reviews").font(.headline)
                if let score {
                    HStack(spacing: 12) {
                        Text("\(score.score)")
                            .font(.title2.bold().monospacedDigit())
                            .frame(width: 54, height: 54)
                            .foregroundStyle(.white)
                            .background(Self.scoreColor(score.score), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Critic score").font(.subheadline.bold())
                            Text(score.source).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("critic-score")
                }
                if let reception {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(reception.text).foregroundStyle(.secondary)
                        if let url = reception.url.flatMap(URL.init(string:)) {
                            Link(reception.source, destination: url).font(.caption)
                        }
                    }
                    .accessibilityIdentifier("reception")
                }
                if let (name, url) = link {
                    Link(destination: url) { Label("Read on \(name)", systemImage: "arrow.up.right.square") }
                        .accessibilityIdentifier("review-link")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.Colors.card, in: RoundedRectangle(cornerRadius: Brand.Radii.card))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radii.card).stroke(Brand.Colors.line, lineWidth: 1))
        }
    }

    @ViewBuilder private var screenshots: some View {
        let paths = [gameDetail?.titleScreenPath].compactMap { $0 } + (gameDetail?.screenshotPaths ?? [])
        if !paths.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Screenshots").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(paths, id: \.self) { path in
                            RemoteArtwork(gameID: item.id, path: path)
                                .frame(width: 220, height: 160)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
            }
            .accessibilityIdentifier("screenshots")
        }
    }

    static func scoreColor(_ score: Int) -> Color {
        score >= 75 ? Color(red: 79 / 255, green: 122 / 255, blue: 82 / 255)
            : score >= 50 ? Color(red: 176 / 255, green: 138 / 255, blue: 46 / 255) : Brand.Colors.red
    }

    private var metadata: String {
        var parts = [item.console]
        if let year = item.year { parts.append(String(year)) }
        if let genre = item.genre { parts.append(genre) }
        if item.size > 0 { parts.append(Self.size(item.size)) }
        return parts.joined(separator: " · ").uppercased()
    }

    private var cheatsTitle: String {
        let count = CheatLibrary.shared.cheats(for: item.id).count
        return count == 0 ? "Cheats" : "Cheats (\(count))"
    }

    private struct RemoteProgress {
        let revision: SaveRevision
        let screenshot: Image?
        /// False when the save needs a core build this app doesn't have.
        let loadable: Bool
    }

    /// A resume point another device saved after this one last synced.
    private func loadRemoteProgress() async {
        guard !Task.isCancelled else { return }
        remoteProgress = nil
        guard let game = playableGame, server.isOnline else { return }
        let file = LocalSaveFile(line: SaveLine(gameID: game.id, kind: .auto), url: AppPaths.autoState(for: game.id),
                                 core: nil, requiresMatchingCore: true)
        guard let head = await SaveSync.shared.engine.newerRemote([file])[file.line.key], !Task.isCancelled else { return }
        let coreID = CoreRegistry.coreID(for: game.fileURL, console: game.console)
        let loadable = head.coreID == coreID && InstalledCores.core(id: coreID).map { $0.canLoadState(from: head) } != false
        var screenshot: Image?
        if let data = await SaveSync.shared.screenshot(for: head),
           let image = await ArtworkCache.remoteScreenshot(data) {
            screenshot = Image(decorative: image, scale: 1)
        }
        guard !Task.isCancelled else { return }
        remoteProgress = RemoteProgress(revision: head, screenshot: screenshot, loadable: loadable)
    }

    private func continueCard(_ progress: RemoteProgress, game: Game) -> some View {
        let device = progress.revision.deviceName ?? "another device"
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Group {
                    if let image = progress.screenshot {
                        image.resizable().interpolation(.none).aspectRatio(contentMode: .fill)
                    } else {
                        WideArt(item: item)
                    }
                }
                .frame(width: short ? 88 : 128, height: short ? 66 : 96)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityIdentifier("continue-remote-screenshot")
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEWER PROGRESS").font(Brand.eyebrow).tracking(0.8).foregroundStyle(Brand.Colors.red)
                    Label(device, systemImage: SaveDevice.symbol(for: device))
                        .font(.headline)
                        .foregroundStyle(Brand.Colors.ink)
                    Text("Saved \(progress.revision.createdAt, format: .relative(presentation: .named))")
                        .font(.callout)
                        .foregroundStyle(Brand.Colors.ink2)
                }
            }
            if progress.loadable {
                Button {
                    dismiss()
                    onPlay(game)
                } label: {
                    Label("Continue from \(device)", systemImage: "play.fill")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(BrandPrimaryButtonStyle())
                .controlSize(.large)
                .disabled(playIsDisabled)
                .accessibilityIdentifier("detail-continue-remote")
                if game.hasResumePoint {
                    Button {
                        dismiss()
                        onKeepLocal(game, progress.revision)
                    } label: {
                        Label("Use This \(SaveDevice.thisDevice)'s Save", systemImage: SaveDevice.symbol(for: SaveDevice.thisDevice))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BrandSecondaryButtonStyle())
                    .controlSize(.large)
                    .disabled(playIsDisabled)
                    .accessibilityIdentifier("detail-keep-local")
                }
            } else {
                Text("This save needs a different emulator core than this \(SaveDevice.thisDevice) has. Update SupersEmu here to load it; it stays on the server.")
                    .font(.callout)
                    .foregroundStyle(Brand.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("continue-remote-incompatible")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.Colors.card, in: RoundedRectangle(cornerRadius: Brand.Radii.card))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radii.card).stroke(Brand.Colors.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("continue-remote")
    }

    private func stackedActions(_ game: Game) -> some View {
        VStack(spacing: 10) {
            if let remoteProgress {
                continueCard(remoteProgress, game: game)
                // The remote save can't load here, so keep this device's own Play / Resume.
                if !remoteProgress.loadable { playButton(game) }
            } else {
                playButton(game)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { secondaryActions(game, fill: false) }
                VStack(spacing: 8) { secondaryActions(game, fill: true) }
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private var playIsDisabled: Bool {
        mustUnfold || bios.isMissing(item.system) || bios.isSyncing && item.system?.requiresBIOS == true
    }

    private var mustUnfold: Bool {
        #if os(iOS)
        !postureSource.posture.allowsGameLaunch
        #else
        false
        #endif
    }

    private func playButton(_ game: Game) -> some View {
        Button {
            dismiss()
            onPlay(game)
        } label: {
            Label(game.hasResumePoint ? "Resume" : "Play", systemImage: "play.fill")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(BrandPrimaryButtonStyle())
        .controlSize(.large)
        .disabled(playIsDisabled)
        .opacity(mustUnfold ? 0.5 : 1)
        .accessibilityIdentifier("detail-play")
    }

    @ViewBuilder private func secondaryActions(_ game: Game, fill: Bool) -> some View {
        if game.hasResumePoint {
            Button {
                isConfirmingStartOver = true
            } label: {
                Label("Start over", systemImage: "arrow.counterclockwise")
                    .fixedSize(horizontal: !fill, vertical: true)
                    .frame(minWidth: fill ? nil : 140, maxWidth: fill ? .infinity : nil)
            }
            .buttonStyle(BrandSecondaryButtonStyle())
            .controlSize(.large)
            .disabled(playIsDisabled)
            .opacity(mustUnfold ? 0.5 : 1)
            .accessibilityIdentifier("detail-start-over")
        }

        if let system = item.system, CheatCodec.supportsCheats(system) {
            Button {
                isShowingCheats = true
            } label: {
                Label(cheatsTitle, systemImage: "wand.and.stars")
                    .fixedSize(horizontal: !fill, vertical: true)
                    .frame(minWidth: fill ? nil : 110, maxWidth: fill ? .infinity : nil)
            }
            .buttonStyle(BrandSecondaryButtonStyle())
            .controlSize(.large)
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .help("Cheats (Shift-Command-C)")
            .accessibilityIdentifier("detail-cheats")
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let game = playableGame {
                if mustUnfold {
                    Label("Unfold to play", systemImage: "rectangle.expand.vertical")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Brand.Colors.ink2)
                        .accessibilityIdentifier("detail-unfold-to-play")
                }
                stackedActions(game)
                .sheet(isPresented: $isShowingCheats) {
                    if let system = item.system {
                        CheatsView(gameID: item.id, title: item.title, system: system)
                    }
                }
                .task {
                    if let system = item.system, CheatCodec.supportsCheats(system) { await CheatLibrary.shared.load(item.id) }
                }
                .confirmationDialog("Start over from the beginning?", isPresented: $isConfirmingStartOver, titleVisibility: .visible) {
                    Button("Start over", role: .destructive) {
                        guard !playIsDisabled else { return }
                        dismiss()
                        onStartFresh(game)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Unsaved progress since your last in-game save will be lost. In-game saves are kept.")
                }
            }
            if item.source == .server {
                switch downloads.state(for: item.id) {
                case .downloading(let progress):
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress.fraction).accessibilityIdentifier("download-progress")
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                downloadStatus(progress).fixedSize(horizontal: true, vertical: false)
                                Spacer()
                                cancelDownloadButton
                            }
                            VStack(alignment: .leading) {
                                downloadStatus(progress)
                                cancelDownloadButton
                            }
                        }
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    if downloads.isDownloaded(item.id) {
                        removeDownloadButton
                    } else {
                        downloadButton(title: "Retry Download")
                    }
                case nil:
                    if downloads.isDownloaded(item.id) {
                        if playableGame == nil {
                            Label("\(item.console) games can't be played in this version yet.", systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("unsupported-system")
                        }
                        removeDownloadButton
                    } else if item.playable != nil {
                        Label("On this device", systemImage: "internaldrive").foregroundStyle(.secondary)
                    } else if server.isOnline {
                        downloadButton(title: "Download (\(Self.size(item.size)))")
                    } else {
                        Label("Unavailable offline. Connect to \(server.serverName) to download this game.", systemImage: "icloud.slash")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("unavailable-offline")
                    }
                }
            }
        }
    }

    private func downloadStatus(_ progress: DownloadProgress) -> some View {
        Text("Downloading \(Self.size(progress.receivedBytes)) of \(Self.size(progress.totalBytes))")
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
    }

    private var cancelDownloadButton: some View {
        Button("Cancel") { downloads.cancel(item.id) }.accessibilityIdentifier("download-cancel")
    }

    /// The server's detail, or the downloaded copy's when offline.
    private var gameDetail: GameDetail? { detail ?? downloads.downloaded[item.id]?.detail }

    private var playableGame: Game? { item.playable }

    private var removeDownloadButton: some View {
        Button(role: .destructive) { downloads.remove(item.id) } label: {
            Label("Remove Download", systemImage: "trash")
        }
        .accessibilityIdentifier("remove-download")
    }

    private func downloadButton(title: String) -> some View {
        Button {
            server.watchForFreeze(.download, system: item.system?.rawValue, downloaded: item.isDownloaded)
            downloads.start(item.id, total: item.size, session: server)
        } label: {
            Label(title, systemImage: "arrow.down.circle.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(BrandPrimaryButtonStyle())
        .controlSize(.large)
        .disabled(!server.isOnline)
        .accessibilityIdentifier("download-game")
    }

    static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// "Downloaded" / "Cloud" / "On this device" / live percentage.
struct AvailabilityBadge: View {
    let item: LibraryItem
    let state: DownloadCenter.State?

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption.bold())
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Brand.Colors.surface, in: Capsule())
            .overlay(Capsule().stroke(Brand.Colors.line, lineWidth: 1))
            .accessibilityIdentifier("availability-badge")
    }

    private var text: String {
        if case .downloading(let progress) = state { return "\(Int(progress.fraction * 100))%" }
        if case .failed = state { return "Download failed" }
        if item.isLocalCopy { return "On this device" }
        return item.isDownloaded ? "Downloaded" : "Cloud"
    }

    private var symbol: String {
        if case .downloading = state { return "arrow.down.circle" }
        if case .failed = state { return "exclamationmark.triangle" }
        if item.isLocalCopy { return "internaldrive" }
        return item.isDownloaded ? "checkmark.circle.fill" : "icloud"
    }
}
