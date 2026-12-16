import Foundation
import SupersEmuKit

enum TouchButtonSize: String, CaseIterable {
    static let settingKey = "touchButtonSize"

    case small, medium, large

    var multiplier: CGFloat {
        switch self {
        case .small: 64.0 / 72.0
        case .medium: 1
        case .large: 80.0 / 72.0
        }
    }

    var deckGrowth: CGFloat {
        switch self {
        case .small: 1.06
        case .medium: 1.10
        case .large: 1.14
        }
    }
}

enum TouchButtonReach: String, CaseIterable {
    static let settingKey = "touchButtonReach"

    case natural, inward

    func groupGap(_ naturalGap: CGFloat) -> CGFloat {
        self == .inward ? naturalGap / 2 : naturalGap
    }

    func inset(availableWidth: CGFloat, minimumWidth: CGFloat, limit: CGFloat) -> CGFloat {
        self == .inward ? min(limit, max(0, (availableWidth - minimumWidth) / 2)) : 0
    }
}

enum TouchControlSizing {
    struct Portrait {
        let scale: CGFloat
        let faceMultiplier: CGFloat
        let groupGap: CGFloat
        static let horizontalInset: CGFloat = 4
    }

    private static let portraitGroupGap: CGFloat = 3

    struct UnfoldedBand {
        let scale: CGFloat
        let size: CGSize
        let groups: [[UnfoldedTouchCluster]]
        let arrangesGroupsHorizontally: Bool
        let faceMultiplier: CGFloat
        let groupGap: CGFloat
        let reachInset: CGFloat

        static let horizontalInset: CGFloat = 8
        static let verticalInset: CGFloat = 8
        static let gap: CGFloat = 3.5
        static let groupGap: CGFloat = 8
    }

