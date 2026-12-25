import CoreGraphics
import Foundation

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    CGPoint(x: x, y: y)
}

func points(_ coordinates: [(CGFloat, CGFloat)]) -> [CGPoint] {
    coordinates.map { point($0.0, $0.1) }
}

func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
}

func stop(_ name: String, _ point: CGPoint, _ kind: StopKind = .station) -> MapStop {
    MapStop(name: name, point: point, kind: kind)
}

func stop(_ name: String, _ x: CGFloat, _ y: CGFloat, _ kind: StopKind = .station) -> MapStop {
    stop(name, point(x, y), kind)
}

private func nearestPoint(to target: CGPoint, between a: CGPoint, and b: CGPoint) -> CGPoint {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lengthSquared = dx * dx + dy * dy
    guard lengthSquared > 0 else { return a }
    let fraction = max(0, min(1, ((target.x - a.x) * dx + (target.y - a.y) * dy) / lengthSquared))
    return point(a.x + fraction * dx, a.y + fraction * dy)
}

func nearestPoint(to target: CGPoint, on path: [CGPoint]) -> (point: CGPoint, distance: CGFloat) {
    var nearest = path.first ?? target
    var separation = distance(target, nearest)
    for (start, end) in zip(path, path.dropFirst()) {
        let candidate = nearestPoint(to: target, between: start, and: end)
        let gap = distance(target, candidate)
        if gap < separation {
            nearest = candidate
            separation = gap
        }
    }
    return (nearest, separation)
}

// Ramer–Douglas–Peucker simplification retains significant bends and the
// endpoints while removing the small deviations in a recorded road shape.
func simplify(_ vertices: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
    guard vertices.count > 2 else { return vertices }
    var retained: Set<Int> = [0, vertices.count - 1]
    var pending = [(0, vertices.count - 1)]
    while let (first, last) = pending.popLast() {
        var farthest = tolerance
        var split: Int?
        for i in (first + 1)..<last {
            let projected = nearestPoint(to: vertices[i], between: vertices[first], and: vertices[last])
            let deviation = distance(projected, vertices[i])
            if deviation > farthest {
                farthest = deviation
                split = i
            }
        }
        if let split {
            retained.insert(split)
            pending.append((first, split))
            pending.append((split, last))
        }
    }
    return retained.sorted().map { vertices[$0] }
}

// Rounds each corner of a hand-drawn outline with a short curve. Unlike a
// spline it never overshoots, however uneven the spacing of the points.
func soften(_ vertices: [CGPoint], radius: CGFloat = 28, closed: Bool = false) -> [CGPoint] {
    guard vertices.count > 2 else { return vertices }
    var result: [CGPoint] = []
    for index in vertices.indices {
        let corner = vertices[index]
        if !closed, index == 0 || index == vertices.count - 1 {
            result.append(corner)
            continue
        }
        func toward(_ other: CGPoint) -> CGPoint {
            let length = distance(corner, other)
            guard length > 0 else { return corner }
            let t = min(radius, length * 0.45) / length
            return point(corner.x + (other.x - corner.x) * t, corner.y + (other.y - corner.y) * t)
        }
        let start = toward(vertices[(index + vertices.count - 1) % vertices.count])
        let end = toward(vertices[(index + 1) % vertices.count])
        for step in 0...5 {
            let t = CGFloat(step) / 5, u = 1 - t
            result.append(point(u * u * start.x + 2 * u * t * corner.x + t * t * end.x,
                                u * u * start.y + 2 * u * t * corner.y + t * t * end.y))
        }
    }
    return result
}

struct Street {
    let name: String
    let points: [CGPoint]
    let major: Bool

    init(_ name: String, _ coordinates: [(CGFloat, CGFloat)], major: Bool = false) {
        self.name = name
        points = soften(coordinates.map { CGPoint(x: $0.0, y: $0.1) }, radius: 11)
        self.major = major
    }

    /// A road with its curves already drawn, such as one along the shore.
    init(_ name: String, _ points: [CGPoint], major: Bool = false) {
        self.name = name
        self.points = points
        self.major = major
    }
}

