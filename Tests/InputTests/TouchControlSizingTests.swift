import XCTest
import SupersEmuKit

final class TouchControlSizingTests: XCTestCase {
    func testN64PortraitABCanUseSpaceInItsOwnRow() {
        var profile = TouchControllerPreferences()
        let baseline = TouchControlSizing.portrait(availableWidth: 390, system: .n64, preferences: profile)
        profile.faceScale = 1.45
        let custom = TouchControlSizing.portrait(availableWidth: 390, system: .n64, preferences: profile)
        XCTAssertEqual(custom.faceButtonSize, baseline.faceButtonSize * 1.45, accuracy: 0.001)
        XCTAssertLessThan(custom.cButtonMultiplier, 1.45)
        XCTAssertEqual(custom.directionScale, baseline.directionScale)
        XCTAssertEqual(custom.utilityScale, baseline.utilityScale)
        XCTAssertLessThanOrEqual(TouchControlSizing.requiredPortraitWidth(
            system: .n64, faceMultiplier: custom.faceMultiplier, groupGap: custom.groupGap,
            spacing: custom.spacingMultiplier, cButtonMultiplier: custom.cButtonMultiplier
        ) * custom.scale + 8, 390.001)
    }

    func testN64PortraitInwardPositionMovesAtMaximumSpacing() {
        var profile = TouchControllerPreferences()
        profile.spacing = 1.8
        let withoutTravel = TouchControlSizing.portrait(availableWidth: 390, system: .n64, preferences: profile)
        XCTAssertGreaterThan(withoutTravel.spacingMultiplier, 1)
        var previousInset: CGFloat = 0
        var previousSpacing = withoutTravel.spacingMultiplier
        for travel in [0.05, 0.5, 1] {
            profile.extraInset = travel
            let custom = TouchControlSizing.portrait(availableWidth: 390, system: .n64, preferences: profile)
            let inset = custom.reachInset ?? 0
            XCTAssertGreaterThan(inset, previousInset)
            XCTAssertLessThan(custom.spacingMultiplier, previousSpacing)
            XCTAssertGreaterThanOrEqual(custom.spacingMultiplier, 1)
            XCTAssertEqual(custom.faceButtonSize, withoutTravel.faceButtonSize)
            XCTAssertEqual(custom.directionScale, withoutTravel.directionScale)
            XCTAssertEqual(custom.utilityScale, withoutTravel.utilityScale)
            XCTAssertLessThanOrEqual(TouchControlSizing.requiredPortraitWidth(
                system: .n64, faceMultiplier: custom.faceMultiplier, groupGap: custom.groupGap,
                spacing: custom.spacingMultiplier, cButtonMultiplier: custom.cButtonMultiplier
            ) * custom.scale + 8 + 2 * inset, 390.001)
            previousInset = inset
            previousSpacing = custom.spacingMultiplier
        }
    }

    func testCompactPortraitDirectionSizeKeepsSNESFaceButtonsUnchanged() {
        var profile = TouchControllerPreferences()
        let baseline = TouchControlSizing.portrait(availableWidth: 440, system: .snes, preferences: profile)
        profile.directionScale = 1.05
        let custom = TouchControlSizing.portrait(availableWidth: 440, system: .snes, preferences: profile)
        XCTAssertEqual(custom.directionScale, baseline.directionScale * 1.05, accuracy: 0.001)
        XCTAssertEqual(custom.faceButtonSize, baseline.faceButtonSize, accuracy: 0.001)
        XCTAssertEqual(custom.utilityScale, baseline.utilityScale, accuracy: 0.001)
    }

    func testCompactPortraitFaceAndUtilitySlidersKeepOtherTargetsUnchanged() {
        for system in ConsoleLayout.systems(on: .iOS) {
            let width: CGFloat = 440
            var profile = TouchControllerPreferences()
            let baseline = TouchControlSizing.portrait(availableWidth: width, system: system, preferences: profile)
            profile.faceScale = 1.45
            let face = TouchControlSizing.portrait(availableWidth: width, system: system, preferences: profile)
            XCTAssertEqual(face.directionScale, baseline.directionScale)
            XCTAssertEqual(face.utilityScale, baseline.utilityScale)
            profile.faceScale = 1
            profile.utilityScale = 1.45
            let utility = TouchControlSizing.portrait(availableWidth: width, system: system, preferences: profile)
            XCTAssertEqual(utility.directionScale, baseline.directionScale)
            XCTAssertEqual(utility.faceButtonSize, baseline.faceButtonSize)
        }
    }