    static func unfoldedBand(layout: ConsoleLayout, posture: ScenePosture, availableSize: CGSize,
                             buttonSize: TouchButtonSize = .medium, reach: TouchButtonReach = .natural) -> UnfoldedBand {
        let wide = posture == .unfoldedHorizontal
        let maximumHeight = min(wide ? 162 : 232, availableSize.height * (wide ? 0.40 : 0.32))
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: maximumHeight, maximumScale: wide ? 1.12 : 1.28, buttonSize: buttonSize, reach: reach)
    }

    /// Sizes touch controls to fit inside the lower deck of a half-folded iPhone Duo display.
    static func halfFoldedBand(layout: ConsoleLayout, availableSize: CGSize,
                               buttonSize: TouchButtonSize = .medium, reach: TouchButtonReach = .natural) -> UnfoldedBand {
        let wide = availableSize.width >= 700 && availableSize.height < 210
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: min(260, availableSize.height), maximumScale: 1.25, buttonSize: buttonSize, reach: reach)
    }

    private static func band(groups: [[UnfoldedTouchCluster]], wide: Bool, availableWidth: CGFloat,
                             maximumHeight: CGFloat, maximumScale: CGFloat, buttonSize: TouchButtonSize,
                             reach: TouchButtonReach) -> UnfoldedBand {
        let widthBudget = max(0, availableWidth - 2 * UnfoldedBand.horizontalInset)
        let heightBudget = max(0, maximumHeight - 2 * UnfoldedBand.verticalInset)
        let naturalGap = UnfoldedBand.groupGap
        let medium = bandContentSize(groups: groups, wide: wide, faceMultiplier: 1, groupGap: naturalGap)
        let scale = medium.width > 0 && medium.height > 0
            ? min(maximumScale * buttonSize.deckGrowth, widthBudget / medium.width, heightBudget / medium.height)
            : 0
        let faceMultiplier = fittedFaceMultiplier(buttonSize.multiplier) { multiplier in
            let content = bandContentSize(groups: groups, wide: wide, faceMultiplier: multiplier, groupGap: naturalGap)
            return content.width * scale <= widthBudget + 0.0001 && content.height * scale <= heightBudget + 0.0001
        }
        let groupGap = reach.groupGap(naturalGap)
        let content = bandContentSize(groups: groups, wide: wide, faceMultiplier: faceMultiplier, groupGap: groupGap)
        let size = scale > 0
            ? CGSize(width: content.width * scale + 2 * UnfoldedBand.horizontalInset,
                     height: content.height * scale + 2 * UnfoldedBand.verticalInset)
            : .zero
        let reachInset = scale > 0
            ? reach.inset(availableWidth: availableWidth, minimumWidth: size.width, limit: wide ? 64 : 32)
            : 0
        return UnfoldedBand(scale: scale, size: size, groups: groups, arrangesGroupsHorizontally: wide,
                            faceMultiplier: faceMultiplier, groupGap: groupGap, reachInset: reachInset)
    }

    private static func bandContentSize(groups: [[UnfoldedTouchCluster]], wide: Bool,
                                        faceMultiplier: CGFloat, groupGap: CGFloat) -> CGSize {
        let groupSizes = groups.map { group in
            let sizes = group.map { unfoldedClusterSize($0, faceMultiplier: faceMultiplier) }
            let gaps = CGFloat(sizes.count - 1) * UnfoldedBand.gap
            return wide
                ? CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(gaps) { $0 + $1.height })
        }
        let width = groupSizes.reduce(CGFloat(groupSizes.count - 1) * groupGap) { $0 + $1.width }
        return CGSize(width: width, height: groupSizes.map(\.height).max() ?? 0)
    }

    static func unfoldedControlSize(in cluster: UnfoldedTouchCluster, faceMultiplier: CGFloat = 1) -> CGSize {
        switch cluster {
        case .dpad: CGSize(width: 96, height: 96)
        case .stick: CGSize(width: 72, height: 72)
        case .cButtons: CGSize(width: 32, height: 32)
        case .pills: CGSize(width: 46, height: 27)
        case .buttons, .diamond: CGSize(width: 42 * faceMultiplier, height: 42 * faceMultiplier)
        }
    }

    private static func unfoldedClusterSize(_ cluster: UnfoldedTouchCluster, faceMultiplier: CGFloat) -> CGSize {
        let control = unfoldedControlSize(in: cluster, faceMultiplier: faceMultiplier)
        switch cluster {
        case .dpad, .stick: return control
        default:
            let rows = cluster.rows
            let columns = rows.map(\.count).max() ?? 0
            return CGSize(width: CGFloat(columns) * control.width + CGFloat(columns - 1) * UnfoldedBand.gap,
                          height: CGFloat(rows.count) * control.height + CGFloat(rows.count - 1) * UnfoldedBand.gap)
        }
    }

    static func portrait(availableWidth: CGFloat, system: SystemID, buttonSize: TouchButtonSize) -> Portrait {
        let widthBudget = max(0, availableWidth - 2 * Portrait.horizontalInset)
        let baseWidth = requiredPortraitWidth(system: system, faceMultiplier: 1.08)
        let scale = min(1.3 * buttonSize.deckGrowth, widthBudget / baseWidth)
        let faceMultiplier = fittedFaceMultiplier(buttonSize.multiplier + 0.035) { multiplier in
            requiredPortraitWidth(system: system, faceMultiplier: multiplier) * scale <= widthBudget + 0.0001
        }
        return Portrait(scale: scale, faceMultiplier: faceMultiplier, groupGap: portraitGroupGap)
    }

    static func landscapeScale(availableWidth: CGFloat, system: SystemID, buttonSize: TouchButtonSize) -> CGFloat {
        let face = 44 * buttonSize.multiplier
        let dpad: CGFloat = 44 * 2.68
        let pills: CGFloat = 106
        let width: CGFloat
        switch system.controlFamily {
        case .snes, .psx, .ps2: width = dpad + pills + 2 * face + 30
        case .handheld: width = dpad + pills + 2 * face + 8
        case .sega: width = dpad + pills + 3 * 38 * buttonSize.multiplier + 8
        case .dreamcast: width = 84 + 10 + 30 * 2.68 + pills + 2 * face + 30
        case .n64: width = 118 + pills + max(118, 2 * face + 10)
        }
        return min(buttonSize.deckGrowth, max(0, availableWidth - 20) / width)
    }

    private static func fittedFaceMultiplier(_ requested: CGFloat, fits: (CGFloat) -> Bool) -> CGFloat {
        guard requested > 1, !fits(requested) else { return requested }
        var lower: CGFloat = 1
        var upper = requested
        while upper - lower > 0.0001 {
            let middle = (lower + upper) / 2
            if fits(middle) { lower = middle } else { upper = middle }
        }
        return lower
    }

    static func requiredPortraitWidth(system: SystemID, faceMultiplier: CGFloat = 1,
                                      groupGap gap: CGFloat = portraitGroupGap) -> CGFloat {
        let dpad: CGFloat = 156
        let pill: CGFloat = 64
        let button = 62 * faceMultiplier
        switch system.controlFamily {
        case .n64:
            let cButtons: CGFloat = 116
            let faceButtons = 2 * button + 10
            let topRowWidth = dpad + pill + cButtons + 2 * gap
            let bottomRowWidth: CGFloat = 120 + faceButtons + gap
            return max(topRowWidth, bottomRowWidth)
        case .sega:
            let faceButtons = 3 * button + 8
            let buttonRowWidth = dpad + faceButtons + gap
            let pillRowWidth = 2 * pill + gap
            return max(buttonRowWidth, pillRowWidth)
        case .psx, .ps2:
            return dpad + pill + 2 * button + 10 + 2 * gap
        case .dreamcast:
            // Stick, L/R and the face buttons on top; the d-pad, Start and a face-button-wide gap below.
            let faceButtons = 2 * button + 10
            let stickRowWidth = 120 + pill + faceButtons + 2 * gap
            let dpadRowWidth = dpad + pill + faceButtons + 2 * gap
            return max(stickRowWidth, dpadRowWidth)
        case .handheld:
            return dpad + pill + 2 * button + 8 + 2 * gap
        case .snes:
            return dpad + pill + 2 * button + 10 + 2 * gap
        }
    }
}
