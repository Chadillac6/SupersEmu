import SupersEmuKit
import SwiftUI
import UniformTypeIdentifiers

/// Home: console selector, hero, Now Playing, Downloaded, then Not Downloaded.
struct LibraryView: View {
    @Environment(GameLibrary.self) private var library
    @Environment(ServerSession.self) private var server
    @Environment(DownloadCenter.self) private var downloads
    @Environment(\.scenePhase) private var scenePhase
    @Environment(BIOSCenter.self) private var bios
    #if os(macOS)
    @ObservedObject private var updater = AppUpdater.shared
    #endif
    @Environment(\.sceneGeometry) private var sceneGeometry
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    #endif
    @AppStorage("home.system") private var selectedSystem = ""
    let onPlay: (Game) -> Void
    let onStartFresh: (Game) -> Void
    var onKeepLocal: (Game, SaveRevision) -> Void = { _, _ in }
    @State private var isImporting = false
    @State private var isConnecting = false
    @State private var selected: LibraryItem?
    @State private var query = ""
    @State private var isShowingControls = false

    @State private var snapshot: LibrarySnapshot?
    @State private var refresh = 0

    private var request: LibraryRequest {
        LibraryRequest(source: LibrarySource(server: server.games, firstSeen: server.firstSeen,
                                             local: library.games, refresh: refresh),
                       downloaded: downloads.downloaded, online: online, selectedSystem: selectedSystem, query: query)
    }

    /// Offline, only games that launch without the server are listed.
    private var online: Bool { server.isOnline || !server.isPaired }

    private var compact: Bool { sceneGeometry.capacity.isNarrow }

    private var currentPosture: ScenePosture {
        #if os(iOS)
        postureSource.posture
        #else
        .unknown
        #endif
    }

    private var homeLayout: DuoHomeLayout {
        DuoHomeLayout.resolve(posture: currentPosture, geometry: sceneGeometry)
    }