extension Schematic {
    /// Faint orientation streets. Where a curated line runs along one, the
    /// street is that line's own geometry. They never depend on the selection.
    /// Each ends at the water or on another street, never in the middle of nowhere.
    static let streets: [Street] = [
        Street("Market St", [(269, 441), (551.6, 158.4)], major: true),
        Street("Mission St", [(567.4, 200.6), (420, 348), (420, 568), (294, 694)], major: true),
        Street("Geary Blvd", [(33.4, 250), (460, 250)], major: true),
        Street("Great Highway", inland(greatHighway, -2), major: true),
        Street("Divisadero St", [(269, 165), (269, 441)], major: true),
        Street("Van Ness Ave", [(380, 72), (380, 330)], major: true),
        Street("Lombard St", [(166, 111), (220, 165), (380, 165)], major: true),
        Street("19th Ave", [(177, 98), (152, 125), (152, 340), (120, 372), (120, 650), (164, 694), (294, 694)], major: true),
        Street("The Embarcadero", inland(embarcadero, 2) + [point(530.5, 325.5)], major: true),
        Street("3rd St", [(457.5, 252.5), (545, 340), (545, 500), (520, 525), (520, 590), (466, 644)], major: true),
        Street("Castro St", [(269, 441), (269, 569), (344, 644)], major: true),
        Street("Geneva Ave", [(466, 644), (344, 644)], major: true),
        Street("Portola Dr", [(176, 534), (269, 441)]),
        Street("24th St", [(269, 520), (525, 520)]),
        Street("16th St", [(296, 414), (545, 414)]),
        Street("Fillmore St", [(310, 165), (310, 300)]),
        Street("Church St", [(345, 365), (345, 643)]),
        Street("Haight St", [(229, 350), (229, 300), (410, 300)]),
        Street("Judah St", [(30.2, 428), (188, 428), (229, 387), (229, 350)]),
        Street("Taraval St", [(28.6, 534), (176, 534)]),
        Street("Ocean Ave", [(120, 590), (258, 590), (280, 612), (376, 612)]),
        Street("Columbus Ave", [(491, 219), (380, 108)]),
    ]

    /// The city and the peninsula below it, down around the foot of the bay.
    /// San Francisco's own shore is drawn point for point.
    static let coast: [CGPoint] = oceanShore + citysShore + bayShore

    /// Santa Cruz north past Half Moon Bay and Pacifica.
    private static let oceanShore = soften(points([
        (4000, 8000), (2200, 4600), (1150, 2750), (760, 2320), (420, 2080), (250, 1800),
        (150, 1610), (92, 1460), (50, 1330), (34, 1200), (4, 1105), (14, 1048), (30, 1010),
        (6, 978), (-34, 992), (-30, 950), (-6, 900), (-14, 862), (16, 832), (40, 806),
        (22, 786), (16, 752), (30, 712), (30, 660),
    ]), radius: 24)

    /// Moves a shore sideways, to the right of its direction, so that a road's outer edge meets the water.
    private static func inland(_ shore: [CGPoint], _ amount: CGFloat) -> [CGPoint] {
        shore.indices.map { index in
            let a = shore[max(index - 1, 0)], b = shore[min(index + 1, shore.count - 1)]
            let length = max(distance(a, b), 0.001)
            return point(shore[index].x - (b.y - a.y) / length * amount, shore[index].y + (b.x - a.x) / length * amount)
        }
    }

    /// The Embarcadero is the city's edge from Fisherman's Wharf to the ballpark.
    private static let embarcadero = soften(points([
        (380, 69.7), (400, 68), (446, 76), (478, 84), (500, 96), (532, 128), (546, 150), (567, 171),
        (570, 200), (573, 222), (573, 282),
    ]), radius: 11)

    /// So is the Great Highway along Ocean Beach, before it turns inland below Lake Merced.
    private static let greatHighway = points([(31, 250), (32, 262), (26, 340), (28, 440), (26, 560), (30, 660)])
        + soften(points([(30, 668), (30, 674), (52, 696), (200, 696)]), radius: 11)

