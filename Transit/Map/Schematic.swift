import CoreGraphics
import Foundation

struct Schematic {
    let tracks: [Track]

    init(lines: [Line]) {
        let bartLines = lines.filter { $0.mode == "bart" }
        let bart = bartLines.first {
            $0.patterns.first?.stops.contains { $0.name == "Embarcadero" } == true
        } ?? bartLines.first
        var selected = Set(lines.map(\.id))
        if bart != nil { selected.insert("BART") }
        let corridors = Corridors(selected: selected)

        tracks = lines.compactMap { line in
            if line.mode == "bart" {
                guard line.id == bart?.id else { return nil }
                return Self.bart(corridors).track(for: line)
            }
            if let drawing = Self.drawing(for: line.id, corridors: corridors) {
                return drawing.track(for: line)
            }
            let regular = line.id.hasSuffix("R") ? lines.first { $0.id == line.id.dropLast() } : nil
            return Self.projectedTrack(for: line, sharing: regular)
        }
    }

    // The Market subway stays put when routes are toggled. The surface
    // streetcar and BART run on either side, with Mission Street further east.
    private struct Corridors {
        let selected: Set<String>

        private func marketShift(_ id: String) -> CGFloat {
            switch id {
            case "F": return -11 / sqrt(2)
            case "BART": return 11 / sqrt(2)
            default: return 0
            }
        }

        func market(_ id: String, at x: CGFloat) -> CGPoint {
            let shift = marketShift(id)
            return point(x + shift, 568 - x + shift)
        }

        func market(_ id: String, crossingX x: CGFloat) -> CGPoint {
            point(x, 568 + 2 * marketShift(id) - x)
        }

        func missionStreet(at x: CGFloat) -> CGPoint {
            let shift: CGFloat = (selected.contains("BART") ? 22 : 13) / sqrt(2)
            return point(x + shift, 568 - x + shift)
        }

        // Signed distance from BART's curated path for the buses above it:
        // the 49 runs on the west side and the 14 on the east, never crossing.
        var missionGap: CGFloat { selected.contains("BART") ? 8.3 : 4.15 }

        func marketStops(_ id: String, through lastX: CGFloat) -> [MapStop] {
            let stations: [(String, CGFloat)] = [
                ("Embarcadero", 345), ("Montgomery", 324), ("Powell", 303),
                ("Civic Center", 282), ("Van Ness", 263), ("Church", id == "F" ? 239 : 248), ("Castro", 207),
            ]
            return stations.filter { $0.1 >= lastX }.map { name, x in
                let subwayTerminal = name == "Embarcadero" && ["J", "K", "L", "M"].contains(id)
                return stop(name, market(id, at: x), subwayTerminal ? .terminal : .transfer)
            }
        }
    }

    private struct Drawing {
        let vertices: [CGPoint]
        let stops: [MapStop]

        func track(for line: Line, orientFromFeed: Bool = true) -> Track {
            var reversed = false
            if orientFromFeed,
               let pattern = line.patterns.first, let first = pattern.stops.first, let last = pattern.stops.last,
               let start = vertices.first, let end = vertices.last {
                let a = Schematic.project(lat: first.lat, lon: first.lon)
                let b = Schematic.project(lat: last.lat, lon: last.lon)
                reversed = distance(a, end) + distance(b, start) < distance(a, start) + distance(b, end)
            }
            let orderedVertices = reversed ? Array(vertices.reversed()) : vertices
            let listedStops = reversed ? Array(stops.reversed()) : stops
            let path = Track(line: line, vertices: orderedVertices, stops: []).points
            let alignedStops = orientFromFeed ? listedStops.map {
                let nearest = nearestPoint(to: $0.point, on: path)
                return MapStop(name: $0.name, point: nearest.distance < 1e-8 ? $0.point : nearest.point, kind: $0.kind)
            } : orderedStops(listedStops, on: path)
            return Track(line: line, vertices: orderedVertices, stops: alignedStops)
        }
    }

