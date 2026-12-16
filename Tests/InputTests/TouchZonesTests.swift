import XCTest

final class TouchZonesTests: XCTestCase {
    func testCrossArmCornerOnlySendsTheDrawnDirection() {
        var zone = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 90, height: 90),
                             kind: .dpad, dpadStyle: .cross)
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 59, y: 29), zones: [zone]), ["Up"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 61, y: 32), zones: [zone]), ["Right"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 61, y: 29), zones: [zone]), ["Up", "Right"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 45, y: 45), zones: [zone]), [])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 16, y: 59), zones: [zone]), ["Left"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 30, y: 61), zones: [zone]), ["Down"])
        zone.deadzone = 0.45
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 45, y: 28), zones: [zone]), [])
    }

    func testCrossCornersAllowOneThumbDiagonalsOutsideTheArms() {
        let cross = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 90, height: 90),
                              kind: .dpad, dpadStyle: .cross)
        let cases: [(CGPoint, Set<String>)] = [
            (CGPoint(x: 89, y: 1), ["Up", "Right"]),
            (CGPoint(x: 1, y: 1), ["Up", "Left"]),
            (CGPoint(x: 1, y: 89), ["Down", "Left"]),
            (CGPoint(x: 89, y: 89), ["Down", "Right"]),
            (CGPoint(x: 89, y: 29), ["Right"]),
        ]
        for (point, expected) in cases {
            XCTAssertEqual(TouchZones.controls(at: point, zones: [cross]), expected)
        }
    }

    func testCrossSquareOwnsTouchesNearAnotherButton() {
        let cross = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 90, height: 90),
                              kind: .dpad, dpadStyle: .cross)
        let shoulder = TouchZone(id: "R", frame: CGRect(x: 93, y: 13, width: 40, height: 18), kind: .button)
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 88, y: 18), zones: [cross, shoulder]), ["Up", "Right"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 92, y: 18), zones: [cross, shoulder]), ["R"])

        let overlapping = TouchZone(id: "R", frame: CGRect(x: 45, y: 45, width: 10, height: 10), kind: .button)
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 47, y: 47), zones: [cross, overlapping]), [])
    }

    func testCrossDeadZoneSliderChangesNearCenterThresholdBelowOneThird() {
        var cross = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 90, height: 90),
                              kind: .dpad, dpadStyle: .cross)
        let nearCenter = CGPoint(x: 50, y: 45)
        let fartherFromCenter = CGPoint(x: 57, y: 45)
        cross.deadzone = 0
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 45, y: 45), zones: [cross]), [])
        XCTAssertEqual(TouchZones.controls(at: nearCenter, zones: [cross]), ["Right"])
        cross.deadzone = 0.15
        XCTAssertEqual(TouchZones.controls(at: nearCenter, zones: [cross]), [])
        XCTAssertEqual(TouchZones.controls(at: fartherFromCenter, zones: [cross]), ["Right"])
        cross.deadzone = 0.33
        XCTAssertEqual(TouchZones.controls(at: fartherFromCenter, zones: [cross]), [])
    }

    func testTouchZoneEqualityIncludesIdentityAndFrame() {
        let zone = TouchZone(id: "A", frame: CGRect(x: 10, y: 20, width: 40, height: 40), kind: .button)

        XCTAssertEqual(zone, TouchZone(id: "A", frame: zone.frame, kind: .button))
        XCTAssertNotEqual(zone, TouchZone(id: "B", frame: zone.frame, kind: .button))
        XCTAssertNotEqual(zone, TouchZone(id: "A", frame: CGRect(x: 11, y: 20, width: 40, height: 40), kind: .button))
    }

    func testDPadEightDirectionsAndDeadZone() {
        let dpad = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 100, height: 100), kind: .dpad)
        let center = CGPoint(x: 50, y: 50)
        let cases: [(CGPoint, Set<String>)] = [
            (CGPoint(x: 90, y: 50), ["Right"]),
            (CGPoint(x: 78, y: 22), ["Up", "Right"]),
            (CGPoint(x: 50, y: 10), ["Up"]),
            (CGPoint(x: 22, y: 22), ["Up", "Left"]),
            (CGPoint(x: 10, y: 50), ["Left"]),
            (CGPoint(x: 22, y: 78), ["Down", "Left"]),
            (CGPoint(x: 50, y: 90), ["Down"]),
            (CGPoint(x: 78, y: 78), ["Down", "Right"]),
        ]
        for (point, expected) in cases {
            XCTAssertEqual(TouchZones.controls(at: point, zones: [dpad]), expected)
        }
        XCTAssertTrue(TouchZones.controls(at: center, zones: [dpad]).isEmpty)
        XCTAssertTrue(TouchZones.controls(at: CGPoint(x: 0, y: 0), zones: [dpad]).isEmpty)
    }

    func testActualPillFrameWinsOverDPadExtendedRadius() {
        let dpad = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 100, height: 100), kind: .dpad)
        let pill = TouchZone(id: "Select", frame: CGRect(x: 100, y: 40, width: 40, height: 20), kind: .button)

        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 100, y: 50), zones: [dpad, pill]), ["Select"])
    }

    func testAdjustableDeadZoneChangesDirectionThreshold() {
        var dpad = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 100, height: 100), kind: .dpad)
        let nearCenter = CGPoint(x: 60, y: 50)
        XCTAssertEqual(TouchZones.controls(at: nearCenter, zones: [dpad]), ["Right"])
        dpad.deadzone = 0.35
        XCTAssertTrue(TouchZones.controls(at: nearCenter, zones: [dpad]).isEmpty)
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 70, y: 50), zones: [dpad]), ["Right"])
    }

    func testDPadExtendedRingWinsOverInflatedButtonFrame() {
        let dpad = TouchZone(id: "DPad", frame: CGRect(x: 0, y: 0, width: 100, height: 100), kind: .dpad)
        let button = TouchZone(id: "A", frame: CGRect(x: 120, y: 40, width: 40, height: 20), kind: .button)

        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 110, y: 50), zones: [dpad, button]), ["Right"])
    }

    func testButtonAcceptsTouchJustAboveTopEdge() {
        let button = TouchZone(id: "A", frame: CGRect(x: 100, y: 100, width: 40, height: 40), kind: .button)

        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 120, y: 90), zones: [button]), ["A"])
    }

    func testNearestButtonWinsWhenInflatedRectsOverlap() {
        let first = TouchZone(id: "B", frame: CGRect(x: 0, y: 0, width: 40, height: 40), kind: .button)
        let second = TouchZone(id: "A", frame: CGRect(x: 30, y: 0, width: 40, height: 40), kind: .button)

        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 45, y: 20), zones: [first, second]), ["A"])
    }

    func testSlidingFromBToAChangesThePressedSet() {
        let buttons = [
            TouchZone(id: "B", frame: CGRect(x: 0, y: 0, width: 40, height: 40), kind: .button),
            TouchZone(id: "A", frame: CGRect(x: 60, y: 0, width: 40, height: 40), kind: .button),
        ]

        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 20, y: 20), zones: buttons), ["B"])
        XCTAssertEqual(TouchZones.controls(at: CGPoint(x: 80, y: 20), zones: buttons), ["A"])
    }

    func testSimultaneousTouchesUnionTheirControls() {
        let zones = [
            TouchZone(id: "Up", frame: CGRect(x: 0, y: 0, width: 40, height: 40), kind: .button),
            TouchZone(id: "A", frame: CGRect(x: 60, y: 0, width: 40, height: 40), kind: .button),
        ]

        XCTAssertEqual(
            TouchZones.controls(for: [CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20)], zones: zones),
            ["Up", "A"]
        )
    }
}
