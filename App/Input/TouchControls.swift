#if os(iOS)
import Observation
import SwiftUI
import UIKit
import SupersEmuKit

@MainActor
@Observable
private final class TouchPadModel {
    var pressed: Set<String> = []
    var stick = SIMD2<Float>.zero
}

@MainActor
struct TouchControls: View {
    let input: GameInput
    let preferences: TouchControllerPreferences
    let band: TouchControlSizing.UnfoldedBand?
    let touchReset: Int
    private let portrait: TouchControlSizing.Portrait
    private let landscapeScale: CGFloat
    @Environment(\.sceneGeometry) private var sceneGeometry
    @State private var model = TouchPadModel()
    @State private var frames: [String: CGRect] = [:]

    private static let coordinateSpace = "touch-controls"
    private var buttonSize: TouchButtonSize { preferences.size }
    private var reach: TouchButtonReach { preferences.reach }
    private var theme: TouchControllerTheme { preferences.theme.resolved(for: input.layout.system) }
    private var isCompactPortrait: Bool {
        sceneGeometry.usesPortraitTouchControls
    }

    init(input: GameInput, availableWidth: CGFloat, preferences: TouchControllerPreferences,
         band: TouchControlSizing.UnfoldedBand? = nil, touchReset: Int) {
        self.input = input
        self.preferences = preferences
        self.band = band
        self.touchReset = touchReset
        portrait = TouchControlSizing.portrait(availableWidth: availableWidth, system: input.layout.system,
                                             preferences: preferences)
        landscapeScale = TouchControlSizing.landscapeScale(availableWidth: availableWidth, system: input.layout.system,
                                                           buttonSize: preferences.size)
    }