    var body: some View {
        let request = self.request
        let system = snapshot?.system
        let home = snapshot?.home ?? .empty
        let theme = SystemTheme.theme(for: system)
        let layout = homeLayout
        let sectionSpacing: CGFloat = sceneGeometry.capacity.isShort ? 16 : (layout.usesSplitHero ? 20 : 24)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: sectionSpacing) {
                    ConnectionBanner(unavailableCount: snapshot?.unavailableCount ?? 0)
                    if !query.isEmpty {
                        searchResults
                    } else if snapshot?.gameCount == 0 {
                        emptyState
                    } else if let snapshot {
                        SystemSelectorBar(theme: theme, systems: home.systems, selection: Binding(
                            get: { system }, set: { selectedSystem = $0?.rawValue ?? "" }),
                                         statusLine: homeStatusLine(snapshot.gameCount),
                                         horizontalPadding: layout.contentPadding)
                        if let featured = home.featured {
                            if layout.usesSplitHero {
                                let quickTitle = home.currentlyPlaying.isEmpty ? "Ready to Play" : "Now Playing"
                                HomeFeatureRow(
                                    featured: featured, theme: theme, primaryTitle: heroTitle(featured),
                                    primaryLaunchesGame: heroPlayable(featured) != nil,
                                    primary: { heroAction(featured) }, details: { open(featured) },
                                    recentTitle: quickTitle, recentItems: snapshot.quickItems, selectRecent: open,
                                    layout: layout)
                            } else {
                                HomeHero(item: featured, theme: theme, primaryTitle: heroTitle(featured),
                                         primaryLaunchesGame: heroPlayable(featured) != nil,
                                         primary: { heroAction(featured) }, details: { open(featured) })
                            }
                        }
                        if !layout.usesSplitHero && !home.currentlyPlaying.isEmpty {
                            CurrentlyPlayingRow(items: home.currentlyPlaying, select: open)
                        }
                        VStack(alignment: .leading, spacing: sectionSpacing) {
                            if !home.downloaded.isEmpty {
                                GameGridSection(title: "Downloaded", identifier: "shelf-downloaded",
                                                games: home.downloaded, select: open, layout: layout)
                            }
                            if !home.notDownloaded.isEmpty {
                                GameGridSection(title: "Not Downloaded", identifier: "shelf-not-downloaded",
                                                games: home.notDownloaded, select: open, layout: layout)
                            }
                        }
                        .accessibilityIdentifier("shelf-all")
                    }
                }
                .padding(.vertical, sceneGeometry.capacity.isShort ? 8 : 14)
            }
            .background {
                Brand.Colors.paper.ignoresSafeArea()
            }
            .navigationTitle(system?.displayName ?? "SupersEmu")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .modifier(LibrarySearch(query: $query, short: sceneGeometry.capacity.isShort))
            .refreshable {
                ArtworkCache.revalidateAll()
                await server.refresh()
                refresh &+= 1
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    BrandLockup(size: 18)
                        .accessibilityIdentifier("home-logo")
                }
                ToolbarItem(placement: .primaryAction) {
                    profileMenu
                }
                #if os(macOS)
                if case .readyToInstall(let version) = updater.status {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Update \(version) ready, Restart", systemImage: "arrow.clockwise") {
                            updater.installNow()
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.Colors.red)
                        .accessibilityIdentifier("update-ready")
                    }
                }
                #endif
            }
            #if os(macOS)
            .toolbar(removing: .title)
            #endif
            .sheet(isPresented: $isShowingControls) {
                NavigationStack {
                    ControlsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { isShowingControls = false } }
                        }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importFiles(urls) }
            }
            .sheet(item: $selected) { item in
                NavigationStack { GameDetailView(item: liveItem(item), onPlay: onPlay, onStartFresh: onStartFresh,
                                                onKeepLocal: onKeepLocal) }
                    .environment(server)
                    .environment(downloads)
                    .environment(bios)
            }
            .sheet(isPresented: $isConnecting) {
                NavigationStack {
                    OnboardingView(onSkip: nil)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isConnecting = false } }
                        }
                }
                .environment(server)
                #if os(macOS)
                .frame(minWidth: 420, minHeight: 520)
                #endif
            }
            .onChange(of: server.isPaired) { _, paired in if paired { isConnecting = false } }
            .onChange(of: server.credential?.deviceID) { _, _ in
                selected = nil
                snapshot = nil
                refresh &+= 1
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { refresh &+= 1 }
            }
            .safeAreaInset(edge: .bottom) {
                if let message = library.importMessage {
                    Text(message)
                        .font(.callout)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .foregroundStyle(Brand.Colors.ink)
                        .background(Brand.Colors.surface, in: Capsule())
                        .overlay { Capsule().stroke(Brand.Colors.line, lineWidth: 1) }
                        .padding(.bottom, 12)
                        .accessibilityIdentifier("import-message")
                }
            }
        }
        .task(id: request) {
            guard snapshot?.request != request,
                  let updated = try? await request.build(reusing: snapshot),
                  !Task.isCancelled, request == self.request else { return }
            snapshot = updated
        }
    }

    private func open(_ item: LibraryItem) {
        server.watchForFreeze(.selection, system: item.system?.rawValue, downloaded: item.isDownloaded)
        selected = snapshot?.catalog.byID[item.id] ?? item
    }

    private func heroPlayable(_ item: LibraryItem) -> Game? {
        let game = liveItem(item).playable
        return bios.isMissing(item.system) || (bios.isSyncing && item.system?.requiresBIOS == true) ? nil : game
    }

    private func heroTitle(_ item: LibraryItem) -> String {
        guard let game = heroPlayable(item) else { return item.isCloudOnly ? "Get Game" : "View Game" }
        return game.hasResumePoint ? "Resume" : "Play"
    }

    /// Plays straight away when it can; otherwise the pop-up has the download/BIOS controls.
    private func heroAction(_ item: LibraryItem) {
        if let game = heroPlayable(item) { onPlay(game) } else { open(item) }
    }

    /// Resolve only the tapped game, including changes made while the sheet is open.
    private func liveItem(_ item: LibraryItem) -> LibraryItem {
        let entry = snapshot?.catalog.byID[item.id] ?? item
        return entry.withDownload(downloads.downloaded[item.id])
    }

    private var profileMenu: some View {
        Menu {
            Button(statusText) {}
                .disabled(true)
            if server.isPaired {
                Button("Refresh Library", systemImage: "arrow.clockwise") { Task { await server.refresh() } }
            }
            Button("Import Games…", systemImage: "square.and.arrow.down.on.square") { isImporting = true }
                .accessibilityIdentifier("import-games")
            Button("Controls…", systemImage: "gamecontroller") { isShowingControls = true }
                .accessibilityIdentifier("library-controls")
            if server.isPaired {
                Button("Disconnect & Remove Downloads", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    server.signOut()
                    downloads.removeAll()
                }
            } else {
                Button("Connect to Server…", systemImage: "server.rack") { isConnecting = true }
                    .accessibilityIdentifier("connect-server")
            }
        } label: {
            if server.status == .connecting {
                ProgressView()
                    .controlSize(.regular)
                    .frame(width: 32, height: 32)
                    .accessibilityLabel("Server, connecting")
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(Brand.Colors.ink)
                    .overlay(alignment: .bottomTrailing) {
                        if server.isPaired {
                            Circle()
                                .fill(server.isOnline ? Color.green : Color.gray)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Brand.Colors.paper, lineWidth: 1))
                                .offset(x: 1, y: 1)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .accessibilityLabel("Profile")
                    .accessibilityIdentifier("server-menu")
            }
        }
        .accessibilityIdentifier("profile-menu")
        .accessibilityValue(server.status == .connecting ? "Connecting" : "")
    }

    private func homeStatusLine(_ count: Int) -> String {
        if server.status == .connecting {
            return "\(count) GAMES · \(server.serverName.uppercased()) · CONNECTING"
        }
        guard server.isPaired else { return "\(count) GAMES · ON THIS DEVICE" }
        return "\(count) GAMES · \(server.serverName.uppercased()) · \(server.isOnline ? "CONNECTED" : "OFFLINE")"
    }

    private var statusText: String {
        if server.status == .connecting { return "\(server.serverName) · Connecting" }
        return server.isPaired ? "\(server.serverName) · \(server.isOnline ? "Connected" : "Offline")" : "Not connected"
    }

    private var searchResults: some View {
        let results = snapshot?.results ?? []
        let layout = homeLayout
        return Group {
            if results.isEmpty {
                Text("No games match \u{201C}\(query)\u{201D}")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, sceneGeometry.capacity.isShort ? 24 : 80)
            } else {
                LazyVGrid(columns: GameGridLayout.columns(layout: layout, compact: compact, regularSpacing: 18),
                          spacing: GameGridLayout.rowSpacing(layout: layout, compact: compact, regularSpacing: 22)) {
                    ForEach(results) { item in
                        Button { open(item) } label: { GameCard(item: item) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("game-card")
                            .accessibilityLabel(item.title)
                    }
                }
                .padding(.horizontal, layout.contentPadding)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "gamecontroller").font(.system(size: 56)).foregroundStyle(Brand.Colors.ink3)
            Text("Your library is empty").font(.title2.bold()).foregroundStyle(Brand.Colors.ink)
            Text(emptyText).multilineTextAlignment(.center).foregroundStyle(Brand.Colors.ink2)
            Button("Import Games") { isImporting = true }
                .buttonStyle(BrandPrimaryButtonStyle())
                .accessibilityIdentifier("import-games-empty")
            if !server.isPaired {
                Button("Connect to Server") { isConnecting = true }
                    .buttonStyle(BrandSecondaryButtonStyle())
                    .accessibilityIdentifier("connect-server-empty")
            }
        }
        .frame(maxWidth: 360)
        .padding(.top, sceneGeometry.capacity.isShort ? 16 : 100)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private var emptyText: String {
        if server.isPaired, server.isOnline { return "Add games on your server, or import games you own (SNES, Game Boy, Game Boy Color, GBA, Genesis, Sega CD, 32X, PlayStation, N64) onto this device." }
        if server.isPaired { return "Nothing is downloaded yet. Connect to your server to download games." }
        return "Import games you own (SNES, Game Boy, Game Boy Color, GBA, Genesis, Sega CD, 32X, PlayStation, N64), or connect to your SupersEmu Server."
    }
}