    private static let citysShore = points([
        (26, 560), (28, 440), (26, 340), (32, 262),
        (30, 232), (44, 214), (72, 210), (96, 218), (112, 196), (130, 168),
        (146, 128), (160, 104), (176, 96), (192, 108), (226, 116), (270, 112),
        (296, 100), (318, 104), (332, 88), (352, 72),
    ]) + embarcadero + points([
        (573, 292), (586, 318), (572, 338), (560, 348), (553, 353),
        (553, 359), (566, 361), (568, 374), (562, 430), (572, 460), (594, 468),
        (592, 476), (582, 478), (594, 486), (590, 498), (564, 503), (562, 516),
        (553, 524), (553, 531), (568, 533), (604, 548), (610, 560), (594, 568),
        (606, 584), (594, 596), (576, 586), (556, 592), (560, 622), (526, 642),
        (556, 648), (568, 662), (550, 672), (532, 666), (516, 672),
    ])

    /// Brisbane, SFO, round the foot of the bay and back up to Hayward, then
    /// inland. It shares a straight stretch of that shore with the East Bay.
    private static let bayShore = soften(points([
        (516, 672), (528, 716), (508, 744), (522, 776), (548, 794), (594, 806), (610, 836),
        (586, 848), (598, 872), (556, 882), (548, 912), (574, 938), (606, 950), (596, 978),
        (612, 1012), (640, 1040), (632, 1068), (662, 1100), (668, 1150), (696, 1180),
        (700, 1222), (732, 1262), (736, 1300), (764, 1338), (778, 1384), (794, 1430),
        (814, 1442), (832, 1424), (836, 1386), (858, 1330), (868, 1260), (846, 1200),
        (832, 1120), (800, 1060), (769, 846),
    ]), radius: 22) + points([(900, 830), (9000, 860), (9000, 9000)])

    /// The East Bay's inland edge where it overlaps the south, which is painted over.
    static let landSeam = points([(786, 945), (900, 950), (9000, 1000)])

    /// Marin and the north bay, from Point Reyes to the Carquinez Strait.
    static let marin = soften(points([
        (-9000, -9000), (-9000, -6500), (-3000, -2400), (-1500, -1350), (-950, -940),
        (-700, -720), (-590, -560), (-540, -430), (-500, -330), (-540, -236), (-508, -214),
        (-450, -246), (-386, -252), (-346, -232), (-322, -264), (-270, -196), (-222, -96),
        (-204, -78), (-176, -92), (-132, -82), (-84, -48), (-34, -14), (8, 24), (28, 62),
        (50, 46), (82, 42), (108, 50), (128, 40), (132, 20), (154, 6), (158, -16), (140, -36),
        (108, -62), (120, -80), (152, -62), (188, -44), (228, -26), (262, 2), (282, -6),
        (268, -36), (236, -56), (210, -86), (226, -108), (212, -130), (236, -146), (290, -158),
        (298, -172), (258, -184), (246, -204), (272, -228), (318, -240), (324, -262),
        (284, -272), (262, -304), (270, -350), (250, -398), (268, -452), (300, -494),
        (360, -502), (392, -530), (426, -500), (488, -508), (548, -476), (590, -442),
        (660, -424), (760, -446), (900, -420), (1100, -448), (1500, -436), (2500, -498),
        (9000, -658), (9000, -9000),
    ]), radius: 30, closed: true)

    /// Carquinez to Hayward. The Bay Bridge lands near (650, 160).
    static let eastBay = soften(points([
        (9000, -650), (2500, -488), (1500, -421), (1100, -418), (900, -386), (760, -408),
        (660, -388), (592, -366), (560, -330), (528, -334), (530, -296), (562, -262),
        (548, -226), (504, -216), (478, -184), (496, -160), (524, -176), (548, -146),
        (556, -112), (598, -104), (628, -68), (640, -20), (616, -4), (642, 14), (652, 62),
        (636, 104), (650, 120), (634, 144), (648, 176), (640, 204), (664, 220), (690, 254),
        (718, 292), (734, 340), (724, 368), (690, 372), (652, 388), (646, 424), (672, 446),
        (700, 436), (710, 468), (694, 510), (712, 580), (738, 640), (728, 668), (752, 730),
        (783, 945),
    ]), radius: 24) + points([(900, 950), (9000, 1000)])

