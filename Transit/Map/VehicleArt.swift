import SwiftUI

/// The animated layer: each vehicle is a fat route-colored drop whose point leads along the
/// track, holding an upright SF Symbol. The rider's next ones also get a bubble.
extension Drawing {
    static func vehicles(
        _ context: inout GraphicsContext, markers: [Marker], scale: CGFloat, dark: Bool,
        insets: EdgeInsets = EdgeInsets(), rider: CGPoint? = nil
    ) {
        // Everything here is laid out in screen space: screen points, unaffected by panning.
        let scale = max(scale, 0.08)
        let visible = visibleRect(context)
        var screen = context
        screen.scaleBy(x: 1 / scale, y: 1 / scale)
        let onScreen = CGRect(
            x: visible.minX * scale, y: visible.minY * scale,
            width: visible.width * scale, height: visible.height * scale
        ).insetBy(dx: -24, dy: -24)
        func position(_ marker: Marker) -> CGPoint {
            CGPoint(x: marker.point.x * scale, y: marker.point.y * scale)
        }
        var colors: [String: Color] = [:]
        func color(_ line: Line) -> Color {
            if let color = colors[line.id] { return color }
            let color = routeColor(line, in: context, dark: dark)
            colors[line.id] = color
            return color
        }
        // The rider's next vehicles go on top.
        func layer(_ marker: Marker) -> Int {
            marker.role == .next ? 2 : VehicleLayout.isDot(marker, scale: scale) ? 0 : 1
        }
        let shown = markers.filter { onScreen.contains(position($0)) }
            .sorted { layer($0) == layer($1) ? $0.id < $1.id : layer($0) < layer($1) }

        let callouts = VehicleLayout.callouts(markers, scale: scale, visible: visible, insets: insets, rider: rider)
        // Pointers go under the vehicles and bubbles, so that a long leader never strikes through one.
        for callout in callouts {
            let radius = VehicleLayout.size(callout.marker, scale: scale).width / 2
            drawPointer(callout, to: position(callout.marker), radius: radius, in: screen, dark: dark)
        }

        for marker in shown {
            let center = position(marker)
            if VehicleLayout.isDot(marker, scale: scale) {
                // An arrowhead in the line's color, so it can't pass for a stop.
                let turn = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: marker.angle)
                let arrow = Path { shape in
                    shape.addLines([CGPoint(x: 5.5, y: 0), CGPoint(x: -4, y: 4.4), CGPoint(x: -2, y: 0), CGPoint(x: -4, y: -4.4)])
                    shape.closeSubpath()
                }.applying(turn)
                screen.stroke(arrow, with: .color(dark ? rgb(0x22292A) : rgb(0xFFFDF4)), style: StrokeStyle(lineWidth: 5, lineJoin: .round))
                screen.stroke(arrow, with: .color(color(marker.line)), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                screen.fill(arrow, with: .color(color(marker.line)))
                continue
            }
            var local = screen
            local.translateBy(x: center.x, y: center.y)
            drawMarker(
                in: local, angle: marker.angle, size: VehicleLayout.size(marker, scale: scale),
                line: marker.line, color: color(marker.line), dark: dark
            )
        }

        drawMinutes(shown, callouts: callouts, scale: scale, visible: visible, insets: insets, in: screen, dark: dark)
        for callout in callouts {
            drawBubble(callout, color: color(callout.marker.line), in: screen, dark: dark)
        }
    }

    /// `context` is in screen points, centered on the vehicle, so the shadow and symbol stay upright.
    /// A route-colored drop whose point leads along the track, with an upright SF Symbol.
    private static func drawMarker(
        in context: GraphicsContext, angle: CGFloat, size: CGSize, line: Line, color: Color, dark: Bool
    ) {
        let radius = size.width / 2
        let drop = Path {
            $0.addArc(center: .zero, radius: radius, startAngle: .radians(Double(angle) + 0.66),
                      endAngle: .radians(Double(angle) - 0.66), clockwise: false)
            $0.addLine(to: CGPoint(x: cos(angle) * radius * 1.5, y: sin(angle) * radius * 1.5))
            $0.closeSubpath()
        }
        let small = radius < 11
        var shadow = context
        shadow.addFilter(.shadow(color: .black.opacity(dark ? 0.6 : 0.3), radius: 2, y: 1.8))
        shadow.stroke(drop, with: .color(rgb(0x17242C)), style: StrokeStyle(lineWidth: small ? 4 : 6, lineCap: .round, lineJoin: .round))
        context.stroke(drop, with: .color(rgb(0xFFFDF4)), style: StrokeStyle(lineWidth: small ? 2 : 3, lineCap: .round, lineJoin: .round))
        context.fill(drop, with: .color(color))
        let name = line.id == "F" ? "cablecar.fill" : line.mode == "bus" ? "bus.fill"
            : line.mode == "bart" || line.mode == "train" ? "tram.fill" : "lightrail.fill"
        context.draw(
            Text(Image(systemName: name))
                .font(.system(size: radius * 1.15, weight: .bold))
                .foregroundColor(ink(on: color, in: context)),
            at: .zero
        )
    }

    private static func ink(on color: Color, in context: GraphicsContext) -> Color {
        let fill = color.resolve(in: context.environment)
        let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
        return luminance > 0.32 ? rgb(0x111C20) : .white
    }

