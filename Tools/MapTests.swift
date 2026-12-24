// Offline schematic smoke test (macOS, from the repository root):
// mkdir -p .build/MapChecks && swiftc -swift-version 5 -module-cache-path .build/MapChecks/ModuleCache Transit/Model/Network.swift Transit/Map/{Schematic,Geometry}.swift Tools/MapTests.swift -o .build/MapChecks/map-tests && .build/MapChecks/map-tests
import Foundation

@main
struct MapTests {
    private static var failures: [String] = []
    private static var checks = 0
    private static var notes = Set<String>()
    private static var warnings = Set<String>()
    // Hand-drawn routes; BART is also curated. Other routes follow their GTFS shapes.
    private static let curated: Set<String> = ["14", "14R", "22", "24", "49", "F", "J", "K", "L", "M", "N", "T", "CT"]

    private static func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        checks += 1
        if !condition { failures.append(message()) }
    }

    static func main() throws {
        let url = URL(fileURLWithPath: "Transit/Resources/network.json")
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: url))
        let favorites = ["22", "24", "F", "J", "K", "L", "M", "N"]

        checkOrderedStops()

        // Every route alone, then the whole bundle and representative mixes.
        for line in lines { check([line], label: "solo \(line.id)") }
        check(lines, label: "all")
        let mixes = [
            favorites,
            favorites + ["B-Y", "T", "CT"],
            ["F", "N"], ["L", "M", "K"], ["K", "M"], ["J", "B-R"],
            ["14", "14R", "22", "49", "B-Y"],
            ["22", "J", "B-G"], ["N", "F", "L", "M", "K", "J", "B-B"],
            ["14", "14R", "38", "38R", "49"], ["T", "CT", "22", "24"],
        ]
        for ids in mixes {
            let subset = lines.filter { ids.contains($0.id) }
            check(subset, label: ids.joined(separator: ","))
        }

        let tracks = Schematic(lines: lines.filter { favorites.contains($0.id) }).tracks
        for (index, first) in tracks.enumerated() {
            for second in tracks.dropFirst(index + 1) {
                let length = overlap(first.points, second.points)
                expect(length < 12, "[favorites] \(first.line.id)/\(second.line.id): lanes coincide for \(fmt(length)) pt")
            }
        }

        print("\(checks) checks, \(failures.count) failures")
        // The same defect usually recurs in many selections; list it once.
        var seen = Set<String>()
        for failure in failures {
            let defect = failure.drop { $0 != "]" }.dropFirst(2)
            if seen.insert(String(defect)).inserted { print("FAIL \(failure)") }
        }
        for note in notes.sorted() { print("NOTE \(note)") }
        for warning in warnings.sorted() { print("WARN \(warning)") }
        if !failures.isEmpty { exit(1) }
        print("Map tests passed")
    }

    // Out and back on parallel legs 2 pt apart, with stops nearer the wrong leg.
    private static func checkOrderedStops() {
        let path = [point(0, 0), point(100, 0), point(100, 2), point(0, 2)]
        let input = [stop("start", 1, 1), stop("out", 40, 1.5), stop("turn", 101, 1),
                     stop("back", 40, 0.5), stop("end", 9, 1)]
        let output = orderedStops(input, on: path)
        expect(output.map(\.name) == input.map(\.name), "orderedStops: names or order changed")
        expect(output.first?.point == path.first && output.last?.point == path.last,
               "orderedStops: terminals are not at path ends")
        var reached: CGFloat = 0
        for item in output {
            let next = positions(of: item.point, on: path).first { $0 >= reached - 0.01 }
            expect(next != nil, "orderedStops: \(item.name) moves backward")
            reached = next ?? reached
        }
        expect(orderedStops([], on: path).isEmpty, "orderedStops: empty input")
    }

    private static func check(_ lines: [Line], label: String) {
        let tracks = Schematic(lines: lines).tracks
        let bus = lines.filter { $0.mode != "bart" }.map(\.id)
        let drawn = tracks.map(\.line.id)
        expect(drawn.filter { !$0.hasPrefix("B-") } == bus, "[\(label)] missing/reordered tracks: \(drawn)")
        expect(drawn.filter { $0.hasPrefix("B-") }.count == (bus.count < lines.count ? 1 : 0),
               "[\(label)] expected exactly one BART track when BART is selected")

        for track in tracks { checkGeometry(track, label: label) }
        if let route = tracks.first(where: { $0.line.id == "22" }) { checkBend(route, label: label) }

        let active = Set(drawn.map { $0.hasPrefix("B-") ? "BART" : $0 })
        let byID = Dictionary(uniqueKeysWithValues: tracks.map {
            ($0.line.id.hasPrefix("B-") ? "BART" : $0.line.id, $0)
        })
        // Signed offset normal to each diagonal corridor, sampled mid-corridor.
        checkLanes(["N", "F", "L", "M", "K", "J", "BART"].filter(active.contains), byID,
                   at: point(300, 268), name: "Market", label: label)
        checkLanes(["L", "M", "K"].filter(active.contains), byID,
                   at: point(158.5, 428.5), name: "Twin Peaks tunnel", label: label)
        checkLanes(["M", "K"].filter(active.contains), byID,
                   at: point(121.5, 469), name: "Sloat approach", label: label)
    }

    private static func checkGeometry(_ track: Track, label: String) {
        let id = track.line.id, path = track.points
        let tag = "[\(label)] \(id):"
        expect(path.count > 1 && track.stops.count > 1, "\(tag) empty geometry")
        guard path.count > 1, let pattern = track.line.patterns.first,
              let feedFirst = pattern.stops.first, let feedLast = pattern.stops.last,
              let firstStop = track.stops.first, let lastStop = track.stops.last else { return }

        let all = path + track.stops.map(\.point)
        expect(all.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "\(tag) non-finite point")
        let xs = all.map(\.x), ys = all.map(\.y)
        // Not clipped (the viewport fits content bounds), but outside the artwork contract.
        if xs.min()! < 0 || xs.max()! > 420 || ys.min()! < 0 || ys.max()! > 750 {
            notes.insert("\(id): leaves 420x750 artwork, x \(fmt(xs.min()!))...\(fmt(xs.max()!)), y \(fmt(ys.min()!))...\(fmt(ys.max()!))")
        }

        // Endpoints: terminal dots sit on the path ends, oriented like pattern zero.
        let start = path[0], end = path[path.count - 1]
        expect(distance(firstStop.point, start) < 4,
               "\(tag) first stop \(firstStop.name) is \(fmt(distance(firstStop.point, start))) pt from path start")
        expect(distance(lastStop.point, end) < 4,
               "\(tag) last stop \(lastStop.name) is \(fmt(distance(lastStop.point, end))) pt from path end")
        let a = Schematic.project(lat: feedFirst.lat, lon: feedFirst.lon)
        let b = Schematic.project(lat: feedLast.lat, lon: feedLast.lon)
        expect(distance(a, start) + distance(b, end) <= distance(a, end) + distance(b, start),
               "\(tag) direction is reversed relative to pattern zero")

        // Stops lie on the track and can be visited in listed order, including on loops.
        var reached: CGFloat = 0
        for stop in track.stops {
            expect(nearestPoint(to: stop.point, on: path).distance < 0.1, "\(tag) \(stop.name) is off track")
            if let next = positions(of: stop.point, on: path).first(where: { $0 >= reached - 0.5 }) {
                reached = max(reached, next)
            } else {
                expect(false, "\(tag) stop order: \(stop.name) falls behind the preceding stop")
            }
        }

        // A near U-turn between successive segments is a spur or backtracking spike.
        let steps = zip(path, path.dropFirst()).filter { distance($0.0, $0.1) > 0.05 }
        for (first, second) in zip(steps, steps.dropFirst()) {
            let u = point(first.1.x - first.0.x, first.1.y - first.0.y)
            let v = point(second.1.x - second.0.x, second.1.y - second.0.y)
            let turn = abs(atan2(u.x * v.y - u.y * v.x, u.x * v.x + u.y * v.y)) * 180 / .pi
            let reversal = "\(Int(turn))° reversal near (\(fmt(first.1.x)), \(fmt(first.1.y)))"
            if curated.contains(id) || track.line.mode == "bart" {
                expect(turn < 150, "\(tag) \(reversal)")
            } else if turn >= 150 {
                warnings.insert("\(id): \(reversal); may be real backtracking")
            }
        }
    }

    // North–south on Fillmore, south to 16th Street, then east to Mission Bay.
    private static func checkBend(_ track: Track, label: String) {
        let path = track.points
        let north = nearestPoint(to: point(214, 200), on: path).distance
        let corner = nearestPoint(to: point(228, 387), on: path).distance
        let east = nearestPoint(to: point(300, 392), on: path).distance
        expect(north < 1 && corner < 8 && east < 1,
               "[\(label)] 22: major bend lost (distances \(fmt(north)), \(fmt(corner)), \(fmt(east)))")
    }

    private static func checkLanes(_ ids: [String], _ tracks: [String: Track], at center: CGPoint,
                                   name: String, label: String) {
        // Intersect each path with the line through center along (1, 1).
        let offsets: [(String, CGFloat)] = ids.compactMap { id in
            guard let path = tracks[id]?.points else { return nil }
            var hits: [CGFloat] = []
            for (a, b) in zip(path, path.dropFirst()) {
                let p = (a.x - a.y) - (center.x - center.y), q = (b.x - b.y) - (center.x - center.y)
                guard p * q <= 0, p != q else { continue }
                let t = p / (p - q)
                let x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t
                let offset = ((x - center.x) + (y - center.y)) / sqrt(2)
                if abs(offset) < 35 { hits.append(offset) }
            }
            expect(!hits.isEmpty, "[\(label)] \(id): does not traverse \(name)")
            return hits.min { abs($0) < abs($1) }.map { (id, $0) }
        }
        for (first, second) in zip(offsets, offsets.dropFirst()) {
            let gap = second.1 - first.1
            expect(abs(gap - 8.3) < 0.2,
                   "[\(label)] \(name) lanes \(first.0)->\(second.0) gap \(fmt(gap)) pt, expected 8.3")
        }
    }

    private static func positions(of target: CGPoint, on path: [CGPoint]) -> [CGFloat] {
        var travelled: CGFloat = 0
        var result: [CGFloat] = []
        for (a, b) in zip(path, path.dropFirst()) {
            let projected = nearestPoint(to: target, on: [a, b])
            if projected.distance < 0.1 { result.append(travelled + distance(a, projected.point)) }
            travelled += distance(a, b)
        }
        return result
    }

    // Length of one path drawn nearly on top of, and parallel to, another.
    private static func overlap(_ first: [CGPoint], _ second: [CGPoint]) -> CGFloat {
        var length: CGFloat = 0
        for (a, b) in zip(first, first.dropFirst()) where distance(a, b) > 0 {
            let count = Int(ceil(distance(a, b)))
            let dx = (b.x - a.x) / distance(a, b), dy = (b.y - a.y) / distance(a, b)
            for i in 0..<count {
                let t = (CGFloat(i) + 0.5) / CGFloat(count)
                let p = point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
                let covered = zip(second, second.dropFirst()).contains { c, d in
                    let size = distance(c, d)
                    return size > 0 && abs((d.x - c.x) * dx + (d.y - c.y) * dy) / size > 0.94
                        && nearestPoint(to: p, on: [c, d]).distance < 3
                }
                if covered { length += distance(a, b) / CGFloat(count) }
            }
        }
        return length
    }

    private static func fmt(_ value: CGFloat) -> String { String(format: "%.1f", value) }
}
