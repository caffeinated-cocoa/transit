import SwiftUI

// The country around San Francisco: scenery only, with no service yet. Distances
// shrink the farther they are from the city.
extension Schematic {
    private static func area(_ name: String, _ coordinates: [(CGFloat, CGFloat)], radius: CGFloat = 34) -> Park {
        Park(name: name, points: soften(points(coordinates), radius: radius, closed: true))
    }

    static let regionalParks: [Park] = [
        area("Marin Headlands", [
            (36, 56), (54, 42), (84, 37), (104, 42), (116, 30), (104, 10), (76, 4),
            (56, -16), (20, -8), (6, 22), (24, 40),
        ], radius: 16),
        area("Mount Tamalpais", [
            (-190, -96), (-150, -100), (-96, -66), (-40, -38), (6, -56), (58, -70),
            (64, -108), (30, -128), (34, -166), (-12, -188), (-70, -160), (-108, -178),
            (-160, -150),
        ]),
        area("Angel Island", [
            (324, -46), (344, -58), (362, -48), (370, -32), (360, -20), (338, -18), (320, -30),
        ], radius: 12),
        area("East Bay Hills", [
            (700, -112), (742, -96), (780, -36), (822, 24), (826, 90), (810, 126),
            (846, 148), (862, 212), (904, 262), (894, 330), (922, 392), (880, 420),
            (844, 368), (850, 300), (808, 252), (782, 184), (796, 110), (766, 36),
            (728, -6), (708, -56),
        ]),
        area("San Bruno Mountain", [
            (330, 722), (368, 712), (414, 728), (460, 752), (466, 780), (438, 790),
            (400, 770), (356, 766), (326, 746),
        ], radius: 22),
        area("Sweeney Ridge", [
            (80, 812), (128, 798), (170, 842), (224, 886), (290, 962), (350, 1032),
            (396, 1100), (380, 1140), (318, 1112), (270, 1048), (206, 1000), (164, 924),
            (104, 874),
        ]),
        area("Santa Cruz Mountains", [
            (150, 1066), (214, 1070), (278, 1128), (368, 1164), (442, 1246), (520, 1304),
            (556, 1382), (640, 1448), (694, 1540), (796, 1620), (880, 1760), (800, 1840),
            (660, 1780), (568, 1660), (452, 1604), (396, 1500), (290, 1420), (262, 1320),
            (178, 1230), (190, 1160),
        ], radius: 56),
        area("Diablo Range", [
            (900, 700), (970, 740), (990, 860), (1070, 950), (1060, 1080), (1130, 1200),
            (1120, 1350), (1220, 1470), (1200, 1600), (1090, 1580), (1020, 1440),
            (960, 1370), (968, 1220), (900, 1100), (910, 960), (856, 850), (862, 744),
        ], radius: 60),
    ]

    static let regionalLakes: [[CGPoint]] = [
        // Lake Merritt.
        soften(points([
            (690, 176), (706, 168), (716, 180), (708, 192), (718, 208), (706, 214),
            (696, 200), (680, 204), (678, 192), (692, 188),
        ]), radius: 7, closed: true),
        // Crystal Springs Reservoir.
        soften(points([
            (226, 926), (242, 920), (268, 958), (292, 976), (322, 1022), (346, 1048),
            (338, 1062), (310, 1036), (292, 1006), (266, 990), (250, 960),
        ]), radius: 9, closed: true),
    ]

    /// Crest lines, drawn as a few soft strokes.
    static let ridges: [[CGPoint]] = [
        soften(points([(-128, -116), (-76, -134), (-34, -112), (14, -108)]), radius: 24),
        soften(points([(734, -60), (792, 36), (800, 130), (846, 220), (862, 310), (900, 392)]), radius: 40),
        soften(points([(112, 846), (196, 930), (282, 1032), (362, 1118)]), radius: 40),
        soften(points([(236, 1150), (384, 1260), (458, 1400), (600, 1500), (700, 1650), (820, 1740)]), radius: 60),
        soften(points([(930, 790), (952, 920), (1028, 1040), (1052, 1220), (1146, 1420), (1160, 1540)]), radius: 60),
    ]

    static let regionalNames: [MapLabel] = [
        MapLabel(name: "MARIN", point: point(-120, -250)),
        MapLabel(name: "SAUSALITO", point: point(88, -36)),
        MapLabel(name: "SAN RAFAEL", point: point(164, -222)),

        MapLabel(name: "BERKELEY", point: point(704, 20)),
        MapLabel(name: "OAKLAND", point: point(748, 148)),
        MapLabel(name: "ALAMEDA", point: point(672, 306)),
        MapLabel(name: "FREMONT", point: point(900, 1080)),

        MapLabel(name: "PACIFICA", point: point(100, 768)),
        MapLabel(name: "SOUTH SAN FRANCISCO", point: point(410, 824)),
        MapLabel(name: "SAN MATEO", point: point(520, 1000)),

        MapLabel(name: "PALO ALTO", point: point(596, 1190)),
        MapLabel(name: "SAN JOSE", point: point(812, 1500)),
    ]

    static let regionalLandmarks: [MapLabel] = [
        MapLabel(name: "Mt. Tamalpais", point: point(-56, -134), icon: "mountain.2.fill"),
        MapLabel(name: "Muir Woods", point: point(-62, -72), icon: "tree.fill"),
        MapLabel(name: "Angel Island", point: point(345, -38), icon: "sailboat.fill"),

        MapLabel(name: "Campanile", point: point(742, -22), icon: "building.columns.fill"),
        MapLabel(name: "Lake Merritt", point: point(698, 190), icon: "bird.fill"),
        MapLabel(name: "OAK", point: point(674, 416), icon: "airplane"),

        MapLabel(name: "San Bruno\nMountain", point: point(392, 752), icon: "mountain.2.fill"),
        MapLabel(name: "SFO", point: point(556, 838), icon: "airplane"),
        MapLabel(name: "Mavericks", point: point(2, 990), icon: "surfboard.fill"),

        MapLabel(name: "Stanford", point: point(584, 1256), icon: "graduationcap.fill"),
    ]
}

extension Drawing {
    private enum Scenery {
        static func closed(_ outline: [CGPoint]) -> Path {
            Path { shape in
                shape.addLines(outline)
                shape.closeSubpath()
            }
        }

        static let parks = Schematic.regionalParks.map { closed($0.points) }
        static let lakes = Schematic.regionalLakes.map(closed)
        static let ridges = Path { shape in
            Schematic.ridges.forEach { shape.addLines($0) }
        }
        static let seam = Path { $0.addLines(Schematic.landSeam) }
    }

    /// Green space, water and relief beyond the city. Goes over the land.
    static func surroundings(_ context: inout GraphicsContext, visible: CGRect, ink: Ink) {
        context.stroke(Scenery.seam, with: .color(ink.land), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
        for shape in Scenery.parks where shape.touches(visible) {
            context.stroke(shape, with: .color(ink.parkEdge), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            context.fill(shape, with: .color(ink.park))
        }
        if Scenery.ridges.touches(visible) { context.stroke(Scenery.ridges, with: .color(ink.parkEdge), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)) }
        for lake in Scenery.lakes where lake.touches(visible) {
            context.fill(lake, with: .color(ink.water))
            context.stroke(lake, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
    }
}
