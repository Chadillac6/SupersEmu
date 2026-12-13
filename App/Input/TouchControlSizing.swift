import Foundation
import SupersEmuKit

enum TouchControlSizing {
    struct UnfoldedBand {
        let scale: CGFloat
        let size: CGSize
        let groups: [[UnfoldedTouchCluster]]
        let arrangesGroupsHorizontally: Bool

        static let horizontalInset: CGFloat = 12
        static let verticalInset: CGFloat = 8
        static let gap: CGFloat = 6
        static let groupGap: CGFloat = 10
    }

    static func unfoldedBand(layout: ConsoleLayout, posture: ScenePosture, availableSize: CGSize) -> UnfoldedBand {
        let groups = layout.unfoldedTouchClusters
        let wide = posture == .unfoldedHorizontal
        let groupSizes = groups.map { group in
            let sizes = group.map(unfoldedClusterSize)
            let gaps = CGFloat(sizes.count - 1) * UnfoldedBand.gap
            return wide
                ? CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(gaps) { $0 + $1.height })
        }
        let width = groupSizes.reduce(CGFloat(groupSizes.count - 1) * UnfoldedBand.groupGap) { $0 + $1.width }
        let height = groupSizes.map(\.height).max() ?? 0
        let maximumHeight = min(wide ? 162 : 232, availableSize.height * (wide ? 0.40 : 0.32))
        let widthBudget = max(0, availableSize.width - 2 * UnfoldedBand.horizontalInset)
        let heightBudget = max(0, maximumHeight - 2 * UnfoldedBand.verticalInset)
        let scale = min(wide ? 1.12 : 1.28, widthBudget / width, heightBudget / height)
        let size = scale > 0
            ? CGSize(width: width * scale + 2 * UnfoldedBand.horizontalInset,
                     height: height * scale + 2 * UnfoldedBand.verticalInset)
            : .zero
        return UnfoldedBand(scale: scale, size: size, groups: groups, arrangesGroupsHorizontally: wide)
    }

    /// Sizes touch controls to fit inside the lower deck of a half-folded iPhone Duo display.
    static func halfFoldedBand(layout: ConsoleLayout, availableSize: CGSize) -> UnfoldedBand {
        let groups = layout.unfoldedTouchClusters
        let wide = availableSize.width >= 700 && availableSize.height < 210
        let groupSizes = groups.map { group in
            let sizes = group.map(unfoldedClusterSize)
            let gaps = CGFloat(sizes.count - 1) * UnfoldedBand.gap
            return wide
                ? CGSize(width: sizes.reduce(gaps) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(gaps) { $0 + $1.height })
        }
        let width = groupSizes.reduce(CGFloat(groupSizes.count - 1) * UnfoldedBand.groupGap) { $0 + $1.width }
        let height = groupSizes.map(\.height).max() ?? 0
        let maximumHeight = min(260, availableSize.height)
        let widthBudget = max(0, availableSize.width - 2 * UnfoldedBand.horizontalInset)
        let heightBudget = max(0, maximumHeight - 2 * UnfoldedBand.verticalInset)
        let scale = width > 0 && height > 0
            ? min(1.25, widthBudget / width, heightBudget / height)
            : 0
        let size = scale > 0
            ? CGSize(width: width * scale + 2 * UnfoldedBand.horizontalInset,
                     height: height * scale + 2 * UnfoldedBand.verticalInset)
            : .zero
        return UnfoldedBand(scale: scale, size: size, groups: groups, arrangesGroupsHorizontally: wide)
    }

    static func unfoldedControlSize(in cluster: UnfoldedTouchCluster) -> CGSize {
        switch cluster {
        case .dpad: CGSize(width: 96, height: 96)
        case .stick: CGSize(width: 72, height: 72)
        case .cButtons: CGSize(width: 32, height: 32)
        case .pills: CGSize(width: 46, height: 27)
        case .buttons, .diamond: CGSize(width: 42, height: 42)
        }
    }

    private static func unfoldedClusterSize(_ cluster: UnfoldedTouchCluster) -> CGSize {
        let control = unfoldedControlSize(in: cluster)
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
        min(1.3, max(0.75, (availableWidth - 24) / requiredWidth))
    }

    static func requiredPortraitWidth(system: SystemID) -> CGFloat {
        let dpad: CGFloat = 156
        let pill: CGFloat = 64
        let button: CGFloat = 62
        let gap: CGFloat = 8
        switch system.controlFamily {
        case .n64:
            let cButtons: CGFloat = 116
            let faceButtons: CGFloat = 134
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
