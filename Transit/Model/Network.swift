import SwiftUI

struct Line: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let mode: String
    let patterns: [Pattern]

    /// All BART lines share one track through San Francisco, so the map and
    /// departures treat them as a single service.
    var serviceBadge: String { mode == "bart" ? "BART" : badge }
    var serviceName: String { mode == "bart" ? "BART" : name }
    var serviceColor: Color { mode == "bart" ? Color(red: 0, green: 141.0 / 255, blue: 173.0 / 255) : color }
    var badge: String { mode == "bart" ? String(id.suffix(1)) : mode == "train" ? name : id }
    /// Which way each pattern runs. Rail and the T list the inbound one first, other lines the outbound one.
    var inboundPattern: Int { mode == "bart" || mode == "train" || id == "T" ? 0 : 1 }
    var color: Color {
        let palette: [UInt32] = [0x167876, 0xDE6045, 0x6459AC, 0x3187B8, 0xBD4678, 0x7A8D29, 0x944B38]
        let number = Int(id.prefix(while: \.isNumber)) ?? 0
        let hex: UInt32 = [
            "22": 0xDB435B, "24": 0x5C57BB, "F": 0xAB6738, "J": 0xEC9018,
            "K": 0x4D99B9, "L": 0x942888, "M": 0x008455, "N": 0x005783, "T": 0xC41146,
            "B-Y": 0xE1AC00, "B-B": 0x008CCD, "B-G": 0x619835, "B-R": 0xD63732,
            "CT": 0xD43432, "CA": 0x9B6925, "PH": 0x974633, "PM": 0x447787,
            "14": 0x068285, "14R": 0x068285, "49": 0x6845A4
        ][id] ?? palette[number % palette.count]
        return Color(red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Pattern: Codable, Sendable {
    let destination: String
    let stops: [Stop]
    let shape: [[Double]] // latitude, longitude in travel order
}

struct Stop: Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let lat: Double
    let lon: Double
}

struct Place: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var icon: String
    var lat: Double
    var lon: Double
    /// The street address, or what it was found as.
    var address: String?
}

struct Park {
    let name: String
    let points: [CGPoint]
}

struct MapLabel {
    let name: String
    let point: CGPoint
    var icon: String? = nil
    /// Puts the name beside the symbol instead of under it.
    var beside = false
}

enum StopKind { case terminal, transfer, station, local }

struct MapStop {
    let name: String
    let point: CGPoint
    let kind: StopKind
}

struct Track {
    let line: Line
    let points: [CGPoint]
    let stops: [MapStop]

    init(line: Line, vertices: [CGPoint], stops: [MapStop]) {
        self.line = line
        points = Self.rounded(vertices)
        self.stops = stops
    }

    private static func rounded(_ vertices: [CGPoint]) -> [CGPoint] {
        let vertices = vertices.enumerated().compactMap { index, vertex in
            index == 0 || vertex != vertices[index - 1] ? vertex : nil
        }
        guard vertices.count > 2 else { return vertices }
        var samples = [vertices[0]]
        for i in 1..<(vertices.count - 1) {
            let a = vertices[i - 1], b = vertices[i], c = vertices[i + 1]
            let left = hypot(a.x - b.x, a.y - b.y), right = hypot(c.x - b.x, c.y - b.y)
            let incoming = CGPoint(x: (b.x - a.x) / left, y: (b.y - a.y) / left)
            let outgoing = CGPoint(x: (c.x - b.x) / right, y: (c.y - b.y) / right)
            let cross = incoming.x * outgoing.y - incoming.y * outgoing.x
            let dot = incoming.x * outgoing.x + incoming.y * outgoing.y
            let turn = abs(atan2(cross, dot))
            // Keep shallow bends nearly straight. The cap also leaves space
            // between consecutive corners on short street jogs.
            let cut = min(8, 7 * tan(turn / 2), 0.45 * min(left, right))
            guard cut >= 0.2 else {
                samples.append(b)
                continue
            }
            let dx = (a.x - b.x) * cut / left, dy = (a.y - b.y) * cut / left
            let ex = (c.x - b.x) * cut / right, ey = (c.y - b.y) * cut / right
            for step in 0...8 {
                let t = CGFloat(step) / 8, u = 1 - t
                samples.append(CGPoint(x: b.x + dx*u*u + ex*t*t, y: b.y + dy*u*u + ey*t*t))
            }
        }
        samples.append(vertices[vertices.count - 1])
        return samples
    }
}

struct Marker: Identifiable {
    let id: String
    let line: Line
    let point: CGPoint
    let angle: CGFloat // radians, zero = facing right, positive clockwise
    let destination: String
    let inbound: Bool
    /// The next one to reach the rider in its direction.
    var isNext = false
    /// Until it reaches the rider's stop, for vehicles still on the way.
    var minutes: Int?
}
