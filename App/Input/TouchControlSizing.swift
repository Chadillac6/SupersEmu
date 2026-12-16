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
        var faceMultiplier: CGFloat
        var groupGap: CGFloat
        var cButtonMultiplier: CGFloat = 1
        var directionMultiplier: CGFloat = 1
        var utilityMultiplier: CGFloat = 1
        var spacingMultiplier: CGFloat = 1
        var reachInset: CGFloat?
        var faceButtonSize: CGFloat { 62 * scale * faceMultiplier }
        var directionScale: CGFloat { scale * directionMultiplier }
        var utilityScale: CGFloat { scale * utilityMultiplier }
        var spacingScale: CGFloat { scale * spacingMultiplier }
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

    static func compactCustomBand(layout: ConsoleLayout, availableSize: CGSize,
                                  preferences: TouchControllerPreferences) -> UnfoldedBand {
        let height = min(175, availableSize.height * 0.44)
        return band(groups: layout.unfoldedTouchClusters, wide: true, availableWidth: availableSize.width,
                    maximumHeight: height, buttonSize: preferences.size, reach: preferences.reach,
                    preferences: preferences)
    }

    private static func band(groups: [[UnfoldedTouchCluster]], wide: Bool, availableWidth: CGFloat,
                             maximumHeight: CGFloat, buttonSize: TouchButtonSize,
                             reach: TouchButtonReach, preferences: TouchControllerPreferences) -> UnfoldedBand {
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
                            gap: gap, preferences: preferences)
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
                            faceMultiplier: faceMultiplier, groupGap: groupGap, reachInset: reachInset, gap: gap)
    }

    private static func bandContentSize(groups: [[UnfoldedTouchCluster]], wide: Bool,
                                        faceMultiplier: CGFloat, groupGap: CGFloat, gap: CGFloat,
                                        preferences: TouchControllerPreferences) -> CGSize {
        let groupSizes = groups.map { group in
            let sizes = group.map {
                unfoldedClusterSize($0, faceMultiplier: faceMultiplier, gap: gap, preferences: preferences)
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
                                    preferences: TouchControllerPreferences = .init()) -> CGSize {
        let (width, height, scale): (CGFloat, CGFloat, CGFloat) = switch cluster {
        case .dpad: (96, 96, preferences.directionScale)
        case .stick: (72, 72, preferences.directionScale)
        case .cButtons: (32, 32, preferences.faceScale)
        case .pills: (46, 27, preferences.utilityScale)
        case .buttons, .diamond: (42, 42, faceMultiplier * preferences.faceScale)
        }
        return CGSize(width: width * scale, height: height * scale)
    }

    private static func unfoldedClusterSize(_ cluster: UnfoldedTouchCluster, faceMultiplier: CGFloat, gap: CGFloat,
                                            preferences: TouchControllerPreferences) -> CGSize {
        let control = unfoldedControlSize(in: cluster, faceMultiplier: faceMultiplier, preferences: preferences)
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

    static func portrait(availableWidth: CGFloat, system: SystemID,
                         preferences: TouchControllerPreferences) -> Portrait {
        var result = portrait(availableWidth: availableWidth, system: system, buttonSize: preferences.size)
        result.groupGap = preferences.reach.groupGap(result.groupGap)
        guard preferences.usesCustomGeometry, result.scale > 0 else { return result }
        let face = result.faceMultiplier
        let scale = result.scale
        let widthBudget = max(0, availableWidth - 2 * Portrait.horizontalInset) / scale
        func multiplier(_ requested: CGFloat, growth: CGFloat) -> CGFloat {
            min(1, requested) + max(0, requested - 1) * growth
        }
        func width(gap: CGFloat, growth: CGFloat, spacing: CGFloat, faceGrowth: CGFloat? = nil) -> CGFloat {
            requiredPortraitWidth(system: system,
                                  faceMultiplier: face * multiplier(preferences.faceScale, growth: faceGrowth ?? growth),
                                  groupGap: gap, directionMultiplier: multiplier(preferences.directionScale, growth: growth),
                                  utilityMultiplier: multiplier(preferences.utilityScale, growth: growth), spacing: spacing,
                                  cButtonMultiplier: multiplier(preferences.faceScale, growth: growth))
        }
        let naturalGap = result.groupGap * preferences.spacing
        let baseSpacing = min(1, preferences.spacing)
        let spareWidth = max(0, widthBudget - width(gap: 0, growth: 0, spacing: baseSpacing)) * scale
        let reservedInset = preferences.reach == .natural ? min(24, spareWidth / 2) * preferences.extraInset : 0
        let innerBudget = widthBudget - 2 * reservedInset / scale
        let extraSpacing = preferences.spacing - baseSpacing
        let spacing = baseSpacing + extraSpacing * fractionThatFits {
            width(gap: 0, growth: 0, spacing: baseSpacing + extraSpacing * $0) <= innerBudget
        }
        let hasSeparateFaceRow = system.controlFamily == .n64
        let growth = fractionThatFits {
            width(gap: 0, growth: $0, spacing: spacing, faceGrowth: hasSeparateFaceRow ? 0 : nil) <= innerBudget
        }
        let faceGrowth = hasSeparateFaceRow ? fractionThatFits {
            width(gap: 0, growth: growth, spacing: spacing, faceGrowth: $0) <= innerBudget
        } : growth
        let gap = naturalGap * fractionThatFits {
            width(gap: naturalGap * $0, growth: growth, spacing: spacing, faceGrowth: faceGrowth) <= innerBudget
        }
        result.faceMultiplier *= multiplier(preferences.faceScale, growth: faceGrowth)
        result.cButtonMultiplier = multiplier(preferences.faceScale, growth: growth)
        result.directionMultiplier = multiplier(preferences.directionScale, growth: growth)
        result.utilityMultiplier = multiplier(preferences.utilityScale, growth: growth)
        result.spacingMultiplier = spacing
        result.groupGap = gap
        result.reachInset = preferences.reach == .inward ? nil : reservedInset
        return result
    }

    private static func fractionThatFits(_ fits: (CGFloat) -> Bool) -> CGFloat {
        if fits(1) { return 1 }
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        while upper - lower > 0.0001 {
            let middle = (lower + upper) / 2
            if fits(middle) { lower = middle } else { upper = middle }
        }
        return lower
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
                                      groupGap gap: CGFloat = portraitGroupGap, directionMultiplier: CGFloat = 1,
                                      utilityMultiplier: CGFloat = 1, spacing: CGFloat = 1,
                                      cButtonMultiplier: CGFloat = 1) -> CGFloat {
        let dpad = Portrait.dpadDiameter * directionMultiplier
        let stick = 120 * directionMultiplier
        let pill = 64 * utilityMultiplier
        let button = 62 * faceMultiplier
        switch system.controlFamily {
        case .n64:
            let cButtons = 104 * cButtonMultiplier + 12 * spacing
            let faceButtons = 2 * button + 10 * spacing
            let topRowWidth = dpad + pill + cButtons + 2 * gap
            let bottomRowWidth = max(stick, pill) + faceButtons + gap
            return max(topRowWidth, bottomRowWidth)
        case .sega:
            let faceButtons = 3 * button + 8 * spacing
            let buttonRowWidth = dpad + faceButtons + gap
            let pillRowWidth = 2 * pill + 8 * spacing
            return max(buttonRowWidth, pillRowWidth)
        case .psx, .ps2:
            return dpad + pill + 2 * button + 10 * spacing + 2 * gap
        case .dreamcast:
            // Stick, L/R and the face buttons on top; the d-pad, Start and a face-button-wide gap below.
            let faceButtons = 2 * button + 10 * spacing
            let stickRowWidth = stick + pill + faceButtons + 2 * gap
            let dpadRowWidth = dpad + pill + faceButtons + 2 * gap
            return max(stickRowWidth, dpadRowWidth)
        case .handheld:
            return dpad + pill + 2 * button + 8 * spacing + 2 * gap
        case .snes:
            return dpad + pill + 2 * button + 10 * spacing + 2 * gap
        }
    }
}