private struct LibrarySearch: ViewModifier {
    @Binding var query: String
    let short: Bool

    func body(content: Content) -> some View {
        if short {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    TextField("library.search.prompt".localized, text: $query)
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button("library.search.clear".localized, systemImage: "xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(Brand.Colors.surface, in: Capsule())
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
                .background(Brand.Colors.paper)
            }
        } else {
            content.searchable(text: $query, prompt: "library.search.prompt".localized)
        }
    }
}

struct GameCard: View {
    @Environment(DownloadCenter.self) private var downloads
    @Environment(\.sceneGeometry) private var sceneGeometry
    let item: LibraryItem

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            ZStack(alignment: .topTrailing) {
                CoverArt(item: item)
                    .opacity(item.isCloudOnly ? 0.85 : 1)
                if item.isCloudOnly {
                    Text("CLOUD")
                        .font(Brand.badge)
                        .tracking(0.6)
                        .foregroundStyle(Brand.Colors.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Brand.Colors.surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).stroke(Brand.Colors.line, lineWidth: 1) }
                        .padding(7)
                        .accessibilityIdentifier("badge-cloud")
                }
            }
            if case .downloading(let progress) = downloads.state(for: item.id) {
                ProgressView(value: progress.fraction).tint(Brand.Colors.red)
            }
            Text(item.title).font(Brand.cardTitle(compact: compact)).foregroundStyle(Brand.Colors.ink).lineLimit(2)
            Text(item.console).font(Brand.cardSubtitle(compact: compact)).foregroundStyle(Brand.Colors.ink2).lineLimit(1)
            if !item.isCloudOnly {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(item.isLocalCopy ? "On this device" : "Downloaded")
                    .accessibilityIdentifier("badge-downloaded")
            }
        }
    }

    private var compact: Bool { sceneGeometry.capacity.isNarrow }
}
