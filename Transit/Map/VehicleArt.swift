import SwiftUI

/// The animated layer: tiny top-down toys that look where they are going.
extension Drawing {
    static func vehicles(_ context: inout GraphicsContext, markers: [Marker], scale: CGFloat, dark: Bool) {
        // Vehicle symbols are laid out in screen points.
        let unit = 1 / max(scale, 0.08)
        let visible = visibleRect(context).insetBy(dx: -16 * unit, dy: -16 * unit)
        let detail = VehicleLayout.detail(scale: scale)
        var colors: [String: Color] = [:]
        var bunches: [(group: VehicleLayout.Group, color: Color, half: CGFloat)] = []
        // Group before culling so membership matches hit testing at the screen edges.
        // The rider's next vehicles go on top.
        let groups = VehicleLayout.groups(markers, scale: scale)
        let ordered = groups.filter { $0.anchor.role != .next } + groups.filter { $0.anchor.role == .next }
        for group in ordered where visible.contains(group.point) {
            let line = group.anchor.line
            let color = colors[line.id] ?? routeColor(line, in: context, dark: dark)
            colors[line.id] = color
            if VehicleLayout.isDot(group.anchor, scale: scale) {
                for member in group.members {
                    let dot = Path(ellipseIn: circle(member.point, diameter: 5.2 * unit))
                    context.stroke(dot, with: .color(rgb(0x18252D)), lineWidth: 2.6 * unit)
                    context.stroke(dot, with: .color(rgb(0xFFF8E3)), lineWidth: 1.4 * unit)
                    context.fill(dot, with: .color(color))
                }
                continue
            }
            var size = VehicleLayout.size(group.anchor, scale: scale)
            if group.count > 1 {
                size.width += 3
                bunches.append((group, color, size.width / 2))
            }
            var body = context
            body.translateBy(x: group.point.x, y: group.point.y)
            body.rotate(by: .radians(Double(group.angle)))
            body.scaleBy(x: unit, y: unit)
            drawVehicle(
                in: body, size: size, toy: Toy(line), doubleEnded: group.mixedDirections,
                detail: detail, color: color
            )
        }
        drawCounts(bunches, in: context, unit: unit)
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

    private enum Toy {
        case bus, trolleybus, train, streetcar

        /// Routes that run under overhead wires.
        private static let wired: Set<String> = ["1", "2", "5", "5R", "6", "14", "21", "22", "24", "30", "31", "33", "41", "45", "49"]

        init(_ line: Line) {
            if line.id == "F" { self = .streetcar }
            else if line.mode == "bus" { self = Self.wired.contains(line.id) ? .trolleybus : .bus }
            else { self = .train }
        }
    }

    /// Faces +x. Only shapes that survive at dashboard size are always drawn:
    /// the silhouette, the eyes and one roof feature per kind. Zooming adds the rest.
    private static func drawVehicle(
        in context: GraphicsContext, size: CGSize, toy: Toy, doubleEnded: Bool,
        detail: CGFloat, color: Color
    ) {
        let half = size.width / 2
        let side = size.height / 2
        let outline = rgb(0x18252D)
        let ivory = rgb(0xFFF8E3)
        let close = detail > 0.45
        let ends: [CGFloat] = doubleEnded ? [-1, 1] : [1]

        // Twin trolley poles trail behind, so they go under the body.
        if toy == .trolleybus, !doubleEnded {
            var poles = Path()
            for y in [-side * 0.32, side * 0.32] {
                poles.move(to: CGPoint(x: 0, y: y))
                poles.addLine(to: CGPoint(x: -half - 3.2 - detail, y: y * 1.5))
            }
            context.stroke(poles, with: .color(outline), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        }

        let nose: CGFloat = side * (toy == .train ? 1 : toy == .streetcar ? 0.9 : 0.7)
        let tail: CGFloat = doubleEnded ? nose : side * (toy == .streetcar ? 0.9 : 0.45)
        let body = UnevenRoundedRectangle(
            topLeadingRadius: tail, bottomLeadingRadius: tail,
            bottomTrailingRadius: nose, topTrailingRadius: nose, style: .circular
        ).path(in: CGRect(x: -half, y: -side, width: size.width, height: size.height))
        context.fill(body.offsetBy(dx: 0, dy: 1.1), with: .color(.black.opacity(0.22)))
        context.stroke(body, with: .color(outline), lineWidth: 2.2)
        context.fill(body, with: .color(color))
        context.stroke(body, with: .color(ivory), lineWidth: 0.7)

        // Roofs sit between the eyes and the tail.
        let eye = side * 0.86
        let front = half - eye - 1.1
        let back = doubleEnded ? -front : -half + 1.9
        let middle = (back + front) / 2
        let length = front - back
        switch toy {
        case .bus, .trolleybus:
            let hatch = CGRect(x: back + 0.4, y: -side * 0.42, width: length - 0.8, height: side * 0.84)
            context.fill(rounded(hatch, radius: 1.1), with: .color(ivory))
            if close {
                var vents = Path()
                for x in [middle - length * 0.22, middle + length * 0.22] {
                    vents.addEllipse(in: circle(CGPoint(x: x, y: 0), diameter: side * 0.42))
                }
                context.fill(vents, with: .color(color))
            }
        case .train:
            // Two cars joined by a gangway that pinches the sides.
            let joint = doubleEnded ? 0 : -half * 0.16
            var gangway = Path(CGRect(x: joint - 0.8, y: -side - 0.3, width: 1.6, height: size.height + 0.6))
            context.fill(gangway, with: .color(outline))
            gangway = Path()
            for (from, to) in [(back, joint - 1.9), (joint + 1.9, front)] where to - from > 1 {
                gangway.addPath(rounded(CGRect(x: from, y: -side * 0.26, width: to - from, height: side * 0.52), radius: 0.9))
            }
            context.fill(gangway, with: .color(ivory.opacity(0.92)))
        case .streetcar:
            let roof = CGRect(x: back - 0.4, y: -side * 0.6, width: length + 0.4, height: side * 1.2)
            context.fill(rounded(roof, radius: side * 0.6), with: .color(ivory))
            let pole = Path { shape in
                shape.move(to: CGPoint(x: middle, y: 0))
                shape.addLine(to: CGPoint(x: doubleEnded ? middle : -half - 3 - detail, y: 0))
            }
            context.stroke(pole, with: .color(outline), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            context.fill(Path(ellipseIn: circle(CGPoint(x: middle, y: 0), diameter: 2)), with: .color(outline))
        }

        var whites = Path(), pupils = Path(), glints = Path()
        for end in ends {
            for y in [-side * 0.48, side * 0.48] {
                let center = CGPoint(x: end * (half - eye * 0.62), y: y)
                whites.addEllipse(in: circle(center, diameter: eye))
                pupils.addEllipse(in: circle(CGPoint(x: center.x + end * eye * 0.14, y: y * 0.94), diameter: eye * 0.56))
                glints.addEllipse(in: circle(CGPoint(x: center.x + end * eye * 0.02, y: y * 0.94 - eye * 0.12), diameter: eye * 0.2))
            }
        }
        context.stroke(whites, with: .color(outline), lineWidth: 0.7)
        context.fill(whites, with: .color(.white))
        context.fill(pupils, with: .color(outline))

        guard close else { return }
        context.fill(glints, with: .color(.white))
        if !doubleEnded {
            var lamps = Path()
            for y in [-side * 0.6, side * 0.6] {
                lamps.addEllipse(in: circle(CGPoint(x: -half + 0.9, y: y), diameter: 1.7))
            }
            context.fill(lamps, with: .color(rgb(0xFF5A4C)))
        }
    }
}
