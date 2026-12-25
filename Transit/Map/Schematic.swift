import CoreGraphics
import Foundation

struct Schematic {
    static let artworkSize = CGSize(width: 660, height: 700)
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
            if let drawing = Self.drawing(for: line.id, corridors: corridors) ?? Self.drawn[line.id] {
                return drawing.track(for: line)
            }
            let regular = line.id.hasSuffix("R") ? lines.first { $0.id == line.id.dropLast() } : nil
            return Self.projectedTrack(for: line, sharing: regular)
        }
    }

    // The Market subway stays put when routes are toggled. The surface
    // streetcar and BART run on either side, with Mission Street further east.
    // Along Market, x + y = 710 and 22 pt separates neighbouring lanes.
    private struct Corridors {
        let selected: Set<String>

        private func marketShift(_ id: String) -> CGFloat {
            switch id {
            case "F": return -22 / sqrt(2)
            case "BART": return 22 / sqrt(2)
            default: return 0
            }
        }

        func market(_ id: String, at x: CGFloat) -> CGPoint {
            let shift = marketShift(id)
            return point(x + shift, 710 - x + shift)
        }

        func market(_ id: String, crossingX x: CGFloat) -> CGPoint {
            point(x, 710 + 2 * marketShift(id) - x)
        }

        func missionStreet(at x: CGFloat) -> CGPoint {
            let shift: CGFloat = 29
            return point(x + shift, 710 - x + shift)
        }

        // Distance from BART's vertical run to the buses beside it: Van Ness comes down
        // west of it, and Mission Street, with the 14 and 49, runs east.
        var missionGap: CGFloat { 20 }

        func marketStops(_ id: String, through lastX: CGFloat) -> [MapStop] {
            let stations: [(String, CGFloat)] = [
                ("Embarcadero", 522), ("Montgomery", 490), ("Powell", 457.5),
                ("Civic Center", 432.5), ("Van Ness", 405), ("Church", 356), ("Castro", 280),
            ]
            return stations.filter { $0.1 >= lastX }.map { name, x in
                let subwayTerminal = name == "Embarcadero" && ["J", "K", "L", "M"].contains(id)
                return stop(name, market(id, at: x), subwayTerminal ? .terminal : .transfer)
            }
        }
    }

    struct Drawing {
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
                    // Crosses Market squarely, at Church Station.
                    (310, 135), (310, 390), (334, Grid.sixteenth), (511, Grid.sixteenth), (525, 400), (525, 368),
                ]),
                stops: [
                    stop("Marina", 310, 135, .terminal),
                    stop("Lombard", 310, 165, .local),
                    stop("Pacific Heights", 310, 205),
                    stop("Japantown", 310, 250),
                    stop("Fillmore & Hayes", 310, 275, .local),
                    stop("Duboce", 310, 320, .transfer),
                    stop("Church & 14th", 310, 378, .local),
                    stop("16th & Church", 345, Grid.sixteenth, .transfer),
                    stop("16th & Mission", 400, Grid.sixteenth, .transfer),
                    stop("Potrero", 462, Grid.sixteenth),
                    stop("Chase Center", 525, 393, .transfer),
                    stop("Mission Bay", 525, 368, .terminal),
                ]
            )
        case "24":
            return Drawing(
                vertices: points([
                    (342, 205), (269, 205), (269, 535), (314, 580), (500, 580), (520, 560),
                ]),
                stops: [
                    stop("Jackson & Webster", 342, 205, .terminal),
                    stop("Pacific Heights", 310, 205, .transfer),
                    stop("Divisadero & California", 269, 227, .local),
                    stop("Divisadero & Geary", 269, 250),
                    stop("Divisadero & Hayes", 269, 275, .local),
                    stop("Divisadero & Haight", 269, 300),
                    stop("Castro", 269, 419.4, .transfer),
                    stop("Castro & 24th", 269, 512),
                    stop("Noe Valley", 292, 558, .local),
                    stop("30th & Church", 345, 580, .transfer),
                    stop("Cortland", 436, 580),
                    stop("Bayshore", 478, 580, .local),
                    stop("Palou", 520, 560, .terminal),
                ]
            )
        case "F":
            return Drawing(
                vertices: northWaterfront + [c.market(id, at: 280)],
                stops: [
                    stop("Fisherman’s Wharf", 370, 90, .terminal),
                    stop("Pier 39", 428, 90),
                    stop("Pier 27", 502, 111, .local),
                    stop("Broadway", 521.7, 132.7, .local),
                    stop("Ferry Building", c.market(id, crossingX: 522), .local),
                ] + c.marketStops(id, through: 356) + [stop("Castro", c.market(id, at: 280), .terminal)]
            )
        case "J":
            return Drawing(
                vertices: [Metro.embarcadero, Metro.nWest.start] + Metro.j.curve + points([
                    (345, 580), (304, 621),
                ]),
                stops: c.marketStops(id, through: 356) + [
                    stop("16th & Church", 345, Grid.sixteenth, .transfer),
                    stop("Dolores Park", 345, 494),
                    stop("Church & 24th", 345, 524),
                    stop("Church & 28th", 345, 553, .local),
                    stop("30th & Church", 345, 580, .transfer),
                    stop("Glen Park", 325, 600, .transfer),
                    stop("Balboa Park", 304, 621, .terminal),
                ]
            )
        case "K", "L", "M":
            return westPortal(id, corridors: c)
        case "N":
            return Drawing(
                vertices: [point(505, 351)] + southWaterfront.dropFirst().reversed() + Array(Metro.nEast.curve.reversed()) + [Metro.embarcadero] + Metro.nWest.curve + points([
                    (296, 320), (188, 428), (48, 428),
                ]),
                stops: [
                    stop("4th & King", 505, 351, .terminal),
                    stop("Oracle Park", 550, 306),
                    stop("Brannan", 561, 279, .local),
                    stop("Folsom", 561, 245, .local),
                ] + c.marketStops(id, through: 405) + [
                    stop("Duboce", 310, 320, .transfer),
                    stop("Duboce Park", 284, 332, .local),
                    stop("Cole Valley", 247, 369),
                    stop("Inner Sunset", 188, Grid.judah),
                    stop("Judah & 19th", Grid.nineteenthAve, 428),
                    stop("Sunset Blvd", Grid.sunset, 428),
                    stop("Judah & 43rd", 70, 428, .local),
                    stop("Ocean Beach", 48, 428, .terminal),
                ]
            )
        case "T":
            return Drawing(
                vertices: points([
                    (470, 682), (470, 640), (520, 590), (520, 525), (545, 500),
                    (545, 340), (505, 300), (432, 227), (432, 182),
                ]),
                stops: [
                    stop("Sunnydale", 470, 682, .terminal),
                    stop("Le Conte", 480, 630, .local),
                    stop("Carroll", 500, 610),
                    stop("Williams", 520, 588, .local),
                    stop("Palou", 520, 560, .transfer),
                    stop("Evans", 532, 513),
                    stop("Marin", 545, 488, .local),
                    stop("Dogpatch", 545, 458),
                    stop("Chase Center", 545, 393, .transfer),
                    stop("Mission Rock", 545, 364, .local),
                    stop("4th & King", 530.5, 325.5, .transfer),
                    stop("Yerba Buena", 490, 285),
                    stop("Powell", 470.6, 265.6, .transfer),
                    stop("Chinatown", 432, 182, .terminal),
                ]
            )
        case "CT":
            return Drawing(
                vertices: points([(496, 940), (496, 914), (482, 900), (482, 732), (440, 690), (440, 640), (505, 575), (505, 365)]),
                stops: [
                    stop("Millbrae", 496, 940, .terminal),
                    stop("San Bruno", 482, 830, .station),
                    stop("South San Francisco", 482, 764, .station),
                    stop("Bayshore Caltrain", 440, 668, .transfer),
                    stop("22nd Street", 505, 520),
                    stop("4th & King", 505, 365, .terminal),
                ]
            )
        default:
            return nil
        }
    }

    /// Rails beside the Embarcadero, in a few straight runs with gentle corners rather than every bend
    /// of the shore: Fisherman's Wharf to the Ferry Building, then the Ferry Building to the ballpark.
    static let northWaterfront = soften(points([(370, 90), (481, 90), (526, 135), (526, 152.9)]), radius: 24)
    static let southWaterfront = soften(points([(540, 170), (561, 191), (561, 295)]), radius: 14)

    // The local and Rapid share one line. When both are selected, only the
    // local contributes ordinary stops; the Rapid adds its tail to Daly City.
    private static func mission(_ id: String, corridors c: Corridors) -> Drawing {
        let d = c.missionGap
        let rapid = id == "14R"
        let downtown = c.missionStreet(at: 501)
        // Where Mission Street turns south from its course alongside Market.
        let x = 400 + d
        let turn = point(x, downtown.y + downtown.x - x)
        // South of Bernal it runs southwest, beside BART, along x + y = k.
        let k = 960 + 1.4 * d
        func southwest(_ y: CGFloat) -> CGPoint { point(k - y, y) }
        let dalyCity = southwest(694)
        let sanJose = southwest(668)
        let vertices = [downtown, turn, point(x, k - x), rapid ? dalyCity : sanJose]

        let start = stop("Steuart & Mission", downtown, .terminal)
        let end = rapid
            ? stop("Daly City", dalyCity, .terminal)
            : stop("Mission & San Jose", sanJose, .terminal)
        let shared = [stop("16th & Mission", x, Grid.sixteenth), stop("24th & Mission", x, 520)]
        if rapid && c.selected.contains("14") {
            return Drawing(vertices: vertices, stops: [start] + shared + [end])
        }
        return Drawing(
            vertices: vertices,
            stops: [start, stop("Mission & 5th", c.missionStreet(at: 455))] + shared + [
                stop("Mission & 30th", southwest(578)),
                stop("Mission & Silver", southwest(610)),
                stop("Mission & Geneva", southwest(642)),
                end,
            ]
        )
    }

    private static func vanNess(corridors c: Corridors) -> Drawing {
        let x = 400 - c.missionGap, mission = 400 + c.missionGap
        // South of Bernal Mission runs southwest, along x + y = k, as the 14 does.
        let k = 960 + 1.4 * c.missionGap
        // Ocean Avenue leaves Mission westward, ending beside the K at City College.
        let ocean = point(k - Grid.ocean, Grid.ocean)
        return Drawing(
            // Off Van Ness and onto Mission below Market, to run beside the 14.
            vertices: [point(x, 125), point(x, 345), point(mission, 385), point(mission, k - mission), ocean, point(280, Grid.ocean)],
            stops: [
                stop("Van Ness & North Point", x, 125, .terminal),
                stop("Van Ness & Union", x, Grid.union, .local),
                stop("Van Ness & Sutter", x, 242, .local),
                stop("Van Ness", x, 316),
                stop("16th & Mission", mission, Grid.sixteenth),
                stop("24th & Mission", mission, 520),
                stop("Ocean & Mission", ocean),
                stop("City College", 280, Grid.ocean, .terminal),
            ]
        )
    }

    private static func westPortal(_ id: String, corridors c: Corridors) -> Drawing {
        let vertices = [Metro.embarcadero, Metro.nWest.start, Metro.j.start]
        let stops = c.marketStops(id, through: 280) + [
            stop("Forest Hill", 229, 481, .transfer),
            stop("West Portal", 190, 520, .transfer),
        ]

        if id == "L" {
            return Drawing(
                vertices: vertices + Metro.l.curve + points([(66, 534), (50, 550), (50, Grid.silver)]),
                stops: stops + [
                    stop("Taraval & 19th", Grid.nineteenthAve, 534),
                                        stop("Taraval & Sunset", Grid.sunset, 534),
                    stop("Taraval & 46th", 50, 560, .local),
                    stop("SF Zoo", 50, Grid.silver, .terminal),
                ]
            )
        }

        let sharedVertices = vertices + [Metro.l.start]
        let sharedStops = stops + [stop("St. Francis Circle", 158, 552, .transfer)]
        if id == "K" {
            return Drawing(
                vertices: sharedVertices + Metro.k.curve + points([(172, 590), (258, 590), (289, 621), (304, 621)]),
                stops: sharedStops + [
                    stop("Ocean & Junipero Serra", 180, 590),
                    stop("Ocean & Miramar", 218, 590, .local),
                    stop("City College", 280, Grid.ocean),
                    stop("Balboa Park", 304, 621, .terminal),
                ]
            )
        }
        return Drawing(
            vertices: sharedVertices + [Metro.k.start] + points([(120, 590), (120, 650), (138, 668), (257, 668), (304, 621)]),
            stops: sharedStops + [
                stop("Stonestown", 120, Grid.silver),
                stop("SF State", 120, Grid.holloway),
                stop("Randolph & Arch", 153, 668, .local),
                stop("Ocean View", 195, 668),
                stop("Balboa Park", 304, 621, .terminal),
            ]
        )
    }

    private static func bart(_ c: Corridors) -> Drawing {
        // South of Bernal BART runs straight southwest, along x + y = 960. It and Caltrain
        // are the only lines drawn beyond the city.
        let westOakland = point(672, c.market("BART", at: 522).y)
        return Drawing(
            vertices: points([(518, 940), (518, 860), (376, 860), (250, 734), (250, 710), (400, 560)])
                + [c.market("BART", crossingX: 400), c.market("BART", at: 522), westOakland],
            stops: [
                stop("Millbrae", 518, 940, .terminal),
                stop("SFO", 518, 884, .transfer),
                stop("San Bruno", 350, 834, .station),
                stop("South San Francisco", 310, 794, .station),
                stop("Colma", 270, 754, .station),
                stop("Daly City", 266, 694, .terminal),
                stop("Balboa Park", 321.5, 638.5, .transfer),
                stop("Glen Park", 360, 600, .transfer),
                stop("24th & Mission", 400, 520),
                stop("16th & Mission", 400, Grid.sixteenth, .transfer),
            ] + c.marketStops("BART", through: 430).reversed() + [stop("West Oakland", westOakland, .terminal)]
        )
    }

    /// The favorites, drawn above.
    static let first: Set = ["14", "14R", "22", "24", "49", "BART", "CT", "F", "J", "K", "L", "M", "N", "T"]

    /// The rest, in a file for each part of the city. See `Grid` for the streets.
    static let drawn = [
        richmond, fulton, park, sunset, southwest, hills, cable, north, bayshore, mission, southeast, owls,
    ]
        .reduce(into: [String: Drawing]()) { $0.merge($1) { first, _ in first } }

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
    static let embarcadero = point(522, 188)
    static let nEast = Junction(from: embarcadero, via: point(540, 170), toward: point(552, 182))
    static let nWest = Junction(at: point(405, 305), via: point(390, 320), toward: point(296, 320))
    static let j = Junction(at: point(356, 354), via: point(345, 365), toward: point(345, 500))
    static let l = Junction(at: point(190, 520), via: point(176, 534), toward: point(66, 534))
    static let k = Junction(at: point(158, 552), via: point(146, 564), toward: point(172, 590))

    struct Junction {
        let curve: [CGPoint]
        var start: CGPoint { curve[0] }

        // Start the turn exactly on the trunk, with the trunk's tangent.
        // Sampling in small steps keeps Track's corner rounding from cutting
        // the shared endpoint away differently on the branch and trunk.
        init(from a: CGPoint, via b: CGPoint, toward c: CGPoint) {
            self.init(from: a, via: b, toward: c, cut: nil)
        }

        /// A branch that leaves the trunk right at a station, so its end sits under the marker.
        init(at station: CGPoint, via b: CGPoint, toward c: CGPoint) {
            self.init(from: station, via: b, toward: c, cut: distance(station, b))
        }

        private init(from a: CGPoint, via b: CGPoint, toward c: CGPoint, cut wanted: CGFloat?) {
            let incoming = point((a.x - b.x) / distance(a, b), (a.y - b.y) / distance(a, b))
            let outgoing = point((c.x - b.x) / distance(b, c), (c.y - b.y) / distance(b, c))
            let turn = acos(max(-1, min(1, -incoming.x * outgoing.x - incoming.y * outgoing.y)))
            let cut = wanted ?? min(8, 7 * tan(turn / 2))
            curve = (0...16).map { step in
                if step == 0, wanted != nil { return a }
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

    /// Where each line leaves the Market Street Subway, from its downtown end.
    static let start = Metro.embarcadero
    static let departures: [(line: String, point: CGPoint)] = [
        ("N", Metro.nWest.start), ("J", Metro.j.start), ("L", Metro.l.start), ("M", Metro.k.start),
    ]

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
