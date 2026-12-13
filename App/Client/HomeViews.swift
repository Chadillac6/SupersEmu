import SupersEmuKit
import SwiftUI

enum GameGridLayout {
    static func columns(compact: Bool, regularSpacing: CGFloat = 16) -> [GridItem] {
        if compact {
            return [GridItem(.adaptive(minimum: 96, maximum: 130), spacing: 10, alignment: .top)]
        }
        return [GridItem(.adaptive(minimum: 170), spacing: regularSpacing, alignment: .top)]
    }

    static func columns(layout: DuoHomeLayout, compact: Bool, regularSpacing: CGFloat = 16) -> [GridItem] {
        if let fixed = layout.fixedColumnCount {
            return Array(repeating: GridItem(.flexible(), spacing: layout.gridSpacing, alignment: .top), count: fixed)
        }
        return columns(compact: compact, regularSpacing: regularSpacing)
    }

    static func rowSpacing(compact: Bool, regularSpacing: CGFloat = 20) -> CGFloat {
        compact ? 14 : regularSpacing
    }

    static func rowSpacing(layout: DuoHomeLayout, compact: Bool, regularSpacing: CGFloat = 20) -> CGFloat {
        layout.fixedColumnCount != nil ? layout.rowSpacing : rowSpacing(compact: compact, regularSpacing: regularSpacing)
    }
}

/// Logo wordmark, the console chips and the theme's brand stripe.
struct SystemSelectorBar: View {
    @Environment(\.sceneGeometry) private var sceneGeometry
    let theme: SystemTheme
    let systems: [SystemID]
    @Binding var selection: SystemID?
    let statusLine: String
    var horizontalPadding: CGFloat = 20

