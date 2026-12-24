import SwiftUI

/// The animated layer: small top-down models in ivory and silver, lit from the top left.
/// Route color is only an accent, so that a vehicle never melts into its own track.
extension Drawing {
    static func vehicles(_ context: inout GraphicsContext, markers: [Marker], scale: CGFloat, dark: Bool) {
        // Vehicle symbols are laid out in screen points.
        let unit = 1 / max(scale, 0.08)
        let visible = visibleRect(context).insetBy(dx: -24 * unit, dy: -24 * unit)
        let detail = VehicleLayout.detail(scale: scale)
        var colors: [String: Color] = [:]
        var bunches: [(group: VehicleLayout.Group, color: Color, half: CGFloat)] = []
        // Group before culling so membership matches hit testing at the screen edges.
        // The rider's next vehicles go on top.
        let groups = VehicleLayout.groups(markers, scale: scale)
        func layer(_ marker: Marker) -> Int {
            marker.role == .next ? 2 : VehicleLayout.isDot(marker, scale: scale) ? 0 : 1
        }
        let ordered = (0...2).flatMap { rank in groups.filter { layer($0.anchor) == rank } }
        for group in ordered where visible.contains(group.point) {
            let line = group.anchor.line
            let color = colors[line.id] ?? routeColor(line, in: context, dark: dark)
            colors[line.id] = color
            if VehicleLayout.isDot(group.anchor, scale: scale) {
                // Quiet: neutral, small, and ringed so it can't pass for a stop.
                for member in group.members {
                    let dot = Path(ellipseIn: circle(member.point, diameter: 4.6 * unit))
                    context.stroke(dot, with: .color(rgb(0x18252D)), lineWidth: 1.2 * unit)
                    context.fill(dot, with: .color(rgb(0xD5DDE0)))
                    let core = Path(ellipseIn: circle(member.point, diameter: 2 * unit))
                    context.fill(core, with: .color(color))
                }
                continue
            }
            var size = VehicleLayout.size(group.anchor, scale: scale)
            if group.count > 1 {
                size.width += 3
                bunches.append((group, color, size.width / 2))
            }
            var local = context
            local.translateBy(x: group.point.x, y: group.point.y)
            local.scaleBy(x: unit, y: unit)
            drawVehicle(
                in: local, angle: group.angle, size: size, kind: Kind(line),
                doubleEnded: group.mixedDirections, emphasized: group.anchor.role == .next,
                detail: detail, color: color
            )
        }
        drawCounts(bunches, in: context, unit: unit)
        let next = ordered.filter { $0.anchor.role == .next && visible.contains($0.point) }
        drawNames(next, scale: scale, in: context, unit: unit)
    }