    static let islands: [[CGPoint]] = [
        // Alcatraz, Yerba Buena and Treasure Island.
        soften(points([(428, 42), (436, 36), (450, 38), (456, 45), (446, 50), (433, 49)]), radius: 5, closed: true),
        // Yerba Buena is round and wooded; Treasure Island is flat, with trimmed corners and a causeway between.
        soften(points([
            (582, 138), (589, 130), (606, 126), (614, 131), (621, 160), (617, 169), (611, 172), (612, 179),
            (621, 185), (623, 197), (613, 208), (599, 207), (590, 198), (592, 186), (603, 179), (602, 174),
            (594, 173), (588, 167),
        ]), radius: 9, closed: true),
        // Angel Island and Alameda.
        soften(points([
            (318, -52), (342, -66), (364, -56), (380, -36), (370, -14), (346, -8),
            (336, -20), (318, -18), (308, -34),
        ]), radius: 12, closed: true),
        soften(points([
            (622, 234), (640, 224), (668, 250), (698, 290), (716, 338), (712, 356),
            (684, 356), (664, 340), (640, 344), (634, 318), (648, 300), (626, 270),
        ]), radius: 14, closed: true),
    ]

    static let parks = [
        // The Golden Gate shore, Lyon Street, West Pacific and Lake Street.
        Park(name: "Presidio", points: soften(points([
            (116, 197), (133, 170), (149, 131), (163, 108), (176, 101), (191, 112),
            (210, 119), (232, 122), (246, 128), (242, 144), (246, 154), (246, 198),
            (204, 198), (200, 214), (152, 214), (142, 202), (130, 196), (122, 204),
        ]), radius: 9, closed: true)),
        // Lincoln Park and the cliffs.
        Park(name: "Lands End", points: soften(points([
            (33, 232), (45, 217), (60, 214), (74, 213), (95, 220), (102, 228), (96, 247),
            (76, 247), (70, 232), (56, 229), (44, 236), (34, 242),
        ]), radius: 8, closed: true)),
        // The park's edges really are straight, the Panhandle included.
        Park(name: "Golden Gate Park", points: soften(points([
            (34, 340), (212, 340), (212, 350), (244, 350), (244, 361), (212, 361),
            (212, 388), (34, 388),
        ]), radius: 4, closed: true)),
        block("Dolores Park", x: 351, y: 460, width: 22, height: 32, radius: 4),
    ] + surveyedParks()

    private static func block(
        _ name: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat
    ) -> Park {
        Park(name: name, points: soften(points([
            (x, y), (x + width, y), (x + width, y + height), (x, y + height),
        ]), radius: radius, closed: true))
    }

    static let lakeMerced = points([
        (77, 610), (93, 615), (103, 625), (93, 633), (81, 636), (89, 645), (99, 647),
        (95, 655), (75, 656), (61, 647), (67, 633), (59, 620), (65, 613),
    ])