    var body: some View {
        let short = sceneGeometry.capacity.isShort
        VStack(alignment: .leading, spacing: short ? 6 : 12) {
            if !short, let system = theme.system {
                HStack(spacing: 10) {
                    ThemeLogo(theme: theme, height: 34)
                        .accessibilityIdentifier("home-console-logo")
                    if system.isBeta() {
                        BetaBadge().accessibilityIdentifier("home-console-beta")
                    }
                }
                .padding(.horizontal, horizontalPadding)
            }
            Text(statusLine)
                .font(Brand.eyebrow)
                .tracking(0.8)
                .foregroundStyle(Brand.Colors.ink3)
                .padding(.horizontal, horizontalPadding)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(SystemTheme.all)
                    ForEach(systems, id: \.self) { chip(SystemTheme.theme(for: $0)) }
                }
                .padding(.horizontal, horizontalPadding)
            }
            HStack(spacing: 0) {
                ForEach(theme.stripe.indices, id: \.self) { theme.stripe[$0] }
            }
            .frame(height: 3)
            .clipShape(Capsule())
            .padding(.horizontal, horizontalPadding)
        }
    }

    private func chip(_ chip: SystemTheme) -> some View {
        let isSelected = chip.system == selection
        // Plate-style logos are dark artwork, so their chip is the white plate in both appearances.
        let fill = chip.logoStyle == .plate ? Color.white : Brand.Colors.surface
        return Button { selection = chip.system } label: {
            chipLabel(chip)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background { Capsule().fill(fill) }
                .overlay {
                    Capsule().strokeBorder(isSelected ? Brand.Colors.red : Brand.Colors.line, lineWidth: isSelected ? 2 : 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(chip.system.map { $0.isBeta() ? "\($0.displayName), Beta" : $0.displayName } ?? chip.chip)
        .accessibilityIdentifier("system-chip-\(chip.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private func chipLabel(_ chip: SystemTheme) -> some View {
        if chip.system?.isBeta() == true {
            HStack(spacing: 6) {
                chipArtwork(chip)
                BetaBadge(compact: true)
            }
        } else {
            chipArtwork(chip)
        }
    }

    @ViewBuilder private func chipArtwork(_ chip: SystemTheme) -> some View {
        if let logo = chip.logo {
            switch chip.logoStyle {
            case .light:
                Image(logo).renderingMode(.template).resizable().scaledToFit().foregroundStyle(Brand.Colors.ink)
                    .frame(height: 22)
            case .original, .plate:
                Image(logo).resizable().scaledToFit()
                    .frame(height: 22)
            }
        } else {
            Text(chip.chip)
                .font(.subheadline.bold())
                .foregroundStyle(Brand.Colors.ink)
                .frame(minHeight: 22)
        }
    }
}

/// Unfolded Duo top section: full-bleed featured game alongside a compact recent/quick-launch panel.
struct HomeFeatureRow: View {
    @Environment(ServerSession.self) private var server
    @Environment(\.sceneGeometry) private var sceneGeometry
    let featured: LibraryItem
    let theme: SystemTheme
    let primaryTitle: String
    let primaryLaunchesGame: Bool
    let primary: () -> Void
    let details: () -> Void
    let recentTitle: String
    let recentItems: [LibraryItem]
    let selectRecent: (LibraryItem) -> Void
    let layout: DuoHomeLayout
    @State private var screenshot: Image?

    var body: some View {
        let totalWidth = max(0, sceneGeometry.usableBounds.width - layout.contentPadding * 2)
        let gap: CGFloat = 14
        let hasSidePanel = !recentItems.isEmpty
        let heroWidth = hasSidePanel && totalWidth > 0
            ? max(280, (totalWidth - gap) * layout.heroWidthFraction)
            : nil

        HStack(alignment: .top, spacing: gap) {
            immersiveHero
                .frame(width: heroWidth, height: layout.heroHeight)
                .frame(maxWidth: heroWidth == nil ? .infinity : nil)
            if hasSidePanel {
                recentPanel
                    .frame(maxWidth: .infinity, minHeight: layout.heroHeight, maxHeight: layout.heroHeight,
                           alignment: .topLeading)
            }
        }
        .padding(.horizontal, layout.contentPadding)
        .task(id: "\(featured.id)|\(ArtworkCache.taskID(featured.heroPath, server))") {
            screenshot = nil
            if let path = featured.heroPath {
                await ArtworkCache.load(path, key: ArtworkCache.key(featured.id, path), server: server) {
                    screenshot = $0
                }
            }
            if screenshot == nil,
               let url = SaveSlotStore(directory: AppPaths.stateDirectory(for: featured.id)).latestScreenshotURL(),
               let data = try? Data(contentsOf: url),
               let image = ArtworkCache.image(from: data) {
                screenshot = image
            }
        }
    }

    private var immersiveHero: some View {
        ZStack(alignment: .bottomLeading) {
            Rectangle()
                .fill(Color.black)
                .overlay {
                    if let screenshot {
                        screenshot.resizable().scaledToFill()
                    } else {
                        WideArt(item: featured, preferCover: true)
                    }
                }
                .clipped()
                .allowsHitTesting(false)

            LinearGradient(
                colors: [Color.black.opacity(0.84), Color.black.opacity(0.42), Color.black.opacity(0.12)],
                startPoint: .leading, endPoint: .trailing
            )
            .allowsHitTesting(false)

            LinearGradient(
                colors: [Color.black.opacity(0.70), .clear],
                startPoint: .bottom, endPoint: .center
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 6) {
                Text(featured.lastPlayed != nil ? "CONTINUE PLAYING" : "FEATURED")
                    .font(Brand.eyebrow)
                    .tracking(0.9)
                    .foregroundStyle(.white.opacity(0.78))
                Spacer(minLength: 4)
                Text(featured.title)
                    .font(Brand.heroTitle(compact: layout.heroHeight < 210))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(heroSubtitle)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                HStack(spacing: 10) {
                    Button(action: primary) {
                        Label(primaryTitle, systemImage: "play.fill")
                            .lineLimit(1)
                    }
                    .buttonStyle(BrandPrimaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("hero-primary")

                    Button(action: details) {
                        Label("Details", systemImage: "info.circle")
                            .font(.system(.body, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 16)
                            .background(.white.opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: Brand.Radii.button))
                            .overlay {
                                RoundedRectangle(cornerRadius: Brand.Radii.button)
                                    .stroke(.white.opacity(0.28), lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: Brand.Radii.button))
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("hero-details")
                }
                .padding(.top, 6)
            }
            .padding(layout.heroHeight < 210 ? 16 : 20)
        }
        .clipShape(RoundedRectangle(cornerRadius: Brand.Radii.card))
        .overlay {
            RoundedRectangle(cornerRadius: Brand.Radii.card)
                .stroke(Brand.Colors.line, lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: Brand.Radii.card))
        .onTapGesture { details() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-hero")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens game details")
        .accessibilityAction { details() }
    }

    private var recentPanel: some View {
        let compactRows = layout.heroHeight < 210
        let maxItems = 3
        let visible = Array(recentItems.prefix(maxItems))
        return VStack(alignment: .leading, spacing: compactRows ? 6 : 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(recentTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.Colors.ink)
                    .accessibilityIdentifier("shelf-continue")
                Spacer()
                Text("\(recentItems.count)")
                    .font(Brand.eyebrow)
                    .tracking(0.8)
                    .foregroundStyle(Brand.Colors.ink3)
            }
            VStack(spacing: compactRows ? 4 : 8) {
                ForEach(visible) { item in
                    Button { selectRecent(item) } label: {
                        HStack(spacing: 10) {
                            CoverArt(item: item)
                                .frame(width: compactRows ? 32 : 40, height: compactRows ? 36 : 46)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(compactRows ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                                    .foregroundStyle(Brand.Colors.ink)
                                    .lineLimit(1)
                                Text(recentSubtitle(for: item))
                                    .font(.caption2)
                                    .foregroundStyle(Brand.Colors.ink2)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Brand.Colors.ink3)
                        }
                        .padding(.vertical, compactRows ? 2 : 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("game-card")
                    .accessibilityLabel(item.title)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(compactRows ? 12 : 16)
        .background(Brand.Colors.surface, in: RoundedRectangle(cornerRadius: Brand.Radii.card))
        .overlay {
            RoundedRectangle(cornerRadius: Brand.Radii.card)
                .stroke(Brand.Colors.line, lineWidth: 1)
        }
    }

    private var heroSubtitle: String {
        var parts = [featured.console]
        if let year = featured.year { parts.append(String(year)) }
        if let lastPlayed = featured.lastPlayed {
            parts.append("Played \(lastPlayed.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: " · ")
    }

    private func recentSubtitle(for item: LibraryItem) -> String {
        if let lastPlayed = item.lastPlayed {
            return "\(item.console) · \(lastPlayed.formatted(.relative(presentation: .named)))"
        }
        return item.console
    }
}

/// The featured game: screenshot art and an overlapping cover above the title, status and primary actions.
struct HomeHero: View {
    @Environment(ServerSession.self) private var server
    @Environment(\.sceneGeometry) private var sceneGeometry
    #if os(iOS)
    @Environment(ScenePostureSource.self) private var postureSource
    #endif
    let item: LibraryItem
    let theme: SystemTheme
    let primaryTitle: String
    let primaryLaunchesGame: Bool
    let primary: () -> Void
    let details: () -> Void
    @State private var screenshot: Image?
    @State private var cover: Image?

    var body: some View {
        let layout = sideBySide
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        layout {
            artwork
                .frame(width: sideBySide ? min(sceneGeometry.usableBounds.width * 0.3, 280) : nil)
            if screenshot != nil && !short {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                        .padding(.leading, hasScreenshotBadge ? badgeLeading + badgeWidth + 14 : bodyPadding)
                        .padding(.trailing, bodyPadding)
                        .frame(maxWidth: .infinity, minHeight: hasScreenshotBadge ? titleBlockHeight : nil,
                               alignment: .topLeading)
                    actionRow
                        .padding(.horizontal, bodyPadding)
                        .padding(.top, 12)
                        .padding(.bottom, bodyPadding)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    titleBlock
                    actionRow
                }
                .padding(bodyPadding)
            }
        }
        .background(Brand.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: Brand.Radii.card))
        .overlay {
            RoundedRectangle(cornerRadius: Brand.Radii.card)
                .stroke(Brand.Colors.line, lineWidth: 1)
        }
        .overlay(alignment: .topLeading) {
            if !short, screenshot != nil, let cover {
                cover
                    .resizable()
                    .scaledToFill()
                    .frame(width: badgeWidth, height: badgeHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(.white, lineWidth: 2)
                    }
                    .shadow(color: .black.opacity(0.35), radius: 9, y: 6)
                    .padding(.leading, 14)
                    .offset(y: height - badgeHeight + badgeOverlap)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Brand.Radii.card))
        .onTapGesture { details() }
        .padding(.leading, 20)
        .padding(.trailing, 20)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home-hero")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens game details")
        .accessibilityAction { details() }
        .task(id: artworkTaskID) {
            screenshot = nil
            cover = nil
            if let path = item.heroPath {
                await ArtworkCache.load(path, key: ArtworkCache.key(item.id, path), server: server) {
                    screenshot = $0
                }
            }
            if screenshot == nil,
               let url = SaveSlotStore(directory: AppPaths.stateDirectory(for: item.id)).latestScreenshotURL(),
               let data = try? Data(contentsOf: url),
               let image = ArtworkCache.image(from: data) {
                screenshot = image
            }
            if screenshot != nil {
                await ArtworkCache.load(item.coverPath, key: item.id, server: server) {
                    cover = $0
                }
            }
        }
    }

    private var artwork: some View {
        Rectangle()
            .fill(.clear)
            .frame(height: height)
            .overlay {
                if let screenshot {
                    screenshot.resizable().scaledToFill()
                } else {
                    WideArt(item: item, preferCover: true)
                }
            }
            .clipped()
            .allowsHitTesting(false)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title)
                .font(Brand.heroTitle(compact: compact))
                .foregroundStyle(Brand.Colors.ink)
                .lineLimit(2)
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(Brand.Colors.ink2)
        }
    }

    private var actionRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { actionButtons(stacked: false) }
            VStack(spacing: 8) { actionButtons(stacked: true) }
        }
    }

    @ViewBuilder private func actionButtons(stacked: Bool) -> some View {
        if showsUnfoldCue {
            Label("Unfold to play", systemImage: "rectangle.expand.vertical")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Brand.Colors.ink2)
                .fixedSize(horizontal: !stacked, vertical: true)
                .accessibilityIdentifier("hero-unfold-to-play")
        } else {
            Button(action: primary) {
                Label(primaryTitle, systemImage: "play.fill")
                    .frame(minWidth: compact || short || stacked ? nil : 140, maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(BrandPrimaryButtonStyle())
            .controlSize(compact ? .regular : .large)
            .fixedSize(horizontal: !stacked && !compact && !short, vertical: false)
            .accessibilityIdentifier("hero-primary")
        }
        Button(action: details) {
            Label("Details", systemImage: "info.circle")
                .frame(minWidth: compact || short || stacked ? nil : 140, maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(BrandSecondaryButtonStyle())
        .controlSize(compact ? .regular : .large)
        .fixedSize(horizontal: !stacked && !compact && !short, vertical: false)
        .accessibilityIdentifier("hero-details")
    }

    private var showsUnfoldCue: Bool {
        #if os(iOS)
        primaryLaunchesGame && !postureSource.posture.allowsGameLaunch
        #else
        false
        #endif
    }

    private var artworkTaskID: String {
        "\(item.id)|\(ArtworkCache.taskID(item.heroPath, server))|\(item.coverPath ?? "")"
    }

    private var bodyPadding: CGFloat { compact ? 16 : 22 }
    private var badgeWidth: CGFloat { compact ? 74 : 96 }
    private var badgeHeight: CGFloat { badgeWidth * 4 / 3 }
    private var badgeOverlap: CGFloat { compact ? 34 : 44 }
    private var badgeLeading: CGFloat { 14 }
    private var titleBlockHeight: CGFloat { badgeOverlap + 24 }
    private var hasScreenshotBadge: Bool { screenshot != nil && cover != nil }

    private var height: CGFloat {
        short ? 128 : compact ? 208 : 300
    }

    private var compact: Bool { sceneGeometry.capacity.isNarrow }
    private var short: Bool { sceneGeometry.capacity.isShort }
    private var sideBySide: Bool { short && !compact }

    private var subtitle: String {
        var parts = [item.console]
        if let year = item.year { parts.append(String(year)) }
        if let lastPlayed = item.lastPlayed { parts.append("Played \(lastPlayed.formatted(.relative(presentation: .named)))") }
        return parts.joined(separator: " · ")
    }
}

/// Recently played games as wide cards with a last-played label.
struct CurrentlyPlayingRow: View {
    @Environment(\.sceneGeometry) private var sceneGeometry
    let items: [LibraryItem]
    let select: (LibraryItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            shelfHeader(title: "Now Playing", count: items.count, id: "shelf-continue")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(items) { item in
                        Button { select(item) } label: { card(item) }
                            .buttonStyle(.plain)
                            .frame(width: compact ? 190 : 250)
                            .accessibilityIdentifier("game-card")
                            .accessibilityLabel(item.title)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func shelfHeader(title: String, count: Int, id: String) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(title).font(Brand.sectionTitle).foregroundStyle(Brand.Colors.ink).accessibilityIdentifier(id)
                Spacer()
                Text("\(count)").font(Brand.eyebrow).tracking(0.8).foregroundStyle(Brand.Colors.ink3)
            }
            Rectangle().fill(Brand.Colors.line).frame(height: 1)
        }
        .padding(.horizontal, 20)
    }

    private var compact: Bool { sceneGeometry.capacity.isNarrow || sceneGeometry.capacity.isShort }

    private func card(_ item: LibraryItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WideArt(item: item)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(item.title).font(Brand.cardTitle(compact: false)).foregroundStyle(Brand.Colors.ink).lineLimit(1)
            if let lastPlayed = item.lastPlayed {
                Text("\(item.console) · \(lastPlayed.formatted(.relative(presentation: .named)))")
                    .font(Brand.cardSubtitle(compact: false)).foregroundStyle(Brand.Colors.ink2).lineLimit(1)
            }
        }
    }
}

/// A sorted cover grid.
struct GameGridSection: View {
    @Environment(DownloadCenter.self) private var downloads
    @Environment(\.sceneGeometry) private var sceneGeometry
    let title: String
    let identifier: String
    let games: [LibraryItem]
    let select: (LibraryItem) -> Void
    var layout: DuoHomeLayout?

    var body: some View {
        let padding = layout?.contentPadding ?? 20
        let columns = layout.map { GameGridLayout.columns(layout: $0, compact: compact) }
            ?? GameGridLayout.columns(compact: compact)
        let spacing = layout.map { GameGridLayout.rowSpacing(layout: $0, compact: compact) }
            ?? GameGridLayout.rowSpacing(compact: compact)
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 10) {
                HStack {
                    Text(title)
                        .font(Brand.sectionTitle)
                        .foregroundStyle(Brand.Colors.ink)
                        .accessibilityIdentifier(identifier)
                    Spacer()
                    Text("\(games.count)")
                        .font(Brand.eyebrow)
                        .tracking(0.8)
                        .foregroundStyle(Brand.Colors.ink3)
                }
                Rectangle().fill(Brand.Colors.line).frame(height: 1)
            }
            .padding(.horizontal, padding)
            LazyVGrid(columns: columns, spacing: spacing) {
                ForEach(games) { item in
                    Button { select(item) } label: { GameCard(item: item, state: downloads.states[item.id]) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("game-card")
                        .accessibilityLabel(item.title)
                        .id(item.id)
                }
            }
            .padding(.horizontal, padding)
        }
    }

    private var compact: Bool { sceneGeometry.capacity.isNarrow }
}

/// Wraps tags onto as many lines as needed.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.indices + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
