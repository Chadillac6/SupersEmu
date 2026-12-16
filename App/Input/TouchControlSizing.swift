import Foundation
import SupersEmuKit

enum TouchButtonSize: String, Codable, CaseIterable {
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

enum TouchButtonReach: String, Codable, CaseIterable {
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
        static let dpadDiameter: CGFloat = 156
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
        let gap: CGFloat
        let usesPortraitDpad: Bool

        static let horizontalInset: CGFloat = 8
        static let verticalInset: CGFloat = 8
        static let naturalReachTravel: CGFloat = 12
        static let gap: CGFloat = 3.5
        static let groupGap: CGFloat = 8
        static let maximumScale: CGFloat = 1.51
    }

    static func unfoldedBand(layout: ConsoleLayout, posture: ScenePosture, availableSize: CGSize,
                             buttonSize: TouchButtonSize = .medium, reach: TouchButtonReach = .natural,
                             preferences: TouchControllerPreferences = .init()) -> UnfoldedBand {
        let wide = posture == .unfoldedHorizontal
        let maximumHeight = min(wide ? 280 : 320, availableSize.height * (wide ? 0.40 : 0.32))
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: maximumHeight, buttonSize: buttonSize, reach: reach, preferences: preferences)
    }

    /// Sizes touch controls to fit inside the lower deck of a half-folded iPhone Duo display.
    static func halfFoldedBand(layout: ConsoleLayout, availableSize: CGSize,
                               buttonSize: TouchButtonSize = .medium, reach: TouchButtonReach = .natural,
                               preferences: TouchControllerPreferences = .init()) -> UnfoldedBand {
        let wide = availableSize.width >= 700 && availableSize.height < 210
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: min(320, availableSize.height), buttonSize: buttonSize, reach: reach,
                    preferences: preferences)
    }

    static func compactCustomBand(layout: ConsoleLayout, availableSize: CGSize, portrait: Bool,
                                  preferences: TouchControllerPreferences) -> UnfoldedBand {
        let height = min(portrait ? 245 : 175, availableSize.height * (portrait ? 0.34 : 0.44))
        return band(groups: layout.unfoldedTouchClusters, wide: !portrait, availableWidth: availableSize.width,
                    maximumHeight: height, buttonSize: preferences.size, reach: preferences.reach,
                    preferences: preferences, usesPortraitDpad: portrait)
    }

    private static func band(groups: [[UnfoldedTouchCluster]], wide: Bool, availableWidth: CGFloat,
                             maximumHeight: CGFloat, buttonSize: TouchButtonSize,
                             reach: TouchButtonReach, preferences: TouchControllerPreferences,
                             usesPortraitDpad: Bool = false) -> UnfoldedBand {
        let outerWidthBudget = max(0, availableWidth - 2 * UnfoldedBand.horizontalInset)
        let reservedInset = reach == .natural
            ? min(UnfoldedBand.naturalReachTravel, outerWidthBudget / 4) * preferences.extraInset
            : 0
        let widthBudget = outerWidthBudget - 2 * reservedInset
        let heightBudget = max(0, maximumHeight - 2 * UnfoldedBand.verticalInset)
        let naturalGap = UnfoldedBand.groupGap * preferences.spacing
        let gap = UnfoldedBand.gap * preferences.spacing
        func contentSize(faceMultiplier: CGFloat, groupGap: CGFloat) -> CGSize {
            bandContentSize(groups: groups, wide: wide, faceMultiplier: faceMultiplier, groupGap: groupGap,
                            gap: gap, preferences: preferences, usesPortraitDpad: usesPortraitDpad)
        }
        let medium = contentSize(faceMultiplier: 1, groupGap: naturalGap)
        let scale = medium.width > 0 && medium.height > 0
            ? min(UnfoldedBand.maximumScale * buttonSize.deckGrowth, widthBudget / medium.width, heightBudget / medium.height)
            : 0
        let faceMultiplier = fittedFaceMultiplier(buttonSize.multiplier) { multiplier in
            let content = contentSize(faceMultiplier: multiplier, groupGap: naturalGap)
            return content.width * scale <= widthBudget + 0.0001 && content.height * scale <= heightBudget + 0.0001
        }
        let groupGap = reach.groupGap(naturalGap)
        let content = contentSize(faceMultiplier: faceMultiplier, groupGap: groupGap)
        let size = scale > 0
            ? CGSize(width: content.width * scale + 2 * UnfoldedBand.horizontalInset,
                     height: content.height * scale + 2 * UnfoldedBand.verticalInset)
            : .zero
        let fraction = reach == .inward ? 1 : preferences.extraInset
        let reachInset = scale > 0 ? max(reservedInset, (availableWidth - size.width) / 2 * fraction) : 0
        return UnfoldedBand(scale: scale, size: size, groups: groups, arrangesGroupsHorizontally: wide,
                            faceMultiplier: faceMultiplier, groupGap: groupGap, reachInset: reachInset, gap: gap,
                            usesPortraitDpad: usesPortraitDpad)
    }

    private static func bandContentSize(groups: [[UnfoldedTouchCluster]], wide: Bool,
                                        faceMultiplier: CGFloat, groupGap: CGFloat, gap: CGFloat,
                                        preferences: TouchControllerPreferences, usesPortraitDpad: Bool) -> CGSize {
        let groupSizes = groups.map { group in
            let sizes = group.map {
                unfoldedClusterSize($0, faceMultiplier: faceMultiplier, gap: gap, preferences: preferences,
                                    usesPortraitDpad: usesPortraitDpad)
            }
            let gaps = CGFloat(sizes.count - 1) * gap
            return wide
                ? CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(gaps) { $0 + $1.height })
        }
        let width = groupSizes.reduce(CGFloat(groupSizes.count - 1) * groupGap) { $0 + $1.width }
        return CGSize(width: width, height: groupSizes.map(\.height).max() ?? 0)
    }

    static func unfoldedControlSize(in cluster: UnfoldedTouchCluster, faceMultiplier: CGFloat = 1,
                                    preferences: TouchControllerPreferences = .init(),
                                    usesPortraitDpad: Bool = false) -> CGSize {
        let dpadDiameter = usesPortraitDpad ? Portrait.dpadDiameter : 96
        let (width, height, scale): (CGFloat, CGFloat, CGFloat) = switch cluster {
        case .dpad: (dpadDiameter, dpadDiameter, preferences.directionScale)
        case .stick: (72, 72, preferences.directionScale)
        case .cButtons: (32, 32, preferences.faceScale)
        case .pills: (46, 27, preferences.utilityScale)
        case .buttons, .diamond: (42, 42, faceMultiplier * preferences.faceScale)
        }
        return CGSize(width: width * scale, height: height * scale)
    }

    private static func unfoldedClusterSize(_ cluster: UnfoldedTouchCluster, faceMultiplier: CGFloat, gap: CGFloat,
                                            preferences: TouchControllerPreferences, usesPortraitDpad: Bool) -> CGSize {
        let control = unfoldedControlSize(in: cluster, faceMultiplier: faceMultiplier, preferences: preferences,
                                          usesPortraitDpad: usesPortraitDpad)
        switch cluster {
        case .dpad, .stick: return control
        default:
            let rows = cluster.rows
            let columns = rows.map(\.count).max() ?? 0
            return CGSize(width: CGFloat(columns) * control.width + CGFloat(columns - 1) * gap,
                          height: CGFloat(rows.count) * control.height + CGFloat(rows.count - 1) * gap)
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
        let dpad = Portrait.dpadDiameter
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