    var body: some View {
        TouchReachLayout(reach: reach, limit: isCompactPortrait ? 24 : 64,
                         bandInset: band?.reachInset ?? (isCompactPortrait ? portrait.reachInset : nil)) {
            if let band {
                if band.scale > 0 {
                    unfoldedLayout(band)
                        .padding(.horizontal, TouchControlSizing.UnfoldedBand.horizontalInset)
                        .padding(.vertical, TouchControlSizing.UnfoldedBand.verticalInset)
                }
            } else if isCompactPortrait {
                if portrait.scale > 0 {
                    portraitLayout(scale: portrait.scale)
                        .padding(.horizontal, TouchControlSizing.Portrait.horizontalInset)
                        .padding(.vertical, 8)
                }
            } else if landscapeScale > 0 {
                landscapeLayout
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(preferences.opacity)
        .coordinateSpace(name: Self.coordinateSpace)
        .overlay {
            GeometryReader { geometry in
                TouchPadSurface(input: input, model: model, zones: touchZones, frame: geometry.frame(in: .global),
                                touchReset: touchReset, haptics: preferences.haptics)
            }
        }
        .onPreferenceChange(TouchZoneFramesKey.self) { frames = $0 }
    }

    private func unfoldedLayout(_ band: TouchControlSizing.UnfoldedBand) -> some View {
        return HStack(spacing: 0) {
            ForEach(band.groups.indices, id: \.self) { index in
                if index > 0 { Spacer(minLength: band.groupGap * band.scale) }
                let layout = band.arrangesGroupsHorizontally
                    ? AnyLayout(HStackLayout(spacing: band.gap * band.scale))
                    : AnyLayout(VStackLayout(spacing: band.gap * band.scale))
                layout {
                    ForEach(band.groups[index].indices, id: \.self) { cluster in
                        unfoldedCluster(band.groups[index][cluster], band: band)
                    }
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func unfoldedCluster(_ cluster: UnfoldedTouchCluster, band: TouchControlSizing.UnfoldedBand) -> some View {
        let scale = band.scale
        let size = TouchControlSizing.unfoldedControlSize(in: cluster, faceMultiplier: band.faceMultiplier,
                                                        preferences: preferences)
        let gap = band.gap * scale
        switch cluster {
        case .dpad:
            portraitDpad(scale: size.width * scale / TouchControlSizing.Portrait.dpadDiameter)
        case .stick:
            analogStick(radius: size.width * scale / 2, containsThumb: true)
        default:
            let rows = cluster.rows
            VStack(spacing: gap) {
                ForEach(rows.indices, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(rows[row], id: \.self) { id in
                            let label = Self.unfoldedSymbols[id]
                            if case .pills = cluster {
                                pill(id, label: label, width: size.width * scale, height: size.height * scale)
                            } else {
                                pad(id, label: label, size: size.width * scale)
                            }
                        }
                    }
                }
            }
        }
    }

    private static let unfoldedSymbols = [
        "Triangle": "△", "Square": "□", "Circle": "○", "Cross": "✕",
        "C-Up": "▲", "C-Left": "◀", "C-Right": "▶", "C-Down": "▼",
        "L Trigger": "L", "R Trigger": "R",
    ]

    private var touchZones: [TouchZone] {
        frames.compactMap { entry in
            let (id, frame) = entry
            guard !["Up", "Down", "Left", "Right"].contains(id) else { return nil }
            let kind: TouchZone.Kind
            switch id {
            case "DPad": kind = .dpad
            case "Stick": kind = .stick
            default: kind = .button
            }
            return TouchZone(id: id, frame: frame, kind: kind,
                             deadzone: kind == .dpad ? preferences.deadzone : 0.18,
                             dpadStyle: kind == .dpad ? preferences.dpadStyle : .buttons)
        }
    }

    @ViewBuilder
    private var landscapeLayout: some View {
        switch input.layout.system.controlFamily {
        case .n64: legacyN64
        case .sega: legacyGenesis
        case .psx, .ps2: legacyPSX
        case .dreamcast: legacyDreamcast
        case .handheld: legacyHandheld
        case .snes: legacySNES
        }
    }

    @ViewBuilder
    private func portraitLayout(scale: CGFloat) -> some View {
        switch input.layout.system.controlFamily {
        case .n64: n64Portrait(scale: scale)
        case .sega: genesisPortrait(scale: scale)
        case .psx, .ps2: psxPortrait(scale: scale)
        case .dreamcast: dreamcastPortrait(scale: scale)
        case .handheld: handheldPortrait(scale: scale)
        case .snes: snesPortrait(scale: scale)
        }
    }

    private var legacySNES: some View {
        HStack(alignment: .center, spacing: 0) {
            legacyDpad()
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                HStack(spacing: 6) { pill("L"); pill("R") }
                HStack(spacing: 6) { pill("Select"); pill("Start") }
            }
            Spacer(minLength: 0)
            legacyDiamond(top: "X", left: "Y", right: "A", bottom: "B")
        }
    }

    private var legacyHandheld: some View {
        HStack(alignment: .center, spacing: 0) {
            legacyDpad()
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                if input.layout.system == .gba { HStack(spacing: 6) { pill("L"); pill("R") } }
                HStack(spacing: 6) { pill("Select"); pill("Start") }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { faceButton("B").offset(y: 12); faceButton("A").offset(y: -12) }
        }
    }

    private var legacyGenesis: some View {
        HStack(alignment: .center, spacing: 0) {
            legacyDpad()
            Spacer(minLength: 0)
            HStack(spacing: 6) { pill("Mode"); pill("Start") }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                HStack(spacing: 4) { faceButton("X", size: 34); faceButton("Y", size: 34); faceButton("Z", size: 34) }
                HStack(spacing: 4) { faceButton("A", size: 38); faceButton("B", size: 38); faceButton("C", size: 38) }
            }
            .frame(width: (3 * 38 * buttonSize.multiplier + 8) * landscapeScale)
        }
    }

    private var legacyPSX: some View {
        HStack(alignment: .center, spacing: 0) {
            legacyDpad()
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                HStack(spacing: 6) { pill("L1"); pill("R1") }
                HStack(spacing: 6) { pill("L2"); pill("R2") }
                HStack(spacing: 6) { pill("Select"); pill("Start") }
            }
            Spacer(minLength: 0)
            legacyDiamond(top: "Triangle", left: "Square", right: "Circle", bottom: "Cross",
                          labels: ["Triangle": "△", "Square": "□", "Circle": "○", "Cross": "✕"])
        }
    }

    private var legacyDreamcast: some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(spacing: 10) {
                analogStick(radius: 42 * landscapeScale)
                legacyDpad(size: 30)
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                HStack(spacing: 6) { pill("L Trigger", label: "L"); pill("R Trigger", label: "R") }
                pill("Start")
            }
            Spacer(minLength: 0)
            legacyDiamond(top: "Y", left: "X", right: "B", bottom: "A")
        }
    }

