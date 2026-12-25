import SwiftUI

/// A part of the city, with something that could only belong there.
struct Neighborhood {
    let name: String
    /// Where its name and emblem go, best first.
    let spots: [CGPoint]
    let emblem: Emblem

    init(_ name: String, _ spots: [(CGFloat, CGFloat)], _ emblem: Emblem) {
        self.name = name
        self.spots = points(spots)
        self.emblem = emblem
    }
}

/// Drawn about 12 pt square around a point, or a symbol from the system.
enum Emblem {
    case symbol(String, UInt32)
    case rainbow, leather, transgender
    case papelPicado, onionDome, lantern, pagoda, peace, gem, cityHall, sutroTower, sundial

    /// Sights that deserve better than a system symbol.
    static let sights: [String: Emblem] = ["City Hall": .cityHall, "Sutro Tower": .sutroTower]

    static let size = CGSize(width: 15, height: 14)

    func draw(at center: CGPoint, unit: CGFloat, edge: Color, in context: GraphicsContext) {
        // One point of an emblem is one point on screen.
        var context = context
        context.translateBy(x: center.x, y: center.y)
        context.scaleBy(x: unit, y: unit)
        switch self {
        case let .symbol(name, color):
            context.draw(Text(Image(systemName: name)).font(.system(size: 10.5, weight: .bold)).foregroundColor(Drawing.rgb(color)), at: .zero)
        case .rainbow:
            Self.flag([0xD9685F, 0xE39B55, 0xE5C95C, 0x72A968, 0x5C8FC4, 0x8B73B5], edge: edge, in: context)
        case .leather:
            Self.flag([0x26272B, 0x3D5BA9, 0x26272B, 0x3D5BA9, 0xF4F4F2, 0x3D5BA9, 0x26272B, 0x3D5BA9, 0x26272B], edge: edge, in: context)
            context.draw(Text(Image(systemName: "heart.fill")).font(.system(size: 5, weight: .bold)).foregroundColor(Drawing.rgb(0xD8453E)), at: point(-2.6, -2.8))
        case .transgender:
            Self.flag([0x7CC4EA, 0xF0A9BC, 0xF7F6F3, 0xF0A9BC, 0x7CC4EA], edge: edge, in: context)
        case .papelPicado:
            // Cut-paper banners on a string.
            for (x, y, color) in [(-5, -2.2, 0xD9578A), (0, -1.2, 0xE8A13C), (5, -2.2, 0x3FA796)] as [(CGFloat, CGFloat, UInt32)] {
                var banner = Path()
                banner.addLines(points([(x - 2.2, y - 1.8), (x + 2.2, y - 1.8), (x + 2.2, y + 4.4), (x + 1.1, y + 3.2),
                                        (x, y + 4.4), (x - 1.1, y + 3.2), (x - 2.2, y + 4.4)]))
                banner.closeSubpath()
                banner.addEllipse(in: Drawing.circle(point(x, y + 0.7), diameter: 1.7))
                context.fill(banner, with: .color(Drawing.rgb(color)), style: FillStyle(eoFill: true))
            }
            context.stroke(Path { $0.move(to: point(-7.5, -5)); $0.addQuadCurve(to: point(7.5, -5), control: point(0, -2.4)) },
                           with: .color(edge), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        case .onionDome:
            // The Holy Virgin Cathedral on Geary.
            let gold = GraphicsContext.Shading.color(Drawing.rgb(0xD6A138))
            context.fill(Path {
                $0.move(to: point(0, -4.4))
                $0.addCurve(to: point(-3, 3), control1: point(-0.6, -2), control2: point(-7.6, -0.6))
                $0.addLine(to: point(3, 3))
                $0.addCurve(to: point(0, -4.4), control1: point(7.6, -0.6), control2: point(0.6, -2))
            }, with: gold)
            context.stroke(Path {
                $0.addLines(points([(0, -7), (0, -4)]))
                $0.move(to: point(-1.3, -5.9)); $0.addLine(to: point(1.3, -5.9))
            }, with: gold, lineWidth: 0.9)
            context.fill(Drawing.rounded(CGRect(x: -3.4, y: 3.7, width: 6.8, height: 3), radius: 0.5), with: .color(Drawing.rgb(0x7FA7C4)))
        case .lantern:
            let gold = GraphicsContext.Shading.color(Drawing.rgb(0xD9A441))
            context.stroke(Path { $0.addLines(points([(0, -7), (0, 7)])) }, with: gold, style: StrokeStyle(lineWidth: 1, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: -5.2, y: -4.2, width: 10.4, height: 7.8)), with: .color(Drawing.rgb(0xCF4238)))
            context.stroke(Path(ellipseIn: CGRect(x: -2.2, y: -4.2, width: 4.4, height: 7.8)), with: gold, lineWidth: 0.7)
            for y: CGFloat in [-5, 3.2] { context.fill(Drawing.rounded(CGRect(x: -2.3, y: y, width: 4.6, height: 1.4), radius: 0.4), with: gold) }
        case .pagoda:
            // The Peace Pagoda's five roofs.
            let stone = GraphicsContext.Shading.color(Drawing.rgb(0x8E8A84))
            context.fill(Path(CGRect(x: -1.6, y: -4.5, width: 3.2, height: 11)), with: stone)
            for level in 0..<5 {
                let y = -4.6 + CGFloat(level) * 2.4, half = 3.2 + CGFloat(level) * 0.75
                context.fill(Drawing.rounded(CGRect(x: -half, y: y, width: 2 * half, height: 1.3), radius: 0.65), with: stone)
            }
            context.stroke(Path { $0.addLines(points([(0, -7), (0, -4)])) }, with: stone, style: StrokeStyle(lineWidth: 1, lineCap: .round))
        case .peace:
            let ink = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [0xD9685F, 0xE5B84E, 0x72A968, 0x5C8FC4, 0x8B73B5].map(Drawing.rgb)),
                startPoint: point(-5, -5), endPoint: point(5, 5))
            context.stroke(Path {
                $0.addEllipse(in: Drawing.circle(.zero, diameter: 11))
                $0.move(to: point(0, -5.5)); $0.addLine(to: point(0, 5.5))
                $0.move(to: point(-3.9, 3.9)); $0.addLine(to: .zero); $0.addLine(to: point(3.9, 3.9))
            }, with: ink, lineWidth: 1.6)
        case .cityHall:
            // The dome on its drum, over the long colonnade.
            let gold = GraphicsContext.Shading.color(Drawing.rgb(0xD6A138)), stone = GraphicsContext.Shading.color(Drawing.rgb(0x9A958C))
            context.stroke(Path { $0.addLines(points([(0, -7.4), (0, -4.5)])) }, with: gold, style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            context.fill(Path {
                $0.move(to: point(-3.4, -0.9))
                $0.addCurve(to: point(3.4, -0.9), control1: point(-3.4, -7), control2: point(3.4, -7))
                $0.closeSubpath()
            }, with: gold)
            context.fill(Path(CGRect(x: -3.4, y: -0.6, width: 6.8, height: 1.7)), with: stone)
            context.fill(Drawing.rounded(CGRect(x: -7, y: 1.4, width: 14, height: 1.3), radius: 0.4), with: stone)
            for column in 0..<6 { context.fill(Path(CGRect(x: -6.4 + CGFloat(column) * 2.3, y: 2.7, width: 1.3, height: 2.6)), with: stone) }
            context.fill(Drawing.rounded(CGRect(x: -7, y: 5.2, width: 14, height: 1.3), radius: 0.4), with: stone)
        case .sundial:
            // The giant one on Entrada Court.
            let stone = GraphicsContext.Shading.color(Drawing.rgb(0xA79A86)), shade = GraphicsContext.Shading.color(Drawing.rgb(0x7C705F))
            context.fill(Path(ellipseIn: CGRect(x: -7, y: 0, width: 14, height: 6)), with: stone)
            context.fill(Path { $0.addLines(points([(-3.6, 3.2), (4, 3.2), (4, -6)])); $0.closeSubpath() }, with: shade)
        case .sutroTower:
            // Three legs, pinched at the waist, with three masts.
            let steel = GraphicsContext.Shading.color(Drawing.rgb(0xC4533D))
            for side: CGFloat in [-1, 0, 1] {
                context.stroke(Path { $0.addLines(points([(side * 4.4, 7), (side * 2, -0.5), (side * 3.2, -3.4), (side * 3.2, -7.4)])) },
                               with: steel, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            for (y, half) in [(3.6, 3.5), (-0.5, 2.2), (-3.4, 3.4)] as [(CGFloat, CGFloat)] {
                context.stroke(Path { $0.addLines(points([(-half, y), (half, y)])) }, with: steel, lineWidth: 1)
            }
        case .gem:
            let blue: [UInt32] = [0x9CCBE6, 0x6FB0D8, 0x86BEE0]
            let facets: [[(CGFloat, CGFloat)]] = [
                [(-6, -1.6), (-2.3, -1.6), (0, 6)], [(-2.3, -1.6), (2.3, -1.6), (0, 6)], [(2.3, -1.6), (6, -1.6), (0, 6)],
                [(-6, -1.6), (-3.6, -5), (3.6, -5), (6, -1.6)],
            ]
            for (index, facet) in facets.enumerated() {
                context.fill(Path { $0.addLines(points(facet)); $0.closeSubpath() }, with: .color(Drawing.rgb(index < 3 ? blue[index] : 0xB9DDF0)))
            }
        }
    }

    private static func flag(_ stripes: [UInt32], edge: Color, in context: GraphicsContext) {
        let height = 9.2 / CGFloat(stripes.count)
        for (index, color) in stripes.enumerated() {
            context.fill(Path(CGRect(x: -6, y: -6 + CGFloat(index) * height, width: 13, height: height + 0.1)), with: .color(Drawing.rgb(color)))
        }
        context.stroke(Path(CGRect(x: -6, y: -6, width: 13, height: 9.2)), with: .color(edge.opacity(0.35)), lineWidth: 0.4)
        context.stroke(Path { $0.addLines(points([(-6, -6), (-6, 7)])) }, with: .color(edge), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
    }
}

extension Schematic {
    static let neighborhoods = [
        Neighborhood("CASTRO", [(296, 438), (246, 418), (292, 476), (244, 410), (236, 430)], .rainbow),
        Neighborhood("SOMA", [(470, 372), (464, 345), (488, 392), (450, 392)], .leather),
        Neighborhood("MISSION", [(456, 478), (376, 440), (456, 440), (456, 500)], .papelPicado),
        Neighborhood("TENDERLOIN", [(420, 246), (404, 252), (398, 268)], .transgender),
        Neighborhood("CHINATOWN", [(446, 196), (450, 212), (418, 206)], .lantern),
        Neighborhood("NORTH BEACH", [(452, 150), (470, 160), (420, 140)], .symbol("cup.and.saucer.fill", 0x9A6B47)),
        Neighborhood("MARINA", [(281, 138), (281, 150), (344, 126)], .symbol("building.columns.fill", 0x94704F)),
        Neighborhood("PACIFIC HEIGHTS", [(344, 222), (290, 224), (236, 226)], .gem),
        Neighborhood("JAPANTOWN", [(332, 262), (330, 238), (290, 238)], .pagoda),
        Neighborhood("HAIGHT", [(238, 312), (252, 290), (222, 302), (290, 304)], .peace),
        Neighborhood("RICHMOND", [(112, 270), (112, 292), (180, 272), (112, 238)], .onionDome),
        Neighborhood("SUNSET", [(112, 472), (112, 454), (150, 462), (76, 480)], .symbol("cloud.fog.fill", 0x8A9EAA)),
        Neighborhood("PRESIDIO", [(188, 152), (212, 170)], .symbol("tree.fill", 0x5F9465)),
        Neighborhood("NOE VALLEY", [(306, 522), (308, 540), (290, 506)], .symbol("stroller.fill", 0x7D88B8)),
        Neighborhood("POTRERO HILL", [(500, 486), (505, 505), (484, 484)], .symbol("mug.fill", 0xC9923E)),
        Neighborhood("DOGPATCH", [(526, 452), (560, 446), (528, 470)], .symbol("hammer.fill", 0x8A7566)),
        Neighborhood("BAYVIEW", [(552, 556), (548, 535), (548, 580)], .symbol("theatermasks.fill", 0x8D6CA8)),
        Neighborhood("PORTOLA", [(436, 640), (440, 580), (424, 640)], .symbol("camera.macro", 0xC56B93)),
        Neighborhood("INGLESIDE", [(206, 640), (224, 640), (190, 640)], .sundial),
        Neighborhood("EXCELSIOR", [(388, 624), (360, 660), (400, 600)], .symbol("globe.americas.fill", 0x4F9A8B)),
    ]
}
