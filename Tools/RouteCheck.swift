// Checks and draws hand-drawn lines. Run it with Tools/routes.sh.
import AppKit
import SwiftUI

@main
struct RouteCheck {
    static var problems = 0

    static func report(_ line: String, _ text: String, fails: Bool = true) {
        if fails { problems += 1 }
        print("  \(fails ? "FIX " : "look") \(line): \(text)")
    }

    static func at(_ p: CGPoint) -> String { "(\(Int(p.x.rounded())), \(Int(p.y.rounded())))" }

    @MainActor static func main() throws {
        let ids = CommandLine.arguments.dropFirst(2).map { String($0) }
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: "Transit/Resources/network.json")))
        let tracks = Schematic(lines: lines).tracks
        for id in ids {
            guard let track = tracks.first(where: { $0.line.id == id }) else { print("\(id): no such line"); continue }
            print("\(id) \(track.line.name)")
            guard let drawing = Schematic.drawn[id] else { report(id, "not drawn by hand yet"); continue }
            check(drawing, track: track, others: tracks.filter { $0.line.id != id && (Schematic.drawn[$0.line.id] != nil || Schematic.first.contains($0.line.id)) })
        }
        print(problems == 0 ? "All good" : "\(problems) to fix")
        try draw(ids, lines: lines, to: CommandLine.arguments[1])
    }

    static func check(_ drawing: Schematic.Drawing, track: Track, others: [Track]) {
        let id = track.line.id, corners = drawing.vertices, path = track.points
        for (a, b) in zip(corners, corners.dropFirst()) {
            let angle = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
            let off = abs(angle - (angle / 45).rounded() * 45)
            if off > 0.6 { report(id, "\(at(a)) to \(at(b)) is \(String(format: "%.1f", off))° off a multiple of 45°") }
            if distance(a, b) < 9 { report(id, "\(at(a)) to \(at(b)) is a tiny \(String(format: "%.1f", distance(a, b))) pt jog") }
        }
        for i in corners.indices.dropFirst().dropLast() {
            let u = CGVector(dx: corners[i].x - corners[i - 1].x, dy: corners[i].y - corners[i - 1].y)
            let v = CGVector(dx: corners[i + 1].x - corners[i].x, dy: corners[i + 1].y - corners[i].y)
            let turn = abs(atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy)) * 180 / .pi
            if turn > 91 { report(id, "turns back sharply, \(Int(turn.rounded()))°, at \(at(corners[i]))") }
            if turn < 1 { report(id, "needless vertex at \(at(corners[i]))") }
        }
        if corners.count > 10 { report(id, "\(corners.count - 2) bends; can any go?", fails: false) }

        let stops = track.stops
        if !(5...14).contains(stops.count) { report(id, "\(stops.count) stops; 6 to 12 is about right", fails: stops.count > 16 || stops.count < 3) }
        if stops.first?.kind != .terminal || stops.last?.kind != .terminal { report(id, "both ends must be .terminal") }
        if let first = stops.first, let last = stops.last,
           distance(first.point, path[0]) > 0.5 || distance(last.point, path[path.count - 1]) > 0.5 { report(id, "the first and last stops must sit on the ends") }
        for stop in drawing.stops where nearestPoint(to: stop.point, on: corners).distance > 2 { report(id, "\(stop.name) \(at(stop.point)) is off the line") }
        for (a, b) in zip(stops, stops.dropFirst()) where distance(a.point, b.point) < 14 { report(id, "\(a.name) and \(b.name) are only \(Int(distance(a.point, b.point))) pt apart") }
        for stop in stops where stop.name.count > 22 || stop.name.contains("/") || stop.name.hasSuffix(" St") || stop.name.contains(" Ave &") || stop.name.contains(" St &") {
            report(id, "shorten the name \(stop.name)")
        }
        if Set(stops.map(\.name)).count < stops.count { report(id, "two stops share a name") }

        // The feed's stops, bent onto the diagram, should fall near the line and in order.
        let feed = track.line.patterns[0].stops
        let drift = feed.map { stop -> (name: String, point: CGPoint, off: CGFloat) in
            let place = Schematic.project(lat: stop.lat, lon: stop.lon)
            return (stop.name, place, nearestPoint(to: place, on: path).distance)
        }
        let middle = drift.map(\.off).sorted()[drift.count / 2]
        print("       geography: typical drift \(Int(middle)) pt")
        for far in drift.sorted(by: { $0.off > $1.off }).prefix(3) where far.off > 22 {
            report(id, "\(far.name) should be near \(at(far.point)), \(Int(far.off)) pt from the line", fails: far.off > 45)
        }

        // Share a street exactly or stay clear of it.
        for other in others {
            var length: CGFloat = 0, worst: CGPoint?
            for (a, b) in zip(corners, corners.dropFirst()) {
                let size = distance(a, b), steps = max(1, Int(size / 2))
                for step in 0..<steps {
                    let t = (CGFloat(step) + 0.5) / CGFloat(steps)
                    let p = point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
                    let drawn = Schematic.drawn[other.line.id]?.vertices ?? other.points
                    // Past its last stop, there is nothing to be on top of.
                    let nearest = nearestPoint(to: p, on: drawn).point
                    if nearest == drawn.first || nearest == drawn.last { continue }
                    let close = zip(drawn, drawn.dropFirst()).contains { c, d in
                        let l = distance(c, d)
                        let gap = nearestPoint(to: p, on: [c, d]).distance
                        return l > 0 && abs((d.x - c.x) * (b.x - a.x) + (d.y - c.y) * (b.y - a.y)) / (l * size) > 0.97 && gap > (Schematic.drawn[other.line.id] == nil ? 2.8 : 0.6) && gap < 6.5
                    }
                    if close { length += size / CGFloat(steps); worst = worst ?? p }
                }
            }
            if length > 16, let worst { report(id, "runs \(Int(length)) pt almost on top of the \(other.line.id), from \(at(worst)). Share its coordinates or move 8 pt away") }
        }
        // Interchanges with lines already drawn.
        var meets: [String] = []
        for other in others {
            for stop in other.stops where stop.kind != .local && nearestPoint(to: stop.point, on: path).distance < 9
                && !stops.contains(where: { distance($0.point, stop.point) < 9 }) {
                meets.append("\(stop.name) \(at(stop.point)) on the \(other.line.id)")
            }
        }
        for text in Set(meets).sorted().prefix(12) { print("       passes \(text), with no stop of its own") }
    }

    @MainActor static func draw(_ ids: [String], lines: [Line], to file: String) throws {
        func panel(_ shown: [String], selected: String?) -> Panel {
            let tracks = Schematic(lines: lines.filter { shown.contains($0.id) }).tracks
            let box = tracks.filter { selected == nil ? ids.contains($0.line.id) : $0.line.id == selected }
                .flatMap(\.points).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -30, dy: -30)
            let scale = min(460 / box.width, 700 / box.height, 2.2)
            return Panel(plan: Drawing.Plan(Drawing.Style(tracks: tracks, places: [], selected: selected), scale: scale),
                         scale: scale, center: CGPoint(x: box.midX, y: box.midY))
        }
        let context = ["22", "24", "F", "J", "K", "L", "M", "N", "14", "T", "B-Y"]
        let view = HStack(spacing: 6) {
            panel(ids, selected: nil)
            panel(Array(Set(ids + context)), selected: nil)
            ForEach(ids.prefix(3), id: \.self) { panel(Array(Set(ids + context)), selected: $0) }
        }.background(.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return print("could not draw") }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
        print("Drawn in \(file)")
    }

    struct Panel: View {
        let plan: Drawing.Plan
        let scale: CGFloat
        let center: CGPoint

        var body: some View {
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -center.x, y: -center.y)
                Drawing.base(&context, plan: plan, scale: scale)
            }
            .frame(width: 460, height: 700).clipped().multilineTextAlignment(.center)
        }
    }
}