    private static func bubbleFill(_ dark: Bool) -> Color { rgb(dark ? 0x263238 : 0xFFFEFA) }
    private static func bubbleEdge(_ dark: Bool) -> Color { dark ? rgb(0x8FA2AA) : rgb(0x17242C).opacity(0.55) }

    /// A small tail when the bubble is beside its vehicle, a leader line when it is farther off.
    private static func drawPointer(
        _ callout: VehicleLayout.Callout, to vehicle: CGPoint, radius: CGFloat, in context: GraphicsContext, dark: Bool
    ) {
        let rect = callout.rect
        let inner = rect.insetBy(dx: 9, dy: 8)
        let from = CGPoint(
            x: min(max(vehicle.x, inner.minX), inner.maxX), y: min(max(vehicle.y, inner.minY), inner.maxY)
        )
        let length = hypot(vehicle.x - from.x, vehicle.y - from.y)
        guard length > 1 else { return }
        let dx = (vehicle.x - from.x) / length, dy = (vehicle.y - from.y) / length
        let edge = min(abs(dx) > 0.001 ? (rect.width / 2) / abs(dx) : .infinity,
                       abs(dy) > 0.001 ? (rect.height / 2) / abs(dy) : .infinity)
        let line = dark ? rgb(0xC3CFD3) : rgb(0x17242C)
        if length - min(edge, length) < 28 {
            // Its tip tucks just under the rim of the marker.
            let tip = CGPoint(x: vehicle.x - dx * radius * 0.75, y: vehicle.y - dy * radius * 0.75)
            let tail = Path {
                $0.addLines([
                    CGPoint(x: from.x - dy * 6, y: from.y + dx * 6), tip,
                    CGPoint(x: from.x + dy * 6, y: from.y - dx * 6),
                ])
                $0.closeSubpath()
            }
            context.stroke(tail, with: .color(line), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            context.fill(tail, with: .color(bubbleFill(dark)))
        } else {
            let leader = Path { $0.move(to: from); $0.addLine(to: vehicle) }
            context.stroke(leader, with: .color(bubbleFill(dark)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            context.stroke(leader, with: .color(line), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
    }

    private static func drawBubble(
        _ callout: VehicleLayout.Callout, color: Color, in context: GraphicsContext, dark: Bool
    ) {
        let rect = callout.rect
        let shape = rounded(rect, radius: 7)
        var shadow = context
        shadow.addFilter(.shadow(color: .black.opacity(dark ? 0.55 : 0.22), radius: 2.5, y: 1.2))
        shadow.fill(shape, with: .color(bubbleFill(dark)))
        context.stroke(shape, with: .color(bubbleEdge(dark)), lineWidth: 1.2)

        let badge = CGRect(x: rect.minX + 3, y: rect.minY + 3, width: callout.badgeWidth, height: rect.height - 6)
        context.fill(rounded(badge, radius: 4.5), with: .color(color))
        context.draw(
            Text(verbatim: callout.marker.line.serviceBadge)
                .font(.system(size: 11.5, weight: .heavy, design: .rounded))
                .foregroundColor(ink(on: color, in: context)),
            at: CGPoint(x: badge.midX, y: badge.midY)
        )
        if let time = callout.time {
            context.draw(
                Text(verbatim: time)
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundColor(dark ? rgb(0xF3F5F0) : rgb(0x17242C)),
                at: CGPoint(x: (badge.maxX + rect.maxX) / 2, y: rect.midY)
            )
        }
    }

    /// Minutes beside the other vehicles of a selected line, only where nothing is in the way.
    private static func drawMinutes(
        _ markers: [Marker], callouts: [VehicleLayout.Callout], scale: CGFloat, visible: CGRect,
        insets: EdgeInsets, in context: GraphicsContext, dark: Bool
    ) {
        let others = markers.filter { $0.role == .normal && $0.arrival != nil }
        guard !others.isEmpty else { return }
        let area = VehicleLayout.safeArea(scale: scale, visible: visible, insets: insets)
        var taken = callouts.map(\.rect) + markers.map {
            VehicleLayout.bounds($0, at: CGPoint(x: $0.point.x * scale, y: $0.point.y * scale), scale: scale)
        }
        for marker in others {
            guard let time = VehicleLayout.time(marker) else { continue }
            let center = CGPoint(x: marker.point.x * scale, y: marker.point.y * scale)
            let vehicle = VehicleLayout.bounds(marker, at: center, scale: scale)
            let size = CGSize(width: VehicleLayout.textWidth(time, size: 9.5) + 6, height: 13)
            let spots = [
                CGPoint(x: center.x - size.width / 2, y: vehicle.maxY + 1),
                CGPoint(x: center.x - size.width / 2, y: vehicle.minY - size.height - 1),
                CGPoint(x: vehicle.maxX + 1, y: center.y - size.height / 2),
                CGPoint(x: vehicle.minX - size.width - 1, y: center.y - size.height / 2),
            ].map { CGRect(origin: $0, size: size) }
            guard let rect = spots.first(where: { spot in
                area.contains(spot) && !taken.contains { $0.intersects(spot) }
            }) else { continue }
            taken.append(rect)
            context.fill(rounded(rect, radius: 4), with: .color(bubbleFill(dark).opacity(0.92)))
            context.draw(
                Text(verbatim: time)
                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundColor(dark ? rgb(0xF3F5F0) : rgb(0x17242C)),
                at: CGPoint(x: rect.midX, y: rect.midY)
            )
        }
    }
}