    /// City park outlines compiled by `Tools/parks.py`, bent to fit the diagram.
    private static func surveyedParks() -> [Park] {
        struct Source: Decodable {
            let name: String
            let outlines: [[[Double]]]
        }
        guard let url = Bundle.main.url(forResource: "parks", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sources = try? JSONDecoder().decode([Source].self, from: data) else { return [] }
        // The two drawn by hand above keep their straight edges.
        let drawn: Set = ["Golden Gate Park", "Dolores Park"]
        // Nudges that keep a surveyed outline clear of the diagram's lines.
        let nudges: [String: CGVector] = [
            "Bernal Hill": CGVector(dx: 22, dy: 0), "Glen Canyon Park": CGVector(dx: -42, dy: -6),
            "Buena Vista Park": CGVector(dx: -5, dy: -31), "Lake Merced Park": CGVector(dx: -17, dy: 0),
        ]
        return sources.filter { !drawn.contains($0.name) }.flatMap { source in
            let nudge = nudges[source.name] ?? .zero
            let outlines = source.outlines.map { outline in
                outline.map { vertex -> CGPoint in
                    let projected = project(lat: vertex[0], lon: vertex[1])
                    return point(projected.x + nudge.dx, projected.y + nudge.dy)
                }
            }
            // Leave out the scraps around a park's main body.
            func extent(_ outline: [CGPoint]) -> CGFloat {
                let xs = outline.map(\.x), ys = outline.map(\.y)
                return max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
            }
            let largest = outlines.map(extent).max() ?? 0
            return outlines.filter { extent($0) >= largest * 0.5 }.map { Park(name: source.name, points: $0) }
        }
    }

    /// A few sights in each part of the city. One gives way where it would crowd a line or a stop.
    static let landmarks = [
        // Across Van Ness when a line takes its spot.
        MapLabel(name: "City Hall", point: point(396, 288), icon: "building.columns.fill"),
        MapLabel(name: "City Hall", point: point(357, 281), icon: "building.columns.fill"),
        MapLabel(name: "Golden Gate Park", point: point(80, 352)),
        MapLabel(name: "Windmills", point: point(47, 373), icon: "fan.fill", beside: true),
        MapLabel(name: "de Young", point: point(182, 357), icon: "paintpalette.fill"),
        MapLabel(name: "Alcatraz", point: point(442, 54)),
        MapLabel(name: "Treasure Island", point: point(601, 144), icon: "sailboat.fill"),
        MapLabel(name: "Ferry Building", point: point(556, 168), icon: "ferry.fill"),
        MapLabel(name: "Oracle Park", point: point(572, 321), icon: "baseball.fill", beside: true),
        MapLabel(name: "Lands End", point: point(80, 222), icon: "water.waves"),
        MapLabel(name: "Twin\nPeaks", point: point(248, 506), icon: "mountain.2.fill"),
        // The east side.
        MapLabel(name: "Vermont St", point: point(478, 518),
                 icon: "point.bottomleft.forward.to.point.topright.scurvepath.fill"),
        MapLabel(name: "Bernal Hill", point: point(429, 559), icon: "dog.fill"),
        MapLabel(name: "Heron’s Head", point: point(586, 553), icon: "bird.fill"),
        MapLabel(name: "McLaren Park", point: point(405, 642), icon: "music.note"),
        MapLabel(name: "Candlestick", point: point(534, 652), icon: "wind"),
        MapLabel(name: "Cow Palace", point: point(398, 692), icon: "ticket.fill"),
        // The middle and the west.
        MapLabel(name: "Gay Beach", point: point(362, 482), icon: "sun.max.fill"),
        MapLabel(name: "Sutro Tower", point: point(212, 456), icon: "antenna.radiowaves.left.and.right"),
        MapLabel(name: "Skatepark", point: point(338, 660), icon: "skateboard.fill"),
        MapLabel(name: "SF Zoo", point: point(70, 576), icon: "pawprint.fill"),
        MapLabel(name: "Lake Merced", point: point(82, 634), icon: "oar.2.crossed"),
        MapLabel(name: "Glen Canyon", point: point(288, 566), icon: "leaf.fill"),
        MapLabel(name: "Baker Beach", point: point(142, 190), icon: "beach.umbrella.fill"),
        MapLabel(name: "Stern Grove", point: point(182, 566), icon: "music.mic"),
        MapLabel(name: "Fort Funston", point: point(52, 718), icon: "paperplane.fill"),
    ]

    // A monotone base grid gives the overall shape; nearby surveyed
    // references pull it toward the hand-drawn route and station locations.
    static func project(lat: Double, lon: Double) -> CGPoint {
        guard lat.isFinite, lon.isFinite else { return point(330, 370) }
        let base = baseProjection(lat: lat, lon: lon)
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var total: CGFloat = 1
        for reference in referenceCorrections {
            let east = (lon - reference.lon) * 0.79
            let north = lat - reference.lat
            let squaredDistance = east * east + north * north
            guard squaredDistance < 0.0004 else { continue }
            let influence = 1 - squaredDistance / 0.0004
            let weight = CGFloat(influence * influence / (squaredDistance + 0.0000008)) * 0.00013
            dx += weight * reference.dx
            dy += weight * reference.dy
            total += weight
        }
        return point(base.x + dx / total, base.y + dy / total)
    }

    private static let longitudeGrid: [(Double, Double)] = [
        (-122.515, 30), (-122.509, 48), (-122.494, 100), (-122.475, 142),
        (-122.459, 215), (-122.447, 252), (-122.435, 290), (-122.429, 338),
        (-122.419, 398), (-122.408, 455), (-122.397, 505), (-122.389, 545), (-122.382, 580),
    ]

    private static let latitudeGrid: [(Double, Double)] = [
        (37.696, 720), (37.706, 682), (37.721, 632), (37.734, 590),
        (37.742, 555), (37.752, 520), (37.762, 450), (37.767, 385),
        (37.775, 318), (37.784, 262), (37.793, 205), (37.802, 138), (37.809, 90),
        (37.832, -20),
    ]

    private static func interpolate(_ value: Double, on grid: [(Double, Double)]) -> CGFloat {
        let upper = grid.dropFirst().firstIndex { value <= $0.0 } ?? grid.count - 1
        let (low, start) = grid[upper - 1]
        let (high, end) = grid[upper]
        return CGFloat(start + (value - low) * (end - start) / (high - low))
    }

    private static func baseProjection(lat: Double, lon: Double) -> CGPoint {
        point(interpolate(lon, on: longitudeGrid), interpolate(lat, on: latitudeGrid))
    }

    private static let referenceCorrections: [(lat: Double, lon: Double, dx: CGFloat, dy: CGFloat)] = {
        let references: [(Double, Double, CGFloat, CGFloat)] = [
            (37.80713, -122.41732, 370, 95),
            (37.80259, -122.43668, 310, 135),
            (37.79272, -122.43303, 310, 205),
            (37.79481, -122.40808, 432, 182),
            (37.79313, -122.39643, 507.5, 202.5),
            (37.78879, -122.40213, 482.5, 227.5),
            (37.78430, -122.40782, 457.5, 252.5),
            (37.77924, -122.41422, 432.5, 277.5),
            (37.77523, -122.41934, 392, 314),
            (37.78440, -122.43281, 310, 250),
            (37.78337, -122.43941, 269, 250),
            (37.77133, -122.43698, 269, 330),
            (37.76733, -122.42932, 350, 360),
            (37.76268, -122.43529, 285, 425),
            (37.77627, -122.39417, 515, 340),
            (37.76850, -122.38918, 545, 393),
            (37.76518, -122.41975, 400, 414),
            (37.76455, -122.42870, 345, 414),
            (37.75242, -122.41852, 400, 520),
            (37.76036, -122.50901, 48, 428),
            (37.76223, -122.46669, 180, 428),
            (37.74817, -122.45919, 229, 481),
            (37.74139, -122.46553, 190, 520),
            (37.74311, -122.47544, 120, 534),
            (37.73699, -122.50541, 50, 590),
            (37.74101, -122.42267, 345, 580),
            (37.73409, -122.39093, 520, 560),
            (37.73327, -122.43356, 342, 600),
            (37.72181, -122.44742, 298, 630),
            (37.72134, -122.47518, 120, 621),
            (37.70626, -122.46892, 266, 694),
            (37.70897, -122.40511, 470, 682),
            // Where streets of the `Grid` cross.
            (37.78013, -122.48463, 102, 250),
            (37.78058, -122.47233, 152, 250),
            (37.78124, -122.45883, 215, 250),
            (37.77902, -122.50941, 50, 250),
            (37.78382, -122.48502, 102, 227),
            (37.78434, -122.47275, 152, 227),
            (37.78565, -122.45917, 215, 227),
            (37.78805, -122.44062, 269, 227),
            (37.77259, -122.48422, 102, 330),
            (37.77320, -122.47184, 152, 330),
            (37.77433, -122.45819, 215, 330),
            (37.77630, -122.48446, 102, 290),
            (37.77685, -122.47213, 152, 290),
            (37.77727, -122.45875, 215, 290),
            (37.76544, -122.47744, 120, 398),
            (37.74224, -122.49445, 95, 534),
            (37.75344, -122.49520, 95, 480),
            (37.74851, -122.47602, 120, 508),
            (37.75412, -122.47645, 120, 480),
            (37.73464, -122.47502, 120, 600),
            (37.74783, -122.49489, 95, 508),
            (37.74737, -122.50496, 50, 508),
            (37.79854, -122.42406, 380, 180),
            (37.78759, -122.42170, 380, 238),
            (37.80492, -122.42532, 380, 125),
            (37.75308, -122.40639, 460, 520),
            (37.76577, -122.40760, 460, 414),
            (37.75254, -122.41412, 432, 520),
            (37.78979, -122.40410, 448, 238),
            (37.73965, -122.40704, 470, 580),
            (37.76087, -122.43500, 269, 456),
            (37.76065, -122.38863, 545, 494),
            (37.77023, -122.44537, 247, 300),
            (37.76925, -122.45296, 229, 300),
            (37.77496, -122.43787, 269, 275),
            (37.77584, -122.43120, 310, 275),
            (37.79717, -122.43553, 310, 180),
            (37.79920, -122.41906, 401, 180),
            (37.79101, -122.41752, 401, 227),
            (37.76199, -122.40240, 484, 456),
            (37.79380, -122.40955, 424, 216),
        ]
        return references.map { lat, lon, x, y in
            let origin = baseProjection(lat: lat, lon: lon)
            return (lat, lon, x - origin.x, y - origin.y)
        }
    }()
}

// Snaps stops to a path without letting a later stop fall behind an earlier one,
// as independent nearest-point snapping can where a route loops or doubles back.
// The first and last stops take the path ends; the rest minimize the total
// squared displacement over closely spaced positions along the path.
func orderedStops(_ stops: [MapStop], on path: [CGPoint]) -> [MapStop] {
    func moved(_ stop: MapStop, to point: CGPoint) -> MapStop {
        MapStop(name: stop.name, point: point, kind: stop.kind)
    }
    guard stops.count > 1, let start = path.first, let end = path.last, path.count > 1 else {
        return stops.map { moved($0, to: nearestPoint(to: $0.point, on: path).point) }
    }

    var positions = [start]
    for (a, b) in zip(path, path.dropFirst()) {
        let steps = max(1, Int((distance(a, b) / 0.5).rounded(.up)))
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            positions.append(point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
        }
    }

    // cost[i] is the best total so far with the latest stop at positions[i].
    // choices remembers where the preceding stop was for each such placement.
    var cost = [CGFloat](repeating: .infinity, count: positions.count)
    cost[0] = 0
    var choices: [[Int]] = []
    for stop in stops.dropFirst().dropLast() {
        var best = 0
        var previous = [Int](repeating: 0, count: positions.count)
        var next = cost
        for i in positions.indices {
            if cost[i] < cost[best] { best = i }
            let gap = distance(stop.point, positions[i])
            previous[i] = best
            next[i] = cost[best] + gap * gap
        }
        choices.append(previous)
        cost = next
    }

    var index = cost.indices.min { cost[$0] < cost[$1] } ?? 0
    var interior: [MapStop] = []
    for (stop, previous) in zip(stops.dropFirst().dropLast(), choices).reversed() {
        interior.append(moved(stop, to: positions[index]))
        index = previous[index]
    }
    return [moved(stops[0], to: start)] + interior.reversed() + [moved(stops[stops.count - 1], to: end)]
}
