// Offline schematic smoke test (macOS, from the repository root):
// Run with the other offline suites using bash Tools/check.sh.
import SwiftUI

@main
@MainActor
struct MapTests {
    private static var failures: [String] = []
    private static var checks = 0
    private static var notes = Set<String>()
    private static var warnings = Set<String>()
    // Hand-drawn routes; BART is also curated. Other routes follow their GTFS shapes.
    private static let curated = Set(Schematic.drawn.keys)
    private static let metro = ["J", "K", "L", "M", "N"]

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
                if metro.contains(first.line.id) && metro.contains(second.line.id) { continue }
                let length = overlap(first.points, second.points)
                expect(length < 12, "[favorites] \(first.line.id)/\(second.line.id): lanes coincide for \(fmt(length)) pt")
            }
        }

        checkSharedCorridors(lines)
        checkSpacing(lines)
        checkProjection()
        checkStreets()
        checkNames(lines)
        checkFamilies(lines)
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

    private static func checkSharedCorridors(_ lines: [Line]) {
        let church = ["J", "K", "L", "M"]
        let twinPeaks = ["K", "L", "M"]
        let sloat = ["K", "M"]
        let groups = [metro, church, twinPeaks, sloat]
        let stopsByGroup = [
            ["Embarcadero", "Montgomery", "Powell", "Civic Center", "Van Ness"],
            ["Church"],
            ["Castro", "Forest Hill", "West Portal"],
            ["St. Francis Circle"],
        ]
        let reference = Schematic(lines: lines.filter { metro.contains($0.id) }).tracks
        let bundled = SharedCorridor.layout(on: reference)
        expect(bundled.branches["N"]?.count == 2, "[Metro] N must branch at both ends")

        for mask in 1..<(1 << metro.count) {
            let active = metro.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            let other = ["F", "B-Y", "22", "24"]
            let tracks = Schematic(lines: lines.filter { active.contains($0.id) || other.contains($0.id) }).tracks
            let layout = SharedCorridor.layout(on: tracks)
            let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.line.id, $0) })
            let tag = "[Metro \(active.joined())]"

            var expected: [[String]] = []
            for (group, stationNames) in zip(groups, stopsByGroup) {
                let visible = group.filter(active.contains)
                if visible.count > 1 && visible != expected.last { expected.append(visible) }
                for name in stationNames where !visible.isEmpty {
                    let locations = visible.compactMap { id in byID[id]?.stops.first { $0.name == name }?.point }
                    expect(locations.count == visible.count, "\(tag) missing \(name) on a member route")
                    expect(locations.allSatisfy { $0 == locations.first }, "\(tag) discordant \(name) station")
                }
            }
            expect(layout.corridors.map(\.routeIDs) == expected, "\(tag) incorrect corridor membership")
            expect(layout.branches.keys.allSatisfy(active.contains), "\(tag) separate service treated as Metro")

            for id in active {
                guard let track = byID[id] else {
                    expect(false, "\(tag) missing track \(id)")
                    continue
                }
                expect(track.points == reference.first { $0.line.id == id }?.points, "\(tag) selection moved \(id)")
                expect(track.stops.first?.point == track.points.first, "\(tag) \(id) first endpoint")
                expect(track.stops.last?.point == track.points.last, "\(tag) \(id) last endpoint")
                var reached: CGFloat = -1
                for stop in track.stops {
                    let next = positions(of: stop.point, on: track.points).first { $0 > reached + 0.01 }
                    expect(next != nil, "\(tag) \(id) strict stop order: \(stop.name)")
                    reached = next ?? reached
                }

                let shared = layout.corridors.filter { $0.routeIDs.contains(id) }
                let branches = layout.branches[id] ?? [track.points]
                let joinPoints = shared.compactMap(\.points.first) + shared.compactMap(\.points.last)
                for branch in branches where !shared.isEmpty {
                    expect(branch.first.map(joinPoints.contains) == true || branch.last.map(joinPoints.contains) == true,
                           "\(tag) \(id) branch does not meet shared track exactly")
                }
                for section in shared {
                    guard section.points.count > 1, let start = section.points.first, let end = section.points.last else {
                        expect(false, "\(tag) \(id) empty shared section")
                        continue
                    }
                    expect(track.points.contains(start) && track.points.contains(end), "\(tag) \(id) missing junction")
                    let midpoints = zip(section.points, section.points.dropFirst()).map {
                        point(($0.x + $1.x) / 2, ($0.y + $1.y) / 2)
                    }
                    expect((section.points + midpoints).allSatisfy { nearestPoint(to: $0, on: track.points).distance < 1e-8 },
                           "\(tag) \(id) deviates from shared track")
                }
                let drawnLength = (shared.map(\.points) + branches).map(pathLength).reduce(0, +)
                expect(abs(drawnLength - pathLength(track.points)) < 1e-8, "\(tag) \(id) drawing drops or duplicates track")
            }
        }
    }

    // Neighbouring lines stay far enough apart to tell apart with vehicles on them.
    private static func checkSpacing(_ lines: [Line]) {
        let ids = ["14", "14R", "22", "24", "F", "J", "B-Y"]
        let tracks = Schematic(lines: lines.filter { ids.contains($0.id) }).tracks
        let byID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.line.id, $0) })
        func gap(_ first: String, _ second: String, at target: CGPoint, atLeast minimum: CGFloat) {
            guard let a = byID[first], let b = byID[second] else {
                return expect(false, "[spacing] missing \(first) or \(second)")
            }
            let near = nearestPoint(to: target, on: a.points).point
            let separation = nearestPoint(to: near, on: b.points).distance
            expect(separation >= minimum - 0.01, "[spacing] \(first)/\(second) \(fmt(separation)) pt near (\(fmt(near.x)), \(fmt(near.y)))")
        }
        // Downtown along Market.
        gap("F", "B-Y", at: point(442, 268), atLeast: 44)
        gap("B-Y", "14", at: point(458, 283), atLeast: 18)
        // The Mission.
        gap("B-Y", "14", at: point(400, 490), atLeast: 18)
        gap("B-Y", "14R", at: point(360, 600), atLeast: 18)
        // Duboce, Church, 16th and Castro.
        for y: CGFloat in [360, 385] {
            gap("22", "24", at: point(310, y), atLeast: 30)
        }
        for y: CGFloat in [376, 500] {
            gap("J", "22", at: point(345, y), atLeast: 30)
        }
        // Markers that join lines are level, upright or square across Market, and never long.
        for bar in Drawing.bars(on: Schematic(lines: lines).tracks) {
            let dx = bar.to.x - bar.from.x, dy = bar.to.y - bar.from.y
            expect(abs(dx) < 0.01 || abs(dy) < 0.01 || abs(dx - dy) < 0.01, "[marker] \(bar.name) is crooked")
            expect(distance(bar.from, bar.to) <= Drawing.longestBar + 0.01, "[marker] \(bar.name) is too long")
        }
        // Station names need room along Market for labelled vehicles.
        for id in ["F", "J", "B-Y"] {
            let downtown = ["Embarcadero", "Montgomery", "Powell", "Civic Center"]
            let stops = downtown.compactMap { name in byID[id]?.stops.first { $0.name == name }?.point }
            expect(stops.count == 4 && zip(stops, stops.dropFirst()).allSatisfy { distance($0, $1) >= 34 },
                   "[spacing] \(id) downtown stations are crowded")
        }
    }

    // South of the county line the hand-drawn southern termini bend the grid.
    private static func checkProjection() {
        for lat in stride(from: 37.72, through: 37.80, by: 0.01) {
            var previous = -CGFloat.infinity
            for lon in stride(from: -122.514, through: -122.383, by: 0.004) {
                let next = Schematic.project(lat: lat, lon: lon).x
                expect(next > previous, "[projection] x is not monotone at \(lat), \(lon)")
                previous = next
            }
        }
        for lon in [-122.50, -122.47, -122.45, -122.43, -122.41, -122.39] {
            var previous = CGFloat.infinity
            for lat in stride(from: 37.68, through: 37.83, by: 0.004) {
                let next = Schematic.project(lat: lat, lon: lon).y
                expect(next < previous, "[projection] y is not monotone at \(lat), \(lon)")
                previous = next
            }
        }
    }

    // Zoomed in, every end and transfer has its name, on faded lines too.
    private static func checkNames(_ lines: [Line]) {
        let favorites = ["22", "24", "F", "J", "K", "L", "M", "N", "B-Y", "CT"]
        var sets: [(ids: [String], quiet: Set<String>)] = [
            (favorites, []), (favorites, ["24", "K", "L", "M", "N", "CT", "B-Y"]),
        ]
        sets += lines.filter { $0.mode != "bart" }.map { ([$0.id], []) }
        for (ids, quiet) in sets {
            let tracks = Schematic(lines: lines.filter { ids.contains($0.id) }).tracks
            for step in 3...6 {
                let scale = pow(1.3, CGFloat(step))
                let plan = Drawing.Plan(Drawing.Style(tracks: tracks, places: [], quiet: quiet), scale: scale)
                // Names are placed the first time the map is drawn.
                _ = ImageRenderer(content: Canvas { context, _ in Drawing.base(&context, plan: plan, scale: scale) }.frame(width: 40, height: 40)).cgImage
                expect(plan.unnamed.isEmpty, "[names] missing at \(fmt(scale)) with \(ids.joined(separator: ",")): \(plan.unnamed.joined(separator: ", "))")
            }
        }
    }

    // A bus and its Rapid run on exactly the same street until one of them turns off.
    private static func checkFamilies(_ lines: [Line]) {
        let tracks = Dictionary(uniqueKeysWithValues: Schematic(lines: lines).tracks.map { ($0.line.id, $0) })
        for (local, rapid) in [("1", "1X"), ("5", "5R"), ("9", "9R"), ("14", "14R"), ("38", "38R"), ("8", "8BX")] {
            guard let a = tracks[local], let b = tracks[rapid] else { return expect(false, "[family] missing \(local) or \(rapid)") }
            expect(a.points.dropFirst().dropLast().allSatisfy { nearestPoint(to: $0, on: b.points).distance < 1 }, "[family] \(local) and \(rapid) are apart")
        }
    }

    // A street that stops for no reason looks unfinished.
    private static func checkStreets() {
        for (index, street) in Schematic.streets.enumerated() {
            for end in [street.points.first!, street.points.last!] {
                let others = Schematic.streets.enumerated().filter { $0.offset != index }.map(\.element.points) + [Schematic.coast]
                let gap = others.map { nearestPoint(to: end, on: $0).distance }.min()!
                expect(gap < 5, "[streets] \(street.name) ends \(fmt(gap)) pt from anything at (\(fmt(end.x)), \(fmt(end.y)))")
            }
        }
    }

    private static func pathLength(_ path: [CGPoint]) -> CGFloat {
        zip(path, path.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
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

        let byID = Dictionary(uniqueKeysWithValues: tracks.map {
            ($0.line.id.hasPrefix("B-") ? "BART" : $0.line.id, $0)
        })
        // Signed offset normal to each diagonal corridor, sampled mid-corridor.
        var marketOffsets = Dictionary(uniqueKeysWithValues: metro.map { ($0, CGFloat.zero) })
        marketOffsets["F"] = -22
        marketOffsets["BART"] = 22
        checkOffsets(marketOffsets, byID, at: point(442, 268), name: "Market", label: label)
        checkOffsets(["K": 0, "L": 0, "M": 0], byID, at: point(245, 465), name: "Twin Peaks tunnel", label: label)
        checkOffsets(["K": 0, "M": 0], byID, at: point(168, 542), name: "Sloat approach", label: label)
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
        let size = Schematic.artworkSize
        if xs.min()! < 0 || xs.max()! > size.width || ys.min()! < 0 || ys.max()! > size.height {
            notes.insert("\(id): leaves the artwork, x \(fmt(xs.min()!))...\(fmt(xs.max()!)), y \(fmt(ys.min()!))...\(fmt(ys.max()!))")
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
        let north = nearestPoint(to: point(310, 250), on: path).distance
        let corner = nearestPoint(to: point(322, 402), on: path).distance
        let east = nearestPoint(to: point(440, Grid.sixteenth), on: path).distance
        expect(north < 1 && corner < 8 && east < 1,
               "[\(label)] 22: major bend lost (distances \(fmt(north)), \(fmt(corner)), \(fmt(east)))")
    }

    private static func checkOffsets(_ offsets: [String: CGFloat], _ tracks: [String: Track], at center: CGPoint,
                                     name: String, label: String) {
        // Intersect each path with the line through center along (1, 1).
        for (id, expected) in offsets {
            guard let path = tracks[id]?.points else { continue }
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
            if let nearest = hits.min(by: { abs($0) < abs($1) }) {
                expect(abs(nearest - expected) < 0.01,
                       "[\(label)] \(id): \(name) offset \(fmt(nearest)) pt, expected \(fmt(expected))")
            }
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
