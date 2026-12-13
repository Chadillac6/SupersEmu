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
    struct UnfoldedBand {
        let scale: CGFloat
        let size: CGSize
        let groups: [[UnfoldedTouchCluster]]
        let arrangesGroupsHorizontally: Bool
        let buttonSize: TouchButtonSize

        static let horizontalInset: CGFloat = 12
        static let verticalInset: CGFloat = 8
        static let gap: CGFloat = 6
        static let groupGap: CGFloat = 10
    }

    static func unfoldedBand(layout: ConsoleLayout, posture: ScenePosture, availableSize: CGSize,
                             buttonSize: TouchButtonSize = .medium) -> UnfoldedBand {
        let wide = posture == .unfoldedHorizontal
        let maximumHeight = min(wide ? 162 : 232, availableSize.height * (wide ? 0.40 : 0.32))
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: maximumHeight, maximumScale: wide ? 1.12 : 1.28, buttonSize: buttonSize)
    }

    /// Sizes touch controls to fit inside the lower deck of a half-folded iPhone Duo display.
    static func halfFoldedBand(layout: ConsoleLayout, availableSize: CGSize,
                               buttonSize: TouchButtonSize = .medium) -> UnfoldedBand {
        let wide = availableSize.width >= 700 && availableSize.height < 210
        return band(groups: layout.unfoldedTouchClusters, wide: wide, availableWidth: availableSize.width,
                    maximumHeight: min(260, availableSize.height), maximumScale: 1.25, buttonSize: buttonSize)
    }

    private static func band(groups: [[UnfoldedTouchCluster]], wide: Bool, availableWidth: CGFloat,
                             maximumHeight: CGFloat, maximumScale: CGFloat, buttonSize: TouchButtonSize) -> UnfoldedBand {
        let groupSizes = groups.map { group in
            let sizes = group.map { unfoldedClusterSize($0, buttonSize: buttonSize) }
            let gaps = CGFloat(sizes.count - 1) * UnfoldedBand.gap
            return wide
                ? CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(gaps) { $0 + $1.height })
        }
        let width = groupSizes.reduce(CGFloat(groupSizes.count - 1) * UnfoldedBand.groupGap) { $0 + $1.width }
        let height = groupSizes.map(\.height).max() ?? 0
        let widthBudget = max(0, availableWidth - 2 * UnfoldedBand.horizontalInset)
        let heightBudget = max(0, maximumHeight - 2 * UnfoldedBand.verticalInset)
        let scale = width > 0 && height > 0
            ? min(maximumScale, widthBudget / width, heightBudget / height)
            : 0
        let size = scale > 0
            ? CGSize(width: width * scale + 2 * UnfoldedBand.horizontalInset,
                     height: height * scale + 2 * UnfoldedBand.verticalInset)
            : .zero
        return UnfoldedBand(scale: scale, size: size, groups: groups, arrangesGroupsHorizontally: wide,
                            buttonSize: buttonSize)
    }

    static func unfoldedControlSize(in cluster: UnfoldedTouchCluster, buttonSize: TouchButtonSize = .medium) -> CGSize {
        switch cluster {
        case .dpad: CGSize(width: 96, height: 96)
        case .stick: CGSize(width: 72, height: 72)
        case .cButtons: CGSize(width: 32, height: 32)
        case .pills: CGSize(width: 46, height: 27)
        case .buttons, .diamond: CGSize(width: 42 * buttonSize.multiplier, height: 42 * buttonSize.multiplier)
        }
    }

    private static func unfoldedClusterSize(_ cluster: UnfoldedTouchCluster, buttonSize: TouchButtonSize) -> CGSize {
        let control = unfoldedControlSize(in: cluster, buttonSize: buttonSize)
        switch cluster {
        case .dpad, .stick: return control
        default:
            let rows = cluster.rows
            let columns = rows.map(\.count).max() ?? 0
            return CGSize(width: CGFloat(columns) * control.width + CGFloat(columns - 1) * UnfoldedBand.gap,
                          height: CGFloat(rows.count) * control.height + CGFloat(rows.count - 1) * UnfoldedBand.gap)
        }
    }

    static func portraitScale(availableWidth: CGFloat, requiredWidth: CGFloat) -> CGFloat {
        min(1.3, max(0, (availableWidth - 24) / requiredWidth))
    }

    static func requiredPortraitWidth(system: SystemID, buttonSize: TouchButtonSize = .medium) -> CGFloat {
        let dpad: CGFloat = 156
        let pill: CGFloat = 64
        let button = 62 * buttonSize.multiplier
        let gap: CGFloat = 8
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