    private static func drawing(for id: String, corridors c: Corridors) -> Drawing? {
        switch id {
        case "14", "14R":
            return mission(id, corridors: c)
        case "49":
            return vanNess(corridors: c)
        case "22":
            return Drawing(
                vertices: points([
                    (214, 92), (214, 302), (225, 313), (225, 382),
                    (235, 392), (354, 392), (374, 372), (374, 350), (363, 339),
                ]),
                stops: [
                    stop("Marina", 214, 92, .terminal),
                    stop("Lombard", 214, 123, .local),
                    stop("Pacific Heights", 214, 167),
                    stop("Japantown", 214, 237),
                    stop("Fillmore & Hayes", 214, 281, .local),
                    stop("Duboce", 221, 309, .transfer),
                    stop("Church", 225, 331, .transfer),
                    stop("16th & Church", 225, 377, .transfer),
                    stop("16th & Mission", 277, 392, .transfer),
                    stop("Potrero", 319, 392),
                    stop("Chase Center", 374, 366, .transfer),
                    stop("Mission Bay", 363, 339, .terminal),
                ]
            )
        case "24":
            return Drawing(
                vertices: points([
                    (230, 167), (187, 167), (187, 320), (196, 329), (196, 449),
                    (247, 500), (309, 500), (328, 481), (375, 481),
                ]),
                stops: [
                    stop("Jackson & Webster", 230, 167, .terminal),
                    stop("Pacific Heights", 214, 167, .transfer),
                    stop("Divisadero & California", 187, 203, .local),
                    stop("Divisadero & Geary", 187, 242),
                    stop("Divisadero & Hayes", 187, 279, .local),
                    stop("Divisadero & Haight", 187, 303),
                    stop("Castro", 196, 350, .transfer),
                    stop("Castro & 24th", 196, 425),
                    stop("Noe Valley", 216, 469, .local),
                    stop("30th & Church", 248, 500, .transfer),
                    stop("Cortland", 273, 500),
                    stop("Bayshore", 310, 499, .local),
                    stop("Palou", 375, 481, .terminal),
                ]
            )
        case "F":
            return Drawing(
                vertices: points([
                    (270, 87), (294, 87), (314, 107), (354, 187),
                ]) + [c.market(id, crossingX: 354), c.market(id, at: 207)],
                stops: [
                    stop("Fisherman’s Wharf", 270, 87, .terminal),
                    stop("Pier 39", 306, 98),
                    stop("Pier 27", 331, 149, .local),
                    stop("Broadway", 343, 180, .local),
                    stop("Ferry Building", c.market(id, crossingX: 354), .local),
                ] + c.marketStops(id, through: 239) + [stop("Castro", c.market(id, at: 207), .terminal)]
            )
        case "J":
            return Drawing(
                vertices: [Metro.embarcadero, Metro.nWest.start] + Metro.j.curve + points([
                    (241, 490), (251, 500), (251, 517), (213, 555), (192, 555),
                ]),
                stops: c.marketStops(id, through: 248) + [
                    stop("16th & Church", 241, 377, .transfer),
                    stop("Dolores Park", 241, 407),
                    stop("Church & 24th", 241, 433),
                    stop("Church & 28th", 241, 473, .local),
                    stop("30th & Church", 251, 500, .transfer),
                    stop("Glen Park", 247, 521, .transfer),
                    stop("Balboa Park", 192, 555, .terminal),
                ]
            )
        case "K", "L", "M":
            return westPortal(id, corridors: c)
        case "N":
            return Drawing(
                vertices: points([
                    (350, 300), (375, 275), (375, 233),
                ]) + Array(Metro.nEast.curve.reversed()) + [Metro.embarcadero] + Metro.nWest.curve + points([
                    (205, 312), (141, 376), (29, 376),
                ]),
                stops: [
                    stop("4th & King", 350, 300, .terminal),
                    stop("Oracle Park", 369, 281),
                    stop("Brannan", 375, 263, .local),
                    stop("Folsom", 370, 236, .local),
                ] + c.marketStops(id, through: 263) + [
                    stop("Duboce", 221, 312, .transfer),
                    stop("Duboce Park", 200, 317, .local),
                    stop("Cole Valley", 177, 340),
                    stop("Inner Sunset", 148, 369),
                    stop("Judah & 19th", 105, 376),
                    stop("Sunset Blvd", 67, 376),
                    stop("Judah & 43rd", 43, 376, .local),
                    stop("Ocean Beach", 29, 376, .terminal),
                ]
            )
        case "T":
            return Drawing(
                vertices: points([
                    (315, 648), (315, 616), (349, 582), (369, 548), (375, 513),
                    (375, 452), (387, 423), (387, 350), (370, 330), (370, 314),
                    (357, 301), (332, 284), (310, 251), (294, 225), (294, 193),
                ]),
                stops: [
                    stop("Sunnydale", 315, 648, .terminal),
                    stop("Le Conte", 331, 600, .local),
                    stop("Carroll", 358, 567),
                    stop("Williams", 373, 530, .local),
                    stop("Palou", 375, 481, .transfer),
                    stop("Evans", 377, 446),
                    stop("Marin", 387, 414, .local),
                    stop("Dogpatch", 387, 390),
                    stop("Chase Center", 387, 362, .transfer),
                    stop("Mission Rock", 372, 333, .local),
                    stop("4th & King", 356, 300, .transfer),
                    stop("Yerba Buena", 328, 278),
                    stop("Powell", 315, 258, .transfer),
                    stop("Chinatown", 294, 193, .terminal),
                ]
            )
        case "CT":
            return Drawing(
                vertices: points([
                    (296, 650), (304, 628), (304, 583), (318, 561), (336, 543),
                    (336, 450), (316, 430), (316, 350), (341, 324), (341, 304),
                ]),
                stops: [
                    stop("Bayshore Caltrain", 296, 650, .terminal),
                    stop("22nd Street", 316, 420),
                    stop("4th & King", 341, 304, .terminal),
                ]
            )
        default:
            return nil
        }
    }

