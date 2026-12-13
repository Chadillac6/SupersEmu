import Foundation

struct TouchContacts<ID: Hashable> {
    private struct Contact {
        var point: CGPoint
        let ownsStick: Bool
    }

    private var zones: [TouchZone] = []
    private var contacts: [ID: Contact] = [:]
    private var order: [ID] = []

    mutating func updateZones(_ zones: [TouchZone]) -> Bool {
        guard self.zones.count != zones.count || !self.zones.allSatisfy({ zones.contains($0) }) else { return false }
        self.zones = zones
        cancel()
        return true
    }

    mutating func begin(_ id: ID, at point: CGPoint) {
        contacts[id] = Contact(point: point, ownsStick: TouchZones.stickZone(at: point, zones: zones) != nil)
        order.append(id)
    }

    mutating func move(_ id: ID, to point: CGPoint) {
        contacts[id]?.point = point
    }

    mutating func end(_ id: ID) {
        contacts.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    mutating func cancel() {
        contacts.removeAll()
        order.removeAll()
    }

    var state: (pressed: Set<String>, stick: SIMD2<Float>) {
        var pressed = Set<String>()
        var stick = SIMD2<Float>.zero
        for id in order {
            guard let touch = contacts[id] else { continue }
            if touch.ownsStick {
                pressed.insert("Stick")
                if stick == .zero, let zone = zones.first(where: { $0.kind == .stick }) {
                    stick = TouchZones.stickVector(at: touch.point, zone: zone)
                }
            } else {
                pressed.formUnion(TouchZones.controls(at: touch.point, zones: zones).subtracting(["Stick"]))
            }
        }
        return (pressed, stick)
    }
}
