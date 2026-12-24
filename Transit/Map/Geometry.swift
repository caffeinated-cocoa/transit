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

extension Schematic {
    static let market = points([(192, 376), (355, 213)])

    static let coast = points([
        (17, 654), (15, 617), (16, 573), (14, 531), (15, 483), (14, 442),
        (14, 404), (15, 363), (16, 327), (15, 284), (18, 257), (16, 236),
        (23, 218), (36, 208), (53, 206), (66, 193), (69, 177), (81, 169),
        (94, 169), (107, 153), (112, 132), (114, 116), (127, 108), (134, 90),
        (144, 82), (148, 61), (157, 52), (168, 55), (171, 69), (186, 72),
        (195, 79), (217, 76), (229, 70), (240, 71), (246, 82), (254, 83),
        (257, 73), (265, 73), (266, 63), (275, 63), (276, 77), (289, 77),
        (290, 67), (307, 68), (307, 81), (316, 84), (323, 94), (331, 97),
        (333, 113), (340, 126), (345, 126), (351, 143), (346, 145), (354, 162),
        (361, 175), (369, 185), (374, 197), (368, 200), (376, 214), (384, 222),
        (378, 231), (383, 247), (394, 257), (389, 268), (393, 284), (397, 288),
        (393, 302), (382, 311), (363, 311), (347, 316), (349, 322), (372, 321),
        (390, 317), (398, 328), (402, 361), (396, 381), (394, 401), (403, 421),
        (399, 437), (378, 449), (382, 460), (397, 460), (409, 473), (413, 491),
        (404, 503), (385, 516), (385, 526), (397, 530), (405, 544), (399, 557),
        (388, 564), (371, 568), (363, 584), (348, 591), (346, 607), (355, 624),
        (351, 642), (343, 661), (330, 680), (308, 693), (277, 696), (247, 697),
        (221, 702), (181, 698), (144, 695), (115, 693), (87, 689), (59, 680),
        (35, 668), (17, 654),
    ])

    static let parks = [
        Park(name: "Presidio", points: points([
            (88, 166), (107, 153), (112, 128), (118, 116), (130, 112), (139, 92),
            (149, 84), (155, 65), (166, 68), (176, 82), (184, 87), (173, 122),
            (165, 136), (159, 166), (145, 183), (128, 193), (109, 189), (105, 174),
        ])),
        Park(name: "Lands End", points: points([
            (21, 222), (38, 211), (55, 212), (68, 200), (81, 199), (89, 213),
            (74, 223), (54, 224), (39, 244), (22, 241),
        ])),
        Park(name: "Golden Gate Park", points: points([
            (23, 269), (135, 270), (152, 278), (175, 278), (174, 315), (148, 315),
            (134, 326), (22, 326),
        ])),
        Park(name: "Panhandle", points: points([(173, 295), (204, 295), (204, 303), (173, 303)])),
        Park(name: "Dolores Park", points: points([(220, 401), (237, 401), (239, 419), (220, 419)])),
        Park(name: "Twin Peaks", points: points([
            (168, 377), (178, 379), (182, 399), (175, 409), (164, 406), (158, 394),
        ])),
        Park(name: "Glen Canyon Park", points: points([
            (193, 464), (201, 475), (202, 492), (218, 505), (211, 518),
            (197, 507), (187, 483), (188, 470),
        ])),
        Park(name: "Lake Merced", points: points([
            (55, 532), (67, 542), (72, 553), (64, 563), (55, 568), (59, 579),
            (66, 590), (63, 610), (53, 624), (43, 622), (37, 606), (43, 590),
            (46, 575), (40, 562), (43, 549),
        ])),
        Park(name: "McLaren Park", points: points([
            (229, 550), (255, 534), (278, 542), (291, 558), (287, 580),
            (272, 594), (246, 590), (225, 578), (216, 563),
        ])),
    ]