    // The local and Rapid share one line. When both are selected, only the
    // local contributes ordinary stops; the Rapid adds its tail to Daly City.
    private static func mission(_ id: String, corridors c: Corridors) -> Drawing {
        let d = c.missionGap
        func beside(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
            point(x + d * dx, y + d * dy)
        }
        let rapid = id == "14R"
        let downtown = c.missionStreet(at: 345)
        // Where Mission Street turns south from its course alongside Market.
        let x = 275 + d
        let turn = point(x, downtown.y + downtown.x - x)
        let approach = beside(141, 598, 1, 0.42)
        let dalyCity = beside(103, 635, 0.70, 0.72)
        let sanJose = point(approach.x * 0.3 + dalyCity.x * 0.7, approach.y * 0.3 + dalyCity.y * 0.7)
        let vertices = [
            downtown, turn, beside(275, 466, 1, 0.45), beside(221, 514, 0.69, 0.72),
            beside(181, 555, 0.66, 0.78), beside(141, 583, 1, 0.52), approach,
            rapid ? dalyCity : sanJose,
        ]

        let start = stop("Steuart & Mission", downtown, .terminal)
        let end = rapid
            ? stop("Daly City", dalyCity, .terminal)
            : stop("Mission & San Jose", sanJose, .terminal)
        let shared = [stop("16th & Mission", x, 392), stop("24th & Mission", x, 451)]
        if rapid && c.selected.contains("14") {
            return Drawing(vertices: vertices, stops: [start] + shared + [end])
        }
        return Drawing(
            vertices: vertices,
            stops: [start, stop("Mission & 5th", c.missionStreet(at: 303))] + shared + [
                stop("Mission & 30th", 251, 494),
                stop("Mission & Silver", 215, 532),
                stop("Mission & Geneva", beside(181, 555, 0.66, 0.78)),
                end,
            ]
        )
    }

    private static func vanNess(corridors c: Corridors) -> Drawing {
        let d = c.missionGap
        let x = 275 - d
        // Ocean Avenue leaves Mission westward, ending beside the K at City College.
        let ocean = point(197.7 + 1.4 * (8.3 - d), 526)
        return Drawing(
            vertices: points([(244, 89), (244, 190), (259, 262), (259, 325)]) + [
                point(x, 348), point(x, 466 - 0.45 * d),
                point(221 - 0.69 * d, 514 - 0.72 * d), ocean, point(172, 526),
            ],
            stops: [
                stop("Van Ness & North Point", 244, 89, .terminal),
                stop("Van Ness & Union", 244, 132, .local),
                stop("Van Ness & Sutter", 250, 233, .local),
                stop("Van Ness", 259, 309),
                stop("16th & Mission", x, 392),
                stop("24th & Mission", x, 451),
                stop("Ocean & Mission", ocean),
                stop("City College", 172, 526, .terminal),
            ]
        )
    }