    func testSizeSliderIncludesItsDeclaredMaximum() {
        let slider = TouchSliderPercent(range: 0.65...1.45, step: 0.05)
        let range = slider.unitsRange
        let count = floor((range.upperBound - range.lowerBound) / slider.unitsStep)
        XCTAssertEqual(count, 16)
        XCTAssertEqual(slider.value(for: range.lowerBound + count * slider.unitsStep), 1.45)
        XCTAssertEqual(slider.value(for: slider.units(for: 1)), 1)
    }

    func testIncreasingDirectionSizeDoesNotShrinkCompactSNESDpad() {
        for width: CGFloat in [320, 402, 440] {
            var profile = TouchControllerPreferences()
            var previous = TouchControlSizing.Portrait.dpadDiameter
                * TouchControlSizing.portrait(availableWidth: width, system: .snes, buttonSize: profile.size).scale
            for multiplier in [1.05, 1.25, 1.45] {
                profile.directionScale = multiplier
                let portrait = TouchControlSizing.portrait(availableWidth: width, system: .snes, preferences: profile)
                let diameter = TouchControlSizing.Portrait.dpadDiameter * portrait.directionScale
                XCTAssertGreaterThanOrEqual(diameter + 0.01, previous, "Width \(width), multiplier \(multiplier)")
                let needed = TouchControlSizing.requiredPortraitWidth(
                    system: .snes, faceMultiplier: portrait.faceMultiplier, groupGap: portrait.groupGap,
                    directionMultiplier: portrait.directionMultiplier, utilityMultiplier: portrait.utilityMultiplier)
                XCTAssertLessThanOrEqual(needed * portrait.scale + 8, width + 0.001)
                previous = diameter
            }
        }
    }

    func testInwardPositionProvidesTravelOnWidthLimitedCompactSNESDeck() {
        var profile = TouchControllerPreferences()
        var previousInset: CGFloat = 0
        for position in [0.05, 0.5, 1] {
            profile.extraInset = position
            let portrait = TouchControlSizing.portrait(availableWidth: 320, system: .snes, preferences: profile)
            let inset = portrait.reachInset ?? 0
            XCTAssertGreaterThan(inset, previousInset)
            let needed = TouchControlSizing.requiredPortraitWidth(
                system: .snes, faceMultiplier: portrait.faceMultiplier, groupGap: portrait.groupGap)
            XCTAssertLessThanOrEqual(needed * portrait.scale + 8 + 2 * inset, 320.001)
            previousInset = inset
        }
    }