    static let neighborhoods = [
        MapLabel(name: "MARINA", point: point(234, 107)),
        MapLabel(name: "RICHMOND", point: point(103, 236)),
        MapLabel(name: "PACIFIC HEIGHTS", point: point(252, 151)),
        MapLabel(name: "NOB HILL", point: point(266, 214)),
        MapLabel(name: "SUNSET", point: point(98, 424)),
        MapLabel(name: "SOMA", point: point(319, 322)),
        MapLabel(name: "MISSION", point: point(309, 431)),
        MapLabel(name: "POTRERO HILL", point: point(341, 462)),
        MapLabel(name: "BERNAL HEIGHTS", point: point(287, 477)),
        MapLabel(name: "PARKSIDE", point: point(70, 450)),
        MapLabel(name: "BAYVIEW", point: point(355, 545)),
        MapLabel(name: "EXCELSIOR", point: point(248, 608)),
    ]

    static let landmarks = [
        MapLabel(name: "Golden Gate", point: point(154, 44), icon: "water.waves"),
        MapLabel(name: "Presidio", point: point(142, 151), icon: "tree"),
        MapLabel(name: "Golden Gate Park", point: point(99, 298), icon: "tree"),
        MapLabel(name: "Ferry Building", point: point(380, 205), icon: "ferry"),
        MapLabel(name: "Oracle Park", point: point(389, 295), icon: "baseball"),
        MapLabel(name: "Twin Peaks", point: point(162, 393), icon: "mountain.2"),
        MapLabel(name: "Lake Merced", point: point(51, 581), icon: "water.waves"),
        MapLabel(name: "McLaren Park", point: point(251, 565), icon: "tree"),
    ]

    // A monotone base grid creates the portrait aspect; nearby surveyed
    // references pull it toward the hand-drawn route and station locations.
    static func project(lat: Double, lon: Double) -> CGPoint {
        guard lat.isFinite, lon.isFinite else { return point(210, 375) }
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
        (-122.515, 13), (-122.509, 29), (-122.475, 94), (-122.459, 159),
        (-122.447, 181), (-122.435, 207), (-122.429, 231), (-122.419, 262),
        (-122.408, 303), (-122.397, 345), (-122.389, 378), (-122.382, 400),
    ]

    private static let latitudeGrid: [(Double, Double)] = [
        (37.696, 679), (37.706, 635), (37.721, 554), (37.734, 496),
        (37.742, 451), (37.752, 427), (37.762, 367), (37.767, 342),
        (37.775, 310), (37.784, 265), (37.793, 224), (37.802, 103), (37.809, 72),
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
            (37.80713, -122.41732, 270, 87),
            (37.80259, -122.43668, 214, 92),
            (37.79272, -122.43303, 202, 167),
            (37.79481, -122.40808, 294, 193),
            (37.79313, -122.39643, 345, 223),
            (37.78879, -122.40213, 324, 244),
            (37.78430, -122.40782, 303, 265),
            (37.77924, -122.41422, 282, 286),
            (37.77523, -122.41934, 259, 309),
            (37.78440, -122.43281, 214, 237),
            (37.78337, -122.43941, 187, 242),
            (37.77133, -122.43698, 187, 303),
            (37.76733, -122.42932, 231, 337),
            (37.76268, -122.43529, 207, 361),
            (37.77627, -122.39417, 350, 300),
            (37.76850, -122.38918, 378, 365),
            (37.76518, -122.41975, 275, 392),
            (37.75242, -122.41852, 275, 451),
            (37.76036, -122.50901, 29, 376),
            (37.76223, -122.46669, 136, 376),
            (37.74817, -122.45919, 160, 425),
            (37.74139, -122.46553, 132, 455),
            (37.74311, -122.47544, 103, 472),
            (37.73699, -122.50541, 27, 519),
            (37.74101, -122.42267, 248, 500),
            (37.73409, -122.39093, 375, 481),
            (37.73327, -122.43356, 225, 515),
            (37.72181, -122.44742, 181, 555),
            (37.72134, -122.47518, 88, 566),
            (37.70626, -122.46892, 103, 635),
            (37.70897, -122.40511, 315, 648),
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