    private static func westPortal(_ id: String, corridors c: Corridors) -> Drawing {
        let vertices = [Metro.embarcadero, Metro.nWest.start, Metro.j.start] + Metro.twinPeaksBends
        let stops = c.marketStops(id, through: 207) + [
            stop("Forest Hill", 160, 427, .transfer),
            stop("West Portal", 132, 455, .transfer),
        ]

        if id == "L" {
            return Drawing(
                vertices: vertices + Metro.l.curve + points([(48, 472), (33, 487), (33, 519)]),
                stops: stops + [
                    stop("Taraval & 19th", 103, 472),
                    stop("Taraval & 30th", 80, 472, .local),
                    stop("Taraval & Sunset", 64, 472),
                    stop("Taraval & 46th", 33, 487, .local),
                    stop("SF Zoo", 33, 519, .terminal),
                ]
            )
        }

        let sharedVertices = vertices + [Metro.l.start]
        let sharedStops = stops + [stop("St. Francis Circle", 112, 475, .transfer)]
        if id == "K" {
            return Drawing(
                vertices: sharedVertices + Metro.k.curve + points([(128, 515), (165, 515), (173, 523), (173, 555)]),
                stops: sharedStops + [
                    stop("Ocean & Junipero Serra", 118, 515),
                    stop("Ocean & Miramar", 141, 515, .local),
                    stop("City College", 173, 526),
                    stop("Balboa Park", 173, 555, .terminal),
                ]
            )
        }
        return Drawing(
            vertices: sharedVertices + [Metro.k.start] + points([(88, 499), (88, 582), (106, 600), (120, 600), (165, 555)]),
            stops: sharedStops + [
                stop("Stonestown", 88, 534),
                stop("SF State", 88, 566),
                stop("Randolph & Arch", 107, 600, .local),
                stop("Ocean View", 141, 579),
                stop("Balboa Park", 165, 555, .terminal),
            ]
        )
    }

    private static func bart(_ c: Corridors) -> Drawing {
        Drawing(
            vertices: points([
                (103, 635), (141, 598), (141, 583), (181, 555),
                (221, 514), (275, 466), (275, 337),
            ]) + [c.market("BART", at: 273), c.market("BART", at: 345)],
            stops: [
                stop("Daly City", 103, 635, .terminal),
                stop("Balboa Park", 181, 555, .transfer),
                stop("Glen Park", 221, 514, .transfer),
                stop("24th & Mission", 275, 451),
                stop("16th & Mission", 275, 392, .transfer),
            ] + c.marketStops("BART", through: 282).reversed()
        )
    }

    private static func projectedVertices(_ pattern: Pattern, tolerance: CGFloat) -> [CGPoint] {
        let shape = pattern.shape.compactMap { row -> CGPoint? in
            guard row.count >= 2, row[0].isFinite, row[1].isFinite else { return nil }
            return project(lat: row[0], lon: row[1])
        }
        let source = shape.count > 1 ? shape : pattern.stops.map { project(lat: $0.lat, lon: $0.lon) }
        return simplify(source, tolerance: tolerance)
    }

    private static func projectedTrack(for line: Line, sharing regular: Line?) -> Track? {
        guard let pattern = line.patterns.first else { return nil }
        let stops = pattern.stops.map { project(lat: $0.lat, lon: $0.lon) }
        var vertices = projectedVertices(pattern, tolerance: line.id.hasSuffix("R") ? 4.5 : 3.5)
        guard vertices.count > 1 else { return nil }
        if let regularPattern = regular?.patterns.first {
            let candidate = projectedVertices(regularPattern, tolerance: 3.5)
            if let start = candidate.first, let end = candidate.last,
               distance(start, vertices[0]) < 7, distance(end, vertices[vertices.count - 1]) < 7,
               vertices.allSatisfy({ nearestPoint(to: $0, on: candidate).distance < 5.5 }),
               candidate.allSatisfy({ nearestPoint(to: $0, on: vertices).distance < 5.5 }) {
                vertices = candidate
            }
        }
        let anchors = zip(pattern.stops.indices, stops).map { index, location in
            let terminal = index == 0 || index == stops.count - 1
            return stop(pattern.stops[index].name, location, terminal ? .terminal : .local)
        }
        return Drawing(vertices: vertices, stops: anchors).track(for: line, orientFromFeed: false)
    }
}