    func testCustomBandsFitAndApplyIndependentSizesSpacingAndReach() {
        var preferences = TouchControllerPreferences()
        preferences.faceScale = 1.35
        preferences.directionScale = 0.8
        preferences.utilityScale = 1.25
        preferences.spacing = 1.8
        preferences.extraInset = 0.5
        let duo = CGSize(width: 744, height: 1040)
        let snes = ConsoleLayout.forSystem(.snes)
        let band = TouchControlSizing.unfoldedBand(layout: snes, posture: .unfoldedVertical, availableSize: duo,
                                                  preferences: preferences)
        XCTAssertEqual(TouchControlSizing.unfoldedControlSize(in: .dpad, preferences: preferences).width,
                       96 * 0.8, accuracy: 0.001)
        XCTAssertEqual(TouchControlSizing.unfoldedControlSize(in: .buttons([["A"]]), preferences: preferences).width,
                       42 * 1.35, accuracy: 0.001)
        XCTAssertEqual(TouchControlSizing.unfoldedControlSize(in: .pills([["Start"]]), preferences: preferences).height,
                       27 * 1.25, accuracy: 0.001)
        XCTAssertEqual(band.gap, TouchControlSizing.UnfoldedBand.gap * 1.8, accuracy: 0.001)
        XCTAssertEqual(band.reachInset, (duo.width - band.size.width) / 4, accuracy: 0.001)

        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            let deck = CGSize(width: 744, height: 180)
            let half = TouchControlSizing.halfFoldedBand(layout: layout, availableSize: deck, preferences: preferences)
            XCTAssertLessThanOrEqual(half.size.height, deck.height + 0.001)
            XCTAssertLessThanOrEqual(half.size.width + 2 * half.reachInset, deck.width + 0.001)
            let size = CGSize(width: 640, height: 320)
            let compact = TouchControlSizing.compactCustomBand(layout: layout, availableSize: size,
                                                               preferences: preferences)
            XCTAssertGreaterThan(compact.scale, 0)
            XCTAssertLessThanOrEqual(compact.size.height, size.height * 0.44 + 0.001)
            XCTAssertLessThanOrEqual(compact.size.width + 2 * compact.reachInset, size.width + 0.001)
        }
    }

    func testEveryIOSConsoleFitsUnfoldedBandsAndRetainsAllControls() {
        let cases: [(ScenePosture, CGSize, CGFloat)] = [
            (.unfoldedVertical, CGSize(width: 320, height: 630), 0.32),
            (.unfoldedVertical, CGSize(width: 620, height: 720), 0.32),
            (.unfoldedVertical, CGSize(width: 600, height: 820), 0.32),
            (.unfoldedHorizontal, CGSize(width: 600, height: 290), 0.40),
            (.unfoldedHorizontal, CGSize(width: 720, height: 620), 0.40),
            (.unfoldedHorizontal, CGSize(width: 820, height: 370), 0.40),
        ]
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for (posture, safeSize, maxHeightShare) in cases {
                let band = TouchControlSizing.unfoldedBand(layout: layout, posture: posture, availableSize: safeSize)
                XCTAssertGreaterThan(band.scale, 0)
                XCTAssertLessThanOrEqual(band.size.width, safeSize.width + 0.001)
                XCTAssertLessThanOrEqual(band.size.height, safeSize.height * maxHeightShare + 0.001)
                XCTAssertEqual(band.arrangesGroupsHorizontally, posture == .unfoldedHorizontal)
                XCTAssertEqual(band.groups, layout.unfoldedTouchClusters)
                assertUnfoldedStacksFit(band)
                let controls = band.groups.flatMap { $0.flatMap { $0.rows.flatMap { $0 } } }
                XCTAssertEqual(controls.sorted(), layout.controls.map(\.id).sorted(), "\(system), \(posture)")
            }
        }
    }

    func testAllConsolesUseLargerControlsOnTheDuoInnerScreen() {
        let cases: [(ScenePosture, CGSize, CGFloat)] = [
            (.unfoldedVertical, CGSize(width: 620, height: 720), 1.15),
            (.unfoldedHorizontal, CGSize(width: 720, height: 620), 1.0),
        ]
        for (posture, safeSize, previousScaleCap) in cases {
            for system in ConsoleLayout.systems(on: .iOS) {
                let band = TouchControlSizing.unfoldedBand(layout: .forSystem(system), posture: posture,
                                                          availableSize: safeSize)
                XCTAssertGreaterThan(band.scale, previousScaleCap, "\(system), \(posture)")
                if system == .snes {
                    let faceButtonSize = TouchControlSizing.unfoldedControlSize(in: .diamond(["X", "Y", "A", "B"]))
                    XCTAssertGreaterThanOrEqual(faceButtonSize.width * band.scale, 44)
                }
            }
        }
    }

    func testUnmeasuredSceneReservesNoBand() {
        let band = TouchControlSizing.unfoldedBand(layout: .forSystem(.n64), posture: .unfoldedVertical,
                                                  availableSize: .zero)
        XCTAssertEqual(band.scale, 0)
        XCTAssertEqual(band.size, .zero)

        let halfBand = TouchControlSizing.halfFoldedBand(layout: .forSystem(.n64), availableSize: .zero)
        XCTAssertEqual(halfBand.scale, 0)
        XCTAssertEqual(halfBand.size, .zero)
    }

    func testUnfoldedBandWithNoRoomInsideInsetsIsEmpty() {
        let band = TouchControlSizing.unfoldedBand(layout: .forSystem(.snes), posture: .unfoldedHorizontal,
                                                  availableSize: CGSize(width: 720, height: 40))
        XCTAssertEqual(band.scale, 0)
        XCTAssertEqual(band.size, .zero)
    }

    func testEveryIOSConsoleFitsHalfFoldedLowerDeckAndRetainsAllControls() {
        let lowerDecks = [
            CGSize(width: 744, height: 460),
            CGSize(width: 1040, height: 300),
            CGSize(width: 744, height: 190),
        ]
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for deckSize in lowerDecks {
                let band = TouchControlSizing.halfFoldedBand(layout: layout, availableSize: deckSize)
                XCTAssertGreaterThan(band.scale, 0, "\(system), \(deckSize)")
                XCTAssertLessThanOrEqual(band.size.width, deckSize.width + 0.001, "\(system), \(deckSize)")
                XCTAssertLessThanOrEqual(band.size.height, deckSize.height + 0.001, "\(system), \(deckSize)")
                let controls = band.groups.flatMap { $0.flatMap { $0.rows.flatMap { $0 } } }
                XCTAssertEqual(controls.sorted(), layout.controls.map(\.id).sorted(), "\(system), \(deckSize)")
            }
        }
    }

    func testSNESPortraitScaleFits402PointWidth() {
        let sizing = TouchControlSizing.portrait(availableWidth: 402, system: .snes, buttonSize: .medium)
        let requiredWidth = TouchControlSizing.requiredPortraitWidth(system: .snes, faceMultiplier: sizing.faceMultiplier)

        XCTAssertGreaterThan(sizing.scale, 378.0 / 370.0)
        XCTAssertLessThanOrEqual(requiredWidth * sizing.scale + 8, 402.001)
    }

    func testPortraitScaleCapsAt1Point3For750PointWidth() {
        let sizing = TouchControlSizing.portrait(availableWidth: 750, system: .snes, buttonSize: .medium)
        XCTAssertEqual(sizing.scale, 1.43, accuracy: 0.001)
    }

    func testPortraitControlsFitAllSystemsAt402Points() {
        for system in SystemID.allCases {
            let sizing = TouchControlSizing.portrait(availableWidth: 402, system: system, buttonSize: .medium)
            let requiredWidth = TouchControlSizing.requiredPortraitWidth(system: system, faceMultiplier: sizing.faceMultiplier)

            XCTAssertTrue(
                requiredWidth * sizing.scale + 8 <= 402.001,
                "\(system) controls should fit at 402 points"
            )
        }
    }

    func testPortraitFaceButtonsGrowAndFitAtEachSize() {
        for system in SystemID.allCases {
            for availableWidth: CGFloat in [320, 402, 750] {
                let medium = TouchControlSizing.portrait(availableWidth: availableWidth, system: system,
                                                         buttonSize: .medium)
                let diameters = TouchButtonSize.allCases.map { buttonSize in
                    let sizing = TouchControlSizing.portrait(availableWidth: availableWidth, system: system,
                                                             buttonSize: buttonSize)
                    let width = TouchControlSizing.requiredPortraitWidth(system: system,
                                                                         faceMultiplier: sizing.faceMultiplier,
                                                                         groupGap: sizing.groupGap)
                    XCTAssertLessThanOrEqual(width * sizing.scale + 8, availableWidth + 0.001)
                    if buttonSize == .large {
                        XCTAssertGreaterThanOrEqual(sizing.scale, medium.scale, "\(system), \(availableWidth)")
                    }
                    return 62 * sizing.faceMultiplier * sizing.scale
                }
                XCTAssertLessThan(diameters[0], diameters[1], "\(system), \(availableWidth)")
                XCTAssertLessThan(diameters[1], diameters[2], "\(system), \(availableWidth)")
            }
        }
    }

    func testFaceButtonsGrowAndFitInUnfoldedAndHalfFoldedBands() {
        let safeSize = CGSize(width: 600, height: 390)
        let faceCluster = UnfoldedTouchCluster.diamond(["X", "Y", "A", "B"])
        let layout = ConsoleLayout.forSystem(.snes)
        let bands = TouchButtonSize.allCases.map { buttonSize in
            [
                TouchControlSizing.unfoldedBand(layout: layout, posture: .unfoldedVertical,
                                                availableSize: safeSize, buttonSize: buttonSize),
                TouchControlSizing.unfoldedBand(layout: layout, posture: .unfoldedHorizontal,
                                                availableSize: safeSize, buttonSize: buttonSize),
                TouchControlSizing.halfFoldedBand(layout: layout, availableSize: safeSize,
                                                   buttonSize: buttonSize),
            ]
        }
        for mode in bands[0].indices {
            let diameters = bands.map { options in
                let band = options[mode]
                assertUnfoldedStacksFit(band)
                XCTAssertLessThanOrEqual(band.size.width, safeSize.width)
                XCTAssertLessThanOrEqual(band.size.height, safeSize.height)
                if band.faceMultiplier >= 1 {
                    XCTAssertGreaterThanOrEqual(band.scale, bands[0][mode].scale)
                }
                return TouchControlSizing.unfoldedControlSize(in: faceCluster, faceMultiplier: band.faceMultiplier).width
                    * band.scale
            }
            XCTAssertLessThan(diameters[0], diameters[1])
            XCTAssertLessThanOrEqual(diameters[1], diameters[2])
        }
    }

    func testDuoFaceGrowthUsesSpareSpaceInsteadOfShrinkingOtherControls() {
        let layout = ConsoleLayout.forSystem(.snes)
        let narrow = CGSize(width: 320, height: 750)
        let short = CGSize(width: 600, height: 130)
        let roomy = CGSize(width: 750, height: 1040)

        let mediumNarrow = TouchControlSizing.unfoldedBand(layout: layout, posture: .unfoldedVertical, availableSize: narrow)
        let largeNarrow = TouchControlSizing.unfoldedBand(layout: layout, posture: .unfoldedVertical,
                                                         availableSize: narrow, buttonSize: .large)
        XCTAssertGreaterThanOrEqual(largeNarrow.scale, mediumNarrow.scale)
        XCTAssertEqual(largeNarrow.faceMultiplier, 1)

        let mediumShort = TouchControlSizing.halfFoldedBand(layout: layout, availableSize: short)
        let largeShort = TouchControlSizing.halfFoldedBand(layout: layout, availableSize: short, buttonSize: .large)
        XCTAssertGreaterThanOrEqual(largeShort.scale, mediumShort.scale)
        XCTAssertEqual(largeShort.faceMultiplier, 1)

        let largeRoomy = TouchControlSizing.unfoldedBand(layout: layout, posture: .unfoldedVertical,
                                                        availableSize: roomy, buttonSize: .large)
        XCTAssertEqual(largeRoomy.faceMultiplier, TouchButtonSize.large.multiplier)
    }

    func testInwardReachUsesAvailableSpaceWithoutShrinkingControls() {
        let natural = TouchButtonReach.natural
        let inward = TouchButtonReach.inward
        let naturalGap: CGFloat = 8
        let controlWidth: CGFloat = 360
        let deckWidth = controlWidth + 2 * natural.groupGap(naturalGap)
        let minimumInwardWidth = controlWidth + 2 * inward.groupGap(naturalGap)

        XCTAssertEqual(natural.inset(availableWidth: deckWidth, minimumWidth: deckWidth, limit: 10), 0)
        XCTAssertEqual(inward.inset(availableWidth: deckWidth, minimumWidth: minimumInwardWidth, limit: 10), 4)
        XCTAssertEqual(inward.inset(availableWidth: 500, minimumWidth: minimumInwardWidth, limit: 10), 10)
        XCTAssertEqual(inward.inset(availableWidth: 350, minimumWidth: minimumInwardWidth, limit: 10), 0)
    }

    func testDuoInwardReachMovesBothOuterGroupsWithoutChangingTheirSize() {
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for buttonSize in TouchButtonSize.allCases {
                for (size, posture, minimumInset) in [
                    (CGSize(width: 744, height: 1040), ScenePosture.unfoldedVertical, 56.0),
                    (CGSize(width: 1040, height: 744), .unfoldedHorizontal, 96.0),
                    (CGSize(width: 744, height: 460), .halfFolded, 56.0),
                ] {
                    func band(_ reach: TouchButtonReach) -> TouchControlSizing.UnfoldedBand {
                        if posture == .halfFolded {
                            return TouchControlSizing.halfFoldedBand(layout: layout, availableSize: size,
                                                                     buttonSize: buttonSize, reach: reach)
                        }
                        return TouchControlSizing.unfoldedBand(layout: layout, posture: posture, availableSize: size,
                                                               buttonSize: buttonSize, reach: reach)
                    }
                    let natural = band(.natural)
                    let inward = band(.inward)
                    XCTAssertEqual(inward.scale, natural.scale)
                    XCTAssertEqual(inward.faceMultiplier, natural.faceMultiplier)
                    XCTAssertEqual(natural.reachInset, 0)
                    XCTAssertGreaterThanOrEqual(inward.reachInset, minimumInset, "\(system), \(posture)")
                    XCTAssertLessThanOrEqual(inward.size.width + 2 * inward.reachInset, size.width + 0.001)
                    XCTAssertEqual(inward.size.width + 2 * inward.reachInset, size.width, accuracy: 0.001)
                    assertUnfoldedStacksFit(inward)
                }
            }
        }
    }

    func testEveryDuoSizeGrowsOnTheUnfoldedDisplayAndLowerDeck() {
        let upright = CGSize(width: 744, height: 1040)
        let sideways = CGSize(width: 1040, height: 744)
        let lowerDeck = CGSize(width: 744, height: 460)
        for system in ConsoleLayout.systems(on: .iOS) {
            let layout = ConsoleLayout.forSystem(system)
            for (posture, size, maximumHeight) in [
                (ScenePosture.unfoldedVertical, upright, upright.height * 0.32),
                (.unfoldedHorizontal, sideways, sideways.height * 0.40),
                (.halfFolded, lowerDeck, lowerDeck.height),
            ] {
                var previousFace: CGFloat = 0
                var previousDpad: CGFloat = 0
                for (index, buttonSize) in TouchButtonSize.allCases.enumerated() {
                    let band = posture == .halfFolded
                        ? TouchControlSizing.halfFoldedBand(layout: layout, availableSize: size, buttonSize: buttonSize)
                        : TouchControlSizing.unfoldedBand(layout: layout, posture: posture, availableSize: size,
                                                          buttonSize: buttonSize)
                    let face = TouchControlSizing.unfoldedControlSize(in: .buttons([["A"]]),
                                                                     faceMultiplier: band.faceMultiplier).width * band.scale
                    let dpad = TouchControlSizing.unfoldedControlSize(in: .dpad).width * band.scale
                    let context = "\(system), \(posture), \(buttonSize)"
                    XCTAssertGreaterThan(face, [59, 69, 79][index], context)
                    XCTAssertGreaterThan(face, previousFace, context)
                    XCTAssertGreaterThan(dpad, previousDpad, context)
                    XCTAssertLessThanOrEqual(band.size.width, size.width + 0.001, context)
                    XCTAssertLessThanOrEqual(band.size.height, maximumHeight + 0.001, context)
                    assertUnfoldedStacksFit(band)
                    previousFace = face
                    previousDpad = dpad
                }
            }
        }
    }

    func testRegularIPhoneSizesMatchTheExistingPhoneDecks() {
        for (index, size) in TouchButtonSize.allCases.enumerated() {
            let portrait = TouchControlSizing.portrait(availableWidth: 402, system: .snes, buttonSize: size)
            XCTAssertEqual(portrait.scale, 1.065095, accuracy: 0.0001)
            XCTAssertEqual(portrait.faceMultiplier, [0.923889, 1.035, 1.08][index], accuracy: 0.0001)
            let landscape = TouchControlSizing.landscapeScale(availableWidth: 816, system: .snes, buttonSize: size)
            XCTAssertEqual(landscape, [1.06, 1.10, 1.14][index], accuracy: 0.0001)
        }
    }

    func testLandscapeSizesGrowOnPhone() {
        for system in SystemID.allCases {
            let scales = TouchButtonSize.allCases.map {
                TouchControlSizing.landscapeScale(availableWidth: 700, system: system, buttonSize: $0)
            }
            XCTAssertGreaterThan(scales[0], 1)
            XCTAssertGreaterThan(scales[1], scales[0])
            XCTAssertGreaterThan(scales[2], scales[1])
        }
    }

    private func assertUnfoldedStacksFit(_ band: TouchControlSizing.UnfoldedBand) {
        typealias Band = TouchControlSizing.UnfoldedBand
        func stack(_ sizes: [CGSize], horizontally: Bool, gap: CGFloat) -> CGSize {
            XCTAssertGreaterThan(gap, 0)
            let spacing = CGFloat(sizes.count - 1) * gap
            return horizontally
                ? CGSize(width: sizes.map(\.width).reduce(spacing, +), height: sizes.map(\.height).max() ?? 0)
                : CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).reduce(spacing, +))
        }
        let gap = Band.gap * band.scale
        let groups = band.groups.map { group in
            let clusters = group.map { cluster in
                let base = TouchControlSizing.unfoldedControlSize(in: cluster, faceMultiplier: band.faceMultiplier)
                let control = CGSize(width: base.width * band.scale, height: base.height * band.scale)
                switch cluster {
                case .dpad, .stick: return control
                default:
                    let rows = cluster.rows.map { row in
                        stack(row.map { _ in control }, horizontally: true, gap: gap)
                    }
                    return stack(rows, horizontally: false, gap: gap)
                }
            }
            return stack(clusters, horizontally: band.arrangesGroupsHorizontally, gap: gap)
        }
        let content = stack(groups, horizontally: true, gap: band.groupGap * band.scale)
        XCTAssertLessThanOrEqual(content.width + 2 * Band.horizontalInset, band.size.width + 0.001)
        XCTAssertLessThanOrEqual(content.height + 2 * Band.verticalInset, band.size.height + 0.001)
    }
}