    /// Counts are painted after every vehicle so that no symbol can hide one.
    private static func drawCounts(
        _ bunches: [(group: VehicleLayout.Group, color: Color, half: CGFloat)],
        in context: GraphicsContext, unit: CGFloat
    ) {
        var taken: [CGRect] = []
        for bunch in bunches {
            let group = bunch.group
            let width: CGFloat = group.count > 9 ? 12 : 8.8
            // Sit on the tail, keeping the nose readable; two-way bunches keep both noses.
            let reach = (group.mixedDirections ? 0 : bunch.half - 1) * unit
            let dx = cos(group.angle) * reach, dy = sin(group.angle) * reach
            func badge(_ direction: CGFloat) -> CGRect {
                CGRect(
                    x: group.point.x + direction * dx - width * unit / 2,
                    y: group.point.y + direction * dy - 4.4 * unit,
                    width: width * unit, height: 8.8 * unit
                )
            }
            var rect = badge(-1)
            if taken.contains(where: { $0.intersects(rect) }) { rect = badge(1) }
            taken.append(rect)

            let shape = rounded(rect, radius: rect.height / 2)
            context.fill(shape, with: .color(rgb(0xFFFEF9)))
            context.stroke(shape, with: .color(bunch.color), lineWidth: 1 * unit)
            var label = context
            label.translateBy(x: rect.midX, y: rect.midY)
            label.scaleBy(x: unit, y: unit)
            label.draw(
                Text(verbatim: "\(group.count)")
                    .font(.system(size: 7.2, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundColor(rgb(0x18252D)),
                at: .zero
            )
        }
    }

    /// Upright route names for the rider's next vehicles, since route color alone can't tell
    /// trains apart on the shared trunk. A name slides along or beside its vehicle to stay clear
    /// of earlier ones, and never strays beyond the tap radius.
    private static func drawNames(
        _ groups: [VehicleLayout.Group], scale: CGFloat, in context: GraphicsContext, unit: CGFloat
    ) {
        var taken: [CGRect] = []
        for group in groups {
            var label = context
            label.translateBy(x: group.point.x, y: group.point.y)
            label.scaleBy(x: unit, y: unit)
            let name = label.resolve(
                Text(verbatim: group.anchor.line.serviceBadge)
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .foregroundColor(rgb(0x18252D))
            )
            let width = max(9.5, name.measure(in: CGSize(width: 60, height: 20)).width + 3)
            let reach = VehicleLayout.size(group.anchor, scale: scale).width * 0.32
            let dx = cos(group.angle), dy = sin(group.angle)
            let spots = [
                CGPoint.zero,
                CGPoint(x: -dx * reach, y: -dy * reach), CGPoint(x: dx * reach, y: dy * reach),
                CGPoint(x: -dy * 11, y: dx * 11), CGPoint(x: dy * 11, y: -dx * 11),
            ].map { CGRect(x: $0.x - width / 2, y: $0.y - 4.7, width: width, height: 9.4) }
            func onMap(_ rect: CGRect) -> CGRect {
                CGRect(
                    x: group.point.x + rect.minX * unit, y: group.point.y + rect.minY * unit,
                    width: rect.width * unit, height: rect.height * unit
                )
            }
            let rect = spots.first { spot in !taken.contains { $0.intersects(onMap(spot)) } } ?? spots[0]
            taken.append(onMap(rect))
            let plate = rounded(rect, radius: 2.5)
            label.fill(plate, with: .color(rgb(0xFFFEF9)))
            label.stroke(plate, with: .color(rgb(0x18252D)), lineWidth: 0.8)
            label.draw(name, at: CGPoint(x: rect.midX, y: rect.midY))
        }
    }

    private enum Kind {
        case bus, trolleybus, train, streetcar

        /// Routes that run under overhead wires.
        private static let wired: Set<String> = ["1", "2", "5", "5R", "6", "14", "21", "22", "24", "30", "31", "33", "41", "45", "49"]

        init(_ line: Line) {
            if line.id == "F" { self = .streetcar }
            else if line.mode == "bus" { self = Self.wired.contains(line.id) ? .trolleybus : .bus }
            else { self = .train }
        }
    }

    /// `context` is in screen points, centered on the vehicle and not yet rotated,
    /// so that shadows fall the same way whichever way the vehicle heads.
    private static func drawVehicle(
        in context: GraphicsContext, angle: CGFloat, size: CGSize, kind: Kind,
        doubleEnded: Bool, emphasized: Bool, detail: CGFloat, color: Color
    ) {
        let half = size.width / 2
        let side = size.height / 2
        let ink = rgb(0x18252D), glass = rgb(0x1F3644), silver = rgb(0xC3CDD2)
        let ivory = rgb(0xFFFCF0)
        let close = detail > 0.45
        let turn = CGAffineTransform(rotationAngle: angle)

        // Silhouettes: a boxy bus, a rounded vintage car, or two cars with tapered outer ends.
        func shell(_ from: CGFloat, _ to: CGFloat, rear: CGFloat, front: CGFloat) -> Path {
            UnevenRoundedRectangle(
                topLeadingRadius: rear, bottomLeadingRadius: rear,
                bottomTrailingRadius: front, topTrailingRadius: front, style: .circular
            ).path(in: CGRect(x: from, y: -side, width: to - from, height: size.height))
        }
        var hull = Path()
        var bellows = Path()
        switch kind {
        case .bus, .trolleybus:
            let nose = side * 0.55
            hull = shell(-half, half, rear: doubleEnded ? nose : side * 0.3, front: nose)
        case .streetcar:
            hull = shell(-half, half, rear: side, front: side)
        case .train:
            let nose = side * 0.72
            hull = shell(-half, -0.8, rear: nose, front: 1.2)
            hull.addPath(shell(0.8, half, rear: 1.2, front: nose))
            bellows = Path(CGRect(x: -1.2, y: -side * 0.6, width: 2.4, height: side * 1.2))
        }
        var silhouette = hull
        silhouette.addPath(bellows)
        let outline = silhouette.applying(turn)
        context.fill(outline.offsetBy(dx: 1, dy: emphasized ? 2.8 : 2.2), with: .color(.black.opacity(0.22)))
        // The extruded flank gives the model its height.
        let flank = outline.offsetBy(dx: 0, dy: emphasized ? 1.7 : 1.2)
        context.stroke(flank, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        context.fill(flank, with: .color(rgb(0x75848D)))

        var body = context
        body.rotate(by: .radians(Double(angle)))
        // Screen down, expressed in the vehicle's own axes.
        let down = CGPoint(x: sin(angle) * side, y: cos(angle) * side)

        // Twin trolley poles trail behind over the roof; mirrors stick out beside a bus's nose.
        if kind == .bus || kind == .trolleybus {
            var mirrors = Path()
            for end in doubleEnded ? [-1, 1] : [1] as [CGFloat] {
                for y in [-side - 0.7, side + 0.7] {
                    mirrors.addEllipse(in: circle(CGPoint(x: end * (half - 1.6), y: y), diameter: 2.1))
                }
            }
            body.fill(mirrors, with: .color(ink))
        }

        body.stroke(silhouette, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        body.fill(bellows, with: .color(glass))
        body.fill(hull, with: .linearGradient(
            Gradient(stops: [
                .init(color: .white, location: 0), .init(color: ivory, location: 0.55),
                .init(color: silver, location: 1),
            ]),
            startPoint: CGPoint(x: -down.x, y: -down.y), endPoint: down
        ))

        // Dark windshields show which way it is heading.
        let glazing = min(size.width * 0.17, 4.8)
        var windows = Path()
        for end in doubleEnded ? [-1, 1] : [1] as [CGFloat] {
            let outer = end * (half - 1.1), inner = end * (half - 1.1 - glazing)
            let taper = kind == .bus || kind == .trolleybus ? side * 0.78 : side * 0.5
            windows.move(to: CGPoint(x: inner, y: -side * 0.82))
            windows.addQuadCurve(to: CGPoint(x: outer, y: -taper * 0.8), control: CGPoint(x: outer - end * 0.8, y: -side * 0.82))
            windows.addQuadCurve(to: CGPoint(x: outer, y: taper * 0.8), control: CGPoint(x: outer + end * 0.7, y: 0))
            windows.addQuadCurve(to: CGPoint(x: inner, y: side * 0.82), control: CGPoint(x: outer - end * 0.8, y: side * 0.82))
            windows.closeSubpath()
        }
        body.fill(windows, with: .color(glass))

        let back = doubleEnded ? -half + glazing + 2.1 : -half + 2
        let front = half - glazing - 2.1
        let length = front - back
        switch kind {
        case .bus, .trolleybus:
            // A route-colored roof hatch ahead of the air conditioner.
            let unit = CGRect(x: back, y: -side * 0.55, width: length * 0.52, height: side * 1.1)
            body.fill(rounded(unit, radius: 1), with: .color(silver))
            body.stroke(rounded(unit, radius: 1), with: .color(ink.opacity(0.45)), lineWidth: 0.6)
            let badge = CGRect(x: back + length * 0.62, y: -side * 0.55, width: length * 0.38, height: side * 1.1)
            body.fill(rounded(badge, radius: 1), with: .color(color))
            if kind == .trolleybus, !doubleEnded {
                var poles = Path()
                for y in [-side * 0.28, side * 0.28] {
                    poles.move(to: CGPoint(x: back + length * 0.4, y: y))
                    poles.addLine(to: CGPoint(x: -half - 3.5, y: y * 1.5))
                }
                body.stroke(poles, with: .color(ink), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
            }
        case .streetcar:
            let roof = CGRect(x: back, y: -side * 0.46, width: length, height: side * 0.92)
            body.fill(rounded(roof, radius: side * 0.46), with: .color(color))
            let pole = Path { shape in
                shape.move(to: CGPoint(x: (back + front) / 2, y: 0))
                shape.addLine(to: CGPoint(x: doubleEnded ? back : -half - 3.5, y: 0))
            }
            body.stroke(pole, with: .color(ink), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
        case .train:
            var stripes = Path()
            for (from, to) in [(back, -2.2), (2.2, front)] where to - from > 1 {
                stripes.addPath(rounded(CGRect(x: from, y: -side * 0.26, width: to - from, height: side * 0.52), radius: 0.8))
            }
            body.fill(stripes, with: .color(color))
            if close {
                // Pantograph on the leading car.
                let x = (2.2 + front) / 2
                let diamond = Path {
                    $0.addLines([
                        CGPoint(x: x - 2.4, y: 0), CGPoint(x: x, y: -side * 0.55),
                        CGPoint(x: x + 2.4, y: 0), CGPoint(x: x, y: side * 0.55),
                    ])
                    $0.closeSubpath()
                }
                body.stroke(diamond, with: .color(ink), lineWidth: 0.7)
            }
        }

        if close {
            var panes = Path()
            for y in [-side + 0.5, side - 1.6] {
                var x = back + 0.3
                while x + 2.4 <= front {
                    if kind != .train || x + 2.4 < -1.4 || x > 1.4 {
                        panes.addRect(CGRect(x: x, y: y, width: 2.4, height: 1.1))
                    }
                    x += 3.3
                }
            }
            body.fill(panes, with: .color(glass.opacity(0.75)))
        }
        if !doubleEnded, emphasized || close {
            var head = Path(), tail = Path()
            for y in [-side * 0.56, side * 0.56] {
                head.addEllipse(in: circle(CGPoint(x: half - 0.7, y: y), diameter: 1.7))
                tail.addEllipse(in: circle(CGPoint(x: -half + 0.7, y: y), diameter: 1.5))
            }
            body.fill(head, with: .color(rgb(0xFFCB3D)))
            body.fill(tail, with: .color(rgb(0xE8453A)))
        }
    }
}