private enum Metro {
    static let embarcadero = point(345, 223)
    static let nEast = Junction(from: embarcadero, via: point(355, 213), toward: point(375, 233))
    static let nWest = Junction(from: embarcadero, via: point(256, 312), toward: point(205, 312))
    static let j = Junction(from: embarcadero, via: point(241, 327), toward: point(241, 490))
    static let twinPeaksBends = points([(195, 373), (195 - 19 / sqrt(2), 392 + 19 / sqrt(2))])
    static let l = Junction(from: point(132, 455), via: point(115, 472), toward: point(48, 472))
    static let k = Junction(from: point(112, 475), via: point(100, 487), toward: point(128, 515))

    struct Junction {
        let curve: [CGPoint]
        var start: CGPoint { curve[0] }

        // Start the turn exactly on the trunk, with the trunk's tangent.
        // Sampling in small steps keeps Track's corner rounding from cutting
        // the shared endpoint away differently on the branch and trunk.
        init(from a: CGPoint, via b: CGPoint, toward c: CGPoint) {
            let incoming = point((a.x - b.x) / distance(a, b), (a.y - b.y) / distance(a, b))
            let outgoing = point((c.x - b.x) / distance(b, c), (c.y - b.y) / distance(b, c))
            let turn = acos(max(-1, min(1, -incoming.x * outgoing.x - incoming.y * outgoing.y)))
            let cut = min(8, 7 * tan(turn / 2))
            curve = (0...16).map { step in
                let t = CGFloat(step) / 16
                let u = 1 - t
                return point(
                    b.x + cut * (incoming.x * u * u + outgoing.x * t * t),
                    b.y + cut * (incoming.y * u * u + outgoing.y * t * t)
                )
            }
        }
    }
}

struct SharedCorridor {
    let points: [CGPoint]
    let routeIDs: [String]

    /// Only sections with multiple selected routes need shared ink. Draw the
    /// returned branches in their route colors; other tracks use their full path.
    static func layout(on tracks: [Track]) -> (corridors: [SharedCorridor], branches: [String: [[CGPoint]]]) {
        let sections: [(start: CGPoint, end: CGPoint, routes: [String])] = [
            (Metro.embarcadero, Metro.nWest.start, ["J", "K", "L", "M", "N"]),
            (Metro.nWest.start, Metro.j.start, ["J", "K", "L", "M"]),
            (Metro.j.start, Metro.l.start, ["K", "L", "M"]),
            (Metro.l.start, Metro.k.start, ["K", "M"]),
        ]
        let byID = Dictionary(tracks.map { ($0.line.id, $0) }, uniquingKeysWith: { first, _ in first })
        var corridors: [SharedCorridor] = []
        var covered: [String: ClosedRange<Int>] = [:]

        for section in sections {
            let members = section.routes.compactMap { id -> (track: Track, start: Int, end: Int)? in
                guard let track = byID[id],
                      let start = track.points.firstIndex(of: section.start),
                      let end = track.points.firstIndex(of: section.end)
                else { return nil }
                return (track, start, end)
            }
            guard members.count > 1, let first = members.first else { continue }
            let sampled = first.start < first.end
                ? Array(first.track.points[first.start...first.end])
                : Array(first.track.points[first.end...first.start].reversed())
            let routeIDs = members.map { $0.track.line.id }
            if let previous = corridors.last, previous.routeIDs == routeIDs, previous.points.last == sampled.first {
                corridors[corridors.count - 1] = SharedCorridor(
                    points: previous.points + sampled.dropFirst(), routeIDs: routeIDs
                )
            } else {
                corridors.append(SharedCorridor(points: sampled, routeIDs: routeIDs))
            }

            // Shared sections always form a contiguous span for any member:
            // the participating routes only peel off as we head southwest.
            for member in members {
                let id = member.track.line.id
                let lower = min(member.start, member.end)
                let upper = max(member.start, member.end)
                let existing = covered[id] ?? lower...upper
                covered[id] = min(lower, existing.lowerBound)...max(upper, existing.upperBound)
            }
        }

        var branches: [String: [[CGPoint]]] = [:]
        for (id, range) in covered {
            guard let path = byID[id]?.points else { continue }
            var pieces: [[CGPoint]] = []
            if range.lowerBound > 0 { pieces.append(Array(path[...range.lowerBound])) }
            if range.upperBound < path.count - 1 { pieces.append(Array(path[range.upperBound...])) }
            branches[id] = pieces
        }
        return (corridors, branches)
    }
}
