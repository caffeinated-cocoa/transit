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

    // The streetcar has its own lane. BART occupies the south-east edge of
    // Market, and the order of the Metro lanes follows the branch topology.
    private struct Corridors {
        let selected: Set<String>
        private let pitch: CGFloat = 8.3
        private let marketOrder = ["N", "F", "L", "M", "K", "J", "BART"]

        private func offset(_ id: String, among order: [String]) -> CGFloat {
            let active = order.filter(selected.contains)
            guard let index = active.firstIndex(of: id) else { return 0 }
            return (CGFloat(index) - CGFloat(active.count - 1) / 2) * pitch
        }

        func market(_ id: String, at x: CGFloat) -> CGPoint {
            let shift = offset(id, among: marketOrder) / sqrt(2)
            return point(x + shift, 568 - x + shift)
        }

        func tunnel(_ id: String, at x: CGFloat, _ y: CGFloat) -> CGPoint {
            let shift = offset(id, among: ["L", "M", "K"]) / sqrt(2)
            return point(x + shift, y + shift)
        }

        func sloat(_ id: String, at x: CGFloat, _ y: CGFloat) -> CGPoint {
            let shift = offset(id, among: ["M", "K"]) / sqrt(2)
            return point(x + shift, y + shift)
        }

        // Mission Street stays one lane outside whatever occupies Market, so
        // adding its buses never moves the Metro or BART lanes.
        func missionStreet(at x: CGFloat) -> CGPoint {
            let lanes = marketOrder.filter(selected.contains).count
            let shift = CGFloat(max(lanes + 1, 2)) / 2 * pitch / sqrt(2)
            return point(x + shift, 568 - x + shift)
        }

        // Signed distance from BART's curated path for the buses above it:
        // the 49 runs on the west side and the 14 on the east, never crossing.
        var missionGap: CGFloat { selected.contains("BART") ? pitch : pitch / 2 }

        func subway(_ id: String, through lastX: CGFloat) -> [MapStop] {
            let stations: [(String, CGFloat)] = [
                ("Embarcadero", 345), ("Montgomery", 324), ("Powell", 303),
                ("Civic Center", 282), ("Van Ness", 259), ("Church", 231), ("Castro", 207),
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
                MapStop(name: $0.name, point: nearestPoint(to: $0.point, on: path).point, kind: $0.kind)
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
                    (214, 92), (214, 299), (225, 320), (225, 374),
                    (243, 392), (354, 392), (374, 372), (374, 350), (363, 339),
                ]),
                stops: [
                    stop("Marina", 214, 92, .terminal),
                    stop("Lombard", 214, 123, .local),
                    stop("Pacific Heights", 214, 167),
                    stop("Japantown", 214, 237),
                    stop("Fillmore & Hayes", 214, 281, .local),
                    stop("Duboce", 223, 316, .transfer),
                    stop("Church", 225, 331, .transfer),
                    stop("16th & Church", 233, 382, .transfer),
                    stop("16th & Mission", 277, 392, .transfer),
                    stop("Potrero", 319, 392),
                    stop("Chase Center", 374, 366, .transfer),
                    stop("Mission Bay", 363, 339, .terminal),
                ]
            )
        case "24":
            return Drawing(
                vertices: points([
                    (230, 167), (187, 167), (187, 306), (200, 319), (200, 444),
                    (215, 459), (215, 470), (245, 500), (309, 500), (328, 481), (375, 481),
                ]),
                stops: [
                    stop("Jackson & Webster", 230, 167, .terminal),
                    stop("Pacific Heights", 214, 167, .transfer),
                    stop("Divisadero & California", 187, 203, .local),
                    stop("Divisadero & Geary", 187, 242),
                    stop("Divisadero & Hayes", 187, 279, .local),
                    stop("Divisadero & Haight", 187, 303),
                    stop("Castro", 200, 354, .transfer),
                    stop("Castro & 24th", 200, 425),
                    stop("Noe Valley", 215, 469, .local),
                    stop("30th & Church", 248, 500, .transfer),
                    stop("Cortland", 273, 500),
                    stop("Bayshore", 310, 499, .local),
                    stop("Palou", 375, 481, .terminal),
                ]
            )
        case "F":
            return Drawing(
                vertices: points([
                    (270, 87), (295, 87), (312, 104), (330, 143), (337, 170),
                    (351, 195), (354, 211),
                ]) + [c.market(id, at: 345), c.market(id, at: 207)],
                stops: [
                    stop("Fisherman’s Wharf", 270, 87, .terminal),
                    stop("Pier 39", 306, 98),
                    stop("Pier 27", 331, 149, .local),
                    stop("Broadway", 343, 180, .local),
                    stop("Ferry Building", 354, 207),
                ] + c.subway(id, through: 231) + [stop("Castro", c.market(id, at: 207), .terminal)]
            )
        case "J":
            return Drawing(
                vertices: [c.market(id, at: 345), c.market(id, at: 232)] + points([
                    (238, 360), (238, 402), (245, 413), (245, 451), (239, 460),
                    (239, 486), (254, 501), (254, 512), (217, 549), (192, 552),
                ]),
                stops: c.subway(id, through: 231).map { station in
                    station.name == "Church"
                        ? stop("Church", c.market(id, at: 232), .transfer)
                        : station
                } + [
                    stop("16th & Church", 238, 382, .transfer),
                    stop("Dolores Park", 240, 407),
                    stop("Church & 24th", 245, 433),
                    stop("Church & 28th", 239, 473, .local),
                    stop("30th & Church", 248, 495, .transfer),
                    stop("Glen Park", 248, 518, .transfer),
                    stop("Balboa Park", 192, 552, .terminal),
                ]
            )
        case "K", "L", "M":
            return westPortal(id, corridors: c)
        case "N":
            return Drawing(
                vertices: points([
                    (350, 300), (366, 284), (375, 265), (375, 240), (361, 220),
                ]) + [c.market(id, at: 351), c.market(id, at: 242)] + points([
                    (211, 320), (187, 344), (169, 344), (137, 376), (29, 376),
                ]),
                stops: [
                    stop("4th & King", 350, 300, .terminal),
                    stop("Oracle Park", 368, 280),
                    stop("Brannan", 375, 263, .local),
                    stop("Folsom", 371, 235, .local),
                ] + c.subway(id, through: 242) + [
                    stop("Duboce", 224, 320, .transfer),
                    stop("Duboce Park", 204, 327, .local),
                    stop("Cole Valley", 187, 344),
                    stop("Inner Sunset", 150, 362),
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
        let forestHill = c.tunnel(id, at: 160, 425)
        let portal = c.tunnel(id, at: 132, 455)
        let vertices = [
            c.market(id, at: 345), c.market(id, at: 207), c.tunnel(id, at: 185, 383),
            c.tunnel(id, at: 185, 400), portal,
        ]
        let stops = c.subway(id, through: 207) + [
            stop("Forest Hill", forestHill, .transfer),
            stop("West Portal", portal, .transfer),
        ]

        if id == "L" {
            return Drawing(
                vertices: vertices + points([(116, 457), (102, 472), (47, 472), (33, 487), (33, 511), (27, 519)]),
                stops: stops + [
                    stop("Taraval & 19th", 103, 472),
                    stop("Taraval & 30th", 80, 472, .local),
                    stop("Taraval & Sunset", 64, 472),
                    stop("Taraval & 46th", 33, 487, .local),
                    stop("SF Zoo", 27, 519, .terminal),
                ]
            )
        }

        let sloat = c.sloat(id, at: 111, 483)
        let branch = c.sloat(id, at: 99, 495)
        let sharedVertices = vertices + [sloat, branch]
        let sharedStops = stops + [stop("St. Francis Circle", sloat, .transfer)]
        if id == "K" {
            return Drawing(
                vertices: sharedVertices + points([(118, 515), (165, 515), (173, 523), (173, 553)]),
                stops: sharedStops + [
                    stop("Ocean & Junipero Serra", 118, 515),
                    stop("Ocean & Miramar", 141, 515, .local),
                    stop("City College", 168, 518),
                    stop("Balboa Park", 173, 553, .terminal),
                ]
            )
        }
        return Drawing(
            vertices: sharedVertices + points([(88, 514), (88, 582), (106, 600), (121, 600), (136, 579), (168, 565)]),
            stops: sharedStops + [
                stop("Stonestown", 88, 534),
                stop("SF State", 88, 566),
                stop("Randolph & Arch", 107, 600, .local),
                stop("Ocean View", 137, 579),
                stop("Balboa Park", 168, 565, .terminal),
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
            ] + c.subway("BART", through: 282).reversed()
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