    private var legacyN64: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(spacing: 8) {
                pill("Z")
                analogStick(radius: 46 * landscapeScale)
            }
            .frame(width: 118 * landscapeScale)
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                HStack(spacing: 6) { pill("L"); pill("R") }
                pill("Start")
                legacyDpad(size: 26)
            }
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                cButtonCross(size: 30 * landscapeScale, scale: landscapeScale)
                HStack(spacing: 10) { faceButton("B").offset(y: -8); faceButton("A").offset(y: 8) }
            }
            .frame(minWidth: 118 * landscapeScale)
        }
    }

    private func snesPortrait(scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            portraitDpad(scale: portrait.directionScale)
            Spacer(minLength: portrait.groupGap * scale)
            VStack(spacing: 6 * portrait.spacingScale) {
                pill("L", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("R", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Select", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
            }
            Spacer(minLength: portrait.groupGap * scale)
            portraitDiamond(top: "X", left: "Y", right: "A", bottom: "B", scale: scale)
        }
    }

    private func handheldPortrait(scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            portraitDpad(scale: portrait.directionScale)
            Spacer(minLength: portrait.groupGap * scale)
            VStack(spacing: 6 * portrait.spacingScale) {
                if input.layout.system == .gba {
                    pill("L", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                    pill("R", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                }
                pill("Select", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
            }
            Spacer(minLength: portrait.groupGap * scale)
            HStack(spacing: 8 * portrait.spacingScale) {
                faceButton("B", size: 62 * scale).offset(y: 12 * scale)
                faceButton("A", size: 62 * scale).offset(y: -12 * scale)
            }
        }
    }

    private func psxPortrait(scale: CGFloat) -> some View {
        HStack(spacing: 0) {
            portraitDpad(scale: portrait.directionScale)
            Spacer(minLength: portrait.groupGap * scale)
            VStack(spacing: 6 * portrait.spacingScale) {
                pill("L1", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("R1", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("L2", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("R2", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Select", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
            }
            Spacer(minLength: portrait.groupGap * scale)
            portraitDiamond(top: "Triangle", left: "Square", right: "Circle", bottom: "Cross",
                            labels: ["Triangle": "△", "Square": "□", "Circle": "○", "Cross": "✕"], scale: scale)
        }
    }

    private func dreamcastPortrait(scale: CGFloat) -> some View {
        let faceButtonsWidth = 2 * portrait.faceButtonSize + 10 * portrait.spacingScale
        return VStack(spacing: 6 * portrait.spacingScale) {
            HStack(spacing: 0) {
                analogStick(radius: 60 * portrait.directionScale)
                Spacer(minLength: portrait.groupGap * scale)
                VStack(spacing: 6 * portrait.spacingScale) {
                    pill("L Trigger", label: "L", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                    pill("R Trigger", label: "R", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                }
                Spacer(minLength: portrait.groupGap * scale)
                portraitDiamond(top: "Y", left: "X", right: "B", bottom: "A", scale: scale)
            }
            HStack(spacing: 0) {
                portraitDpad(scale: portrait.directionScale)
                Spacer(minLength: portrait.groupGap * scale)
                pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                Spacer(minLength: portrait.groupGap * scale)
                Color.clear.frame(width: faceButtonsWidth, height: 1)
            }
        }
    }

    private func genesisPortrait(scale: CGFloat) -> some View {
        VStack(spacing: 6 * portrait.spacingScale) {
            HStack(spacing: 0) {
                portraitDpad(scale: portrait.directionScale)
                Spacer(minLength: portrait.groupGap * scale)
                VStack(spacing: 4 * portrait.spacingScale) {
                    HStack(spacing: 4 * portrait.spacingScale) {
                        faceButton("X", size: 62 * scale); faceButton("Y", size: 62 * scale); faceButton("Z", size: 62 * scale)
                    }
                    HStack(spacing: 4 * portrait.spacingScale) {
                        faceButton("A", size: 62 * scale); faceButton("B", size: 62 * scale); faceButton("C", size: 62 * scale)
                    }
                }
            }
            HStack(spacing: 8 * portrait.spacingScale) {
                pill("Mode", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
            }
        }
    }

    private func n64Portrait(scale: CGFloat) -> some View {
        VStack(spacing: 6 * portrait.spacingScale) {
            HStack(spacing: 0) {
                portraitDpad(scale: portrait.directionScale)
                Spacer(minLength: 0)
                VStack(spacing: 6 * portrait.spacingScale) {
                    pill("L", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                    pill("R", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                    pill("Start", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                }
                Spacer(minLength: portrait.groupGap * scale)
                cButtonCross(size: 52 * scale * portrait.cButtonMultiplier, scale: portrait.spacingScale)
            }
            HStack(spacing: 0) {
                VStack(spacing: 6 * portrait.spacingScale) {
                    pill("Z", width: 64 * portrait.utilityScale, height: 32 * portrait.utilityScale)
                    analogStick(radius: 60 * portrait.directionScale)
                }
                Spacer(minLength: portrait.groupGap * scale)
                HStack(spacing: 10 * portrait.spacingScale) {
                    faceButton("B", size: 62 * scale).offset(y: -8 * scale)
                    faceButton("A", size: 62 * scale).offset(y: 8 * scale)
                }
            }
        }
    }

    @ViewBuilder
    private func portraitDpad(scale: CGFloat) -> some View {
        let diameter = TouchControlSizing.Portrait.dpadDiameter * scale
        let button = 56 * scale
        if preferences.dpadStyle == .cross {
            crossDpad(width: diameter, height: diameter)
        } else {
            ZStack {
                Circle().fill(.white.opacity(0.08)).frame(width: diameter, height: diameter)
                pad("Up", label: "▲", size: button).position(x: diameter / 2, y: button / 2 + 2 * scale)
                pad("Down", label: "▼", size: button).position(x: diameter / 2, y: diameter - button / 2 - 2 * scale)
                pad("Left", label: "◀", size: button).position(x: button / 2 + 2 * scale, y: diameter / 2)
                pad("Right", label: "▶", size: button).position(x: diameter - button / 2 - 2 * scale, y: diameter / 2)
            }
            .frame(width: diameter, height: diameter)
            .background(zoneFrame("DPad"))
        }
    }

    @ViewBuilder
    private func legacyDpad(size: CGFloat = 44) -> some View {
        let size = size * landscapeScale
        if preferences.dpadStyle == .cross {
            crossDpad(width: size * 2.68, height: size * 3 + 4)
        } else {
            VStack(spacing: 2) {
                pad("Up", label: "▲", size: size)
                HStack(spacing: size * 0.68) { pad("Left", label: "◀", size: size); pad("Right", label: "▶", size: size) }
                pad("Down", label: "▼", size: size)
            }
            .background(zoneFrame("DPad"))
        }
    }

    private func crossDpad(width: CGFloat, height: CGFloat) -> some View {
        let side = min(width, height) / 3
        return VStack(spacing: 0) {
            crossArm("Up", label: "▲", size: side)
            HStack(spacing: 0) {
                crossArm("Left", label: "◀", size: side)
                buttonFill("DPad").frame(width: side, height: side)
                crossArm("Right", label: "▶", size: side)
            }
            crossArm("Down", label: "▼", size: side)
        }
        .background(zoneFrame("DPad"))
        .frame(width: width, height: height)
    }

    private func crossArm(_ id: String, label: String, size: CGFloat) -> some View {
        Rectangle().fill(buttonFill(id))
            .frame(width: size, height: size)
            .overlay(Rectangle().strokeBorder(buttonOutline(id), lineWidth: 2).opacity(isHighlighted(id) ? 1 : 0))
            .overlay(Text(label).font(.caption.bold()).foregroundStyle(buttonInk(id)))
            .accessibilityIdentifier("pad-\(id)")
    }

    private func legacyDiamond(top: String, left: String, right: String, bottom: String,
                               labels: [String: String] = [:]) -> some View {
        VStack(spacing: 2) {
            faceButton(top, label: labels[top] ?? top)
            HStack(spacing: 30) { faceButton(left, label: labels[left] ?? left); faceButton(right, label: labels[right] ?? right) }
            faceButton(bottom, label: labels[bottom] ?? bottom)
        }
    }

    private func portraitDiamond(top: String, left: String, right: String, bottom: String,
                                 labels: [String: String] = [:], scale: CGFloat) -> some View {
        VStack(spacing: 2 * portrait.spacingScale) {
            faceButton(top, label: labels[top] ?? top, size: 62 * scale)
            HStack(spacing: 10 * portrait.spacingScale) {
                faceButton(left, label: labels[left] ?? left, size: 62 * scale)
                faceButton(right, label: labels[right] ?? right, size: 62 * scale)
            }
            faceButton(bottom, label: labels[bottom] ?? bottom, size: 62 * scale)
        }
    }

    private func cButtonCross(size: CGFloat, scale: CGFloat) -> some View {
        VStack(spacing: 2 * scale) {
            pad("C-Up", label: "▲", size: size)
            HStack(spacing: 12 * scale) {
                pad("C-Left", label: "◀", size: size)
                pad("C-Right", label: "▶", size: size)
            }
            pad("C-Down", label: "▼", size: size)
        }
    }

    private func faceButton(_ control: String, label: String? = nil, size: CGFloat = 44) -> some View {
        pad(control, label: label, size: size * (isCompactPortrait
            ? portrait.faceMultiplier : buttonSize.multiplier * landscapeScale))
    }

    private func isHighlighted(_ id: String) -> Bool {
        preferences.highlightsPresses && model.pressed.contains(id)
    }

    private func buttonFill(_ id: String, baseOpacity: Double = 0.18) -> Color {
        guard let value = theme.color(for: id) else { return .white.opacity(isHighlighted(id) ? 0.45 : baseOpacity) }
        return Color(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                     blue: Double(value & 255) / 255)
    }

    private func buttonInk(_ id: String) -> Color {
        guard let value = theme.color(for: id) else { return .primary }
        let brightness = Double(value >> 16) * 0.299 + Double((value >> 8) & 255) * 0.587 + Double(value & 255) * 0.114
        return brightness > 145 ? .black : .white
    }

    private func buttonOutline(_ id: String) -> Color {
        guard theme.color(for: id) != nil else { return .clear }
        return isHighlighted(id) ? buttonInk(id).opacity(0.85) : .white.opacity(0.22)
    }

    private func pad(_ control: String, label: String? = nil, size: CGFloat = 44) -> some View {
        Circle()
            .fill(buttonFill(control))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(buttonOutline(control), lineWidth: isHighlighted(control) ? 3 : 1))
            .overlay(Text(label ?? control).font(size < 40 ? .subheadline.bold() : .headline)
                .foregroundStyle(buttonInk(control)))
            .background(zoneFrame(control))
            .accessibilityIdentifier("pad-\(control)")
    }

    private func pill(_ control: String, label: String? = nil, width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        Capsule()
            .fill(buttonFill(control))
            .frame(width: width ?? 50 * landscapeScale, height: height ?? 28 * landscapeScale)
            .overlay(Capsule().strokeBorder(buttonOutline(control), lineWidth: isHighlighted(control) ? 3 : 1))
            .overlay(Text(label ?? control).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(buttonInk(control)))
            .background(zoneFrame(control))
            .accessibilityIdentifier("pad-\(control)")
    }

    private func analogStick(radius: CGFloat, containsThumb: Bool = false) -> some View {
        let thumbRadius = radius * 0.36
        let travel = containsThumb ? radius - thumbRadius : radius
        return ZStack {
            Circle()
                .fill(.white.opacity(0.12))
                .frame(width: radius * 2, height: radius * 2)
            Circle()
                .fill(buttonFill("Stick", baseOpacity: 0.25))
                .frame(width: thumbRadius * 2, height: thumbRadius * 2)
                .overlay(Circle().strokeBorder(buttonOutline("Stick"), lineWidth: isHighlighted("Stick") ? 3 : 1))
                .offset(x: CGFloat(model.stick.x) * travel, y: -CGFloat(model.stick.y) * travel)
        }
        .frame(width: radius * 2, height: radius * 2)
        .background(zoneFrame("Stick"))
        .accessibilityIdentifier("pad-Stick")
    }

    private func zoneFrame(_ id: String) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(
                key: TouchZoneFramesKey.self,
                value: [id: geometry.frame(in: .named(Self.coordinateSpace))]
            )
        }
    }
}

private struct TouchReachLayout: Layout {
    let reach: TouchButtonReach
    let limit: CGFloat
    let bandInset: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let deck = subviews.first else { return .zero }
        let inset = horizontalInset(proposal: proposal, deck: deck)
        let size = deck.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 - 2 * inset },
                                                    height: proposal.height))
        return CGSize(width: size.width + 2 * inset, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let deck = subviews.first else { return }
        let inset = horizontalInset(proposal: proposal, deck: deck)
        deck.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                   proposal: ProposedViewSize(width: bounds.width - 2 * inset, height: proposal.height))
    }

    private func horizontalInset(proposal: ProposedViewSize, deck: LayoutSubview) -> CGFloat {
        guard (bandInset != nil || reach == .inward), let width = proposal.width, width.isFinite else { return 0 }
        let minimumWidth = deck.sizeThatFits(ProposedViewSize(width: 0, height: proposal.height)).width
        return min(bandInset ?? limit, max(0, (width - minimumWidth) / 2))
    }
}

private struct TouchZoneFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

@MainActor
private struct TouchPadSurface: UIViewRepresentable {
    let input: GameInput
    let model: TouchPadModel
    let zones: [TouchZone]
    let frame: CGRect
    let touchReset: Int
    let haptics: TouchHaptics

    func makeUIView(context: Context) -> TouchPadSurfaceView {
        let view = TouchPadSurfaceView()
        view.configure(input: input, model: model, zones: zones, frame: frame, touchReset: touchReset, haptics: haptics)
        return view
    }

    func updateUIView(_ view: TouchPadSurfaceView, context: Context) {
        view.configure(input: input, model: model, zones: zones, frame: frame, touchReset: touchReset, haptics: haptics)
    }

    static func dismantleUIView(_ view: TouchPadSurfaceView, coordinator: ()) {
        view.cancelTouches()
    }
}

@MainActor
private final class TouchPadSurfaceView: UIView {
    private var input: GameInput?
    private var model: TouchPadModel?
    private var contacts = TouchContacts<ObjectIdentifier>()
    private var surfaceFrame: CGRect?
    private var touchReset = 0
    private var feedback: UIImpactFeedbackGenerator?
    private var haptics: TouchHaptics?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(input: GameInput, model: TouchPadModel, zones: [TouchZone], frame: CGRect, touchReset: Int,
                   haptics: TouchHaptics) {
        if self.input !== input || surfaceFrame != frame || self.touchReset != touchReset { cancelTouches() }
        self.touchReset = touchReset
        self.input = input
        self.model = model
        if self.haptics != haptics {
            self.haptics = haptics
            feedback = switch haptics {
            case .off: nil
            case .light: UIImpactFeedbackGenerator(style: .light)
            case .medium: UIImpactFeedbackGenerator(style: .medium)
            case .strong: UIImpactFeedbackGenerator(style: .heavy)
            }
        }
        surfaceFrame = frame
        if contacts.updateZones(zones) { updateState() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            surfaceFrame = nil
            cancelTouches()
        }
    }

    func cancelTouches() {
        contacts.cancel()
        updateState()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        feedback?.prepare()
        for touch in touches {
            contacts.begin(ObjectIdentifier(touch), at: touch.location(in: self))
        }
        updateState()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            contacts.move(ObjectIdentifier(touch), to: touch.location(in: self))
        }
        updateState()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        remove(touches)
        updateState()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        remove(touches)
        updateState()
    }

    private func remove(_ touches: Set<UITouch>) {
        for touch in touches {
            contacts.end(ObjectIdentifier(touch))
        }
    }

    private func updateState() {
        guard let input, let model else { return }
        let (pressed, stick) = contacts.state
        let newlyPressed = pressed.subtracting(model.pressed)
        let padInputs = Set(pressed.compactMap { input.layout.control($0)?.defaultInput })
        let touchState = PadState(pressed: padInputs, leftStick: stick)
        if input.touchState != touchState { input.touchState = touchState }
        if model.pressed != pressed { model.pressed = pressed }
        if model.stick != stick { model.stick = stick }
        for _ in newlyPressed {
            feedback?.impactOccurred()
            feedback?.prepare()
        }
    }
}
#endif
