import XCTest

final class TouchContactsTests: XCTestCase {
    private let stick = TouchZone(id: "Stick", frame: CGRect(x: 0, y: 0, width: 100, height: 100), kind: .stick)
    private let button = TouchZone(id: "A", frame: CGRect(x: 120, y: 0, width: 50, height: 50), kind: .button)

    func testMultitouchSurvivesUnchangedZonesButNotChangedCoordinates() {
        var contacts = TouchContacts<Int>()
        XCTAssertTrue(contacts.updateZones([stick, button]))
        contacts.begin(0, at: CGPoint(x: 75, y: 50))
        contacts.begin(1, at: CGPoint(x: 145, y: 25))

        XCTAssertFalse(contacts.updateZones([button, stick]))
        XCTAssertEqual(contacts.state.pressed, ["Stick", "A"])
        XCTAssertEqual(contacts.state.stick, [0.5, 0])

        let movedButton = TouchZone(id: "A", frame: button.frame.offsetBy(dx: 10, dy: 0), kind: .button)
        XCTAssertTrue(contacts.updateZones([stick, movedButton]))
        contacts.move(0, to: CGPoint(x: 80, y: 50))
        contacts.move(1, to: CGPoint(x: 150, y: 25))
        XCTAssertTrue(contacts.state.pressed.isEmpty)
        XCTAssertEqual(contacts.state.stick, .zero)
        contacts.begin(2, at: CGPoint(x: 150, y: 25))
        XCTAssertEqual(contacts.state.pressed, ["A"])
    }

    func testCancellingTouchesReleasesBothDigitalAndAnalogInput() {
        var contacts = TouchContacts<Int>()
        XCTAssertTrue(contacts.updateZones([stick, button]))
        contacts.begin(0, at: CGPoint(x: 75, y: 50))
        contacts.begin(1, at: CGPoint(x: 145, y: 25))
        contacts.cancel()
        contacts.move(0, to: CGPoint(x: 80, y: 50))
        contacts.end(1)
        XCTAssertTrue(contacts.state.pressed.isEmpty)
        XCTAssertEqual(contacts.state.stick, .zero)
    }
}
