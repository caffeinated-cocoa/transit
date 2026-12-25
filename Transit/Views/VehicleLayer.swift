import SwiftUI

/// Live vehicles and the rider's position, on top of the map. Everything keeps its size on screen
/// at any zoom, and moves with the map because it is part of it.
final class VehicleLayer: UIView {
    var dark = false
    /// Screen points per artwork unit.
    var scale: CGFloat = 1 {
        didSet {
            guard scale != oldValue else { return }
            for view in views.values { view.unscale = 1 / scale }
            dot.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        }
    }
    var location: CGPoint? {
        didSet {
            guard location != oldValue else { return }
            dot.isHidden = location == nil
            guard let location else { return }
            if oldValue == nil { dot.center = location } else {
                UIView.animate(withDuration: 0.6) { self.dot.center = location }
            }
        }
    }

    private var views: [String: VehicleView] = [:]
    private let dot = LocationDot(frame: CGRect(x: 0, y: 0, width: 22, height: 22))

    override init(frame: CGRect) {
        super.init(frame: frame)
        dot.isHidden = true
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Vehicles are small dots riding in their line, so the map stays readable.
    /// With a line in focus, its closest ones grow a symbol and minutes.
    func show(_ markers: [Marker], focused: Bool, names: [CGRect], visible: CGRect) {
        var gone = views
        for marker in markers {
            let look = VehicleView.Look(line: marker.line.id, large: focused && marker.isNext, dark: dark)
            var view = gone.removeValue(forKey: marker.id)
            if let current = view, current.look != look {
                current.leave()
                view = nil
            }
            let shown = view ?? {
                let new = VehicleView(look, line: marker.line)
                new.unscale = 1 / scale
                insertSubview(new, belowSubview: dot)
                views[marker.id] = new
                new.center = marker.point
                new.enter()
                return new
            }()
            shown.center = marker.point
            shown.heading = marker.angle
        }
        for (id, view) in gone {
            views[id] = nil
            view.leave()
        }
        label(focused ? markers.filter (\.isNext) : [], names: names, visible: visible)
    }

    private func label(_ markers: [Marker], names: [CGRect], visible: CGRect) {
        let labelled = Set(markers.map(\.id))
        for (id, view) in views where !labelled.contains(id) { view.caption = nil }
        // The rider's dot is drawn on top, so it counts as a bubble.
        let reach = 13 / scale
        var taken = location.map { [CGRect(x: $0.x - reach, y: $0.y - reach, width: reach * 2, height: reach * 2)] } ?? []
        for marker in markers {
            guard let view = views[marker.id] else { continue }
            view.caption = (marker.line.shortDestination(inbound: marker.inbound), marker.minutes.map { $0 < 1 ? "Now" : "\($0) min" })
            let half = 14 / scale
            let others = markers.filter { $0.id != marker.id }.map {
                CGRect(x: $0.point.x - half, y: $0.point.y - half, width: half * 2, height: half * 2)
            }
            view.avoid(names + others, bubbles: taken, within: visible, at: marker.point, scale: scale)
            taken.append(view.bubbleArea(at: marker.point, scale: scale))
        }
    }
}

/// A dot with an arrow, or a larger drop with an upright symbol, pointing the way it travels.
private final class VehicleView: UIView {
    struct Look: Equatable {
        let line: String
        let large: Bool
        let dark: Bool
    }

    /// The farther ones are for a crowd. Bubbles never overlap.
    private enum Side: CaseIterable { case above, below, right, left, farAbove, farBelow }

    let look: Look
    private let body = UIView()
    private let shape = CAShapeLayer()
    private let bubble = GlassBubble()
    private var side = Side.above

    var unscale: CGFloat = 1 { didSet { transform = CGAffineTransform(scaleX: unscale, y: unscale) } }
    var heading: CGFloat = 0 {
        didSet {
            guard heading != oldValue else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shape.setAffineTransform(CGAffineTransform(rotationAngle: heading))
            CATransaction.commit()
        }
    }
    /// Where it's headed, and the time when it is still on its way.
    var caption: (way: String, time: String?)? {
        didSet {
            guard caption?.way != oldValue?.way || caption?.time != oldValue?.time else { return }
            if let caption {
                bubble.show(caption.way, caption.time)
                layoutBubble()
            }
            let show = caption != nil
            UIView.animate(springDuration: 0.35, bounce: show ? 0.3 : 0) {
                self.bubble.isShown = show
                self.bubble.transform = show ? .identity : CGAffineTransform(scaleX: 0.6, y: 0.6)
            }
        }
    }

    init(_ look: Look, line: Line) {
        self.look = look
        super.init(frame: .zero)
        let color = Self.color(line, dark: look.dark)
        addSubview(body)
        body.layer.addSublayer(shape)
        shape.fillColor = color.cgColor
        shape.lineJoin = .round
        shape.strokeColor = (look.dark ? UIColor(white: 0.1, alpha: 1) : .white).cgColor
        shape.lineWidth = 2
        shape.shadowOpacity = look.dark ? 0.5 : 0.25
        shape.shadowRadius = 1.5
        shape.shadowOffset = .zero
        guard look.large else {
            drawDot(color)
            return
        }
        let radius: CGFloat = 9.5
        let path = UIBezierPath(arcCenter: .zero, radius: radius, startAngle: 0.7, endAngle: -0.7, clockwise: true)
        path.addLine(to: CGPoint(x: radius * 1.5, y: 0))
        path.close()
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath

        let name = line.id == "F" ? "cablecar.fill" : line.mode == "bus" ? "bus.fill"
            : line.mode == "bart" || line.mode == "train" ? "tram.fill" : "lightrail.fill"
        let symbol = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)))
        symbol.tintColor = Self.ink(on: color)
        symbol.sizeToFit()
        symbol.center = .zero
        body.addSubview(symbol)

        bubble.color = color
        bubble.overrideUserInterfaceStyle = look.dark ? .dark : .light
        bubble.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        addSubview(bubble)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func layoutBubble() {
        bubble.bounds.size = bubble.fittingSize
        bubble.center = center(on: side)
    }

    private func center(on side: Side) -> CGPoint {
        let across = bubble.bounds.width / 2 + 18
        return switch side {
        case .above: CGPoint(x: 0, y: -32)
        case .below: CGPoint(x: 0, y: 32)
        case .farAbove: CGPoint(x: 0, y: -64)
        case .farBelow: CGPoint(x: 0, y: 64)
        case .right: CGPoint(x: across, y: 0)
        case .left: CGPoint(x: -across, y: 0)
        }
    }

    /// The bubble's place on the map, in artwork units.
    func bubbleArea(at point: CGPoint, scale: CGFloat) -> CGRect { area(on: side, at: point, scale: scale) }

    private func area(on side: Side, at point: CGPoint, scale: CGFloat) -> CGRect {
        let center = center(on: side), size = bubble.bounds.size
        return CGRect(x: point.x + (center.x - size.width / 2) / scale, y: point.y + (center.y - size.height / 2) / scale,
                      width: size.width / scale, height: size.height / scale)
    }

    /// Moves the bubble to a side that is on screen and covers no other bubble, name or the rider, staying put while it can.
    func avoid(_ names: [CGRect], bubbles: [CGRect], within visible: CGRect, at point: CGPoint, scale: CGFloat) {
        func cost(_ side: Side) -> Int {
            let area = area(on: side, at: point, scale: scale)
            // Far from its vehicle is worth it only to clear another bubble.
            return (side == .farAbove || side == .farBelow ? 3 : 0) + (bubbles.contains { $0.intersects(area) } ? 4 : 0) + (visible.contains(area) ? 0 : 2) + (names.contains { $0.intersects(area) } ? 1 : 0)
        }
        let current = cost(side)
        guard current > 0, let clear = Side.allCases.min(by: { cost($0) < cost($1) }), cost(clear) < current else { return }
        side = clear
        UIView.animate(withDuration: 0.25) { self.bubble.center = self.center(on: clear) }
    }

    /// A dot with an arrow in it, a little wider than the line.
    private func drawDot(_ color: UIColor) {
        let radius: CGFloat = 8.5
        shape.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
        shape.shadowPath = shape.path
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 5.8, y: 0))
        for (x, y) in [(-4, 4.5), (-1.8, 0), (-4, -4.5)] { arrow.addLine(to: CGPoint(x: x, y: y)) }
        arrow.close()
        let pointer = CAShapeLayer()
        pointer.path = arrow.cgPath
        pointer.fillColor = Self.ink(on: color).cgColor
        shape.addSublayer(pointer)
    }

    func enter() {
        body.alpha = 0
        body.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
        UIView.animate(springDuration: 0.4, bounce: 0.25) {
            self.body.alpha = 1
            self.body.transform = .identity
        }
    }

    func leave() {
        UIView.animate(withDuration: 0.25) {
            self.body.alpha = 0
            self.bubble.isShown = false
        } completion: { _ in self.removeFromSuperview() }
    }

    private static func color(_ line: Line, dark: Bool) -> UIColor {
        let color = UIColor(line.serviceColor)
        guard dark else { return color }
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * 0.77 + 0.23, green: g * 0.77 + 0.23, blue: b * 0.77 + 0.23, alpha: 1)
    }

    private static func ink(on color: UIColor) -> UIColor {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ value: CGFloat) -> CGFloat { value <= 0.04 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) > 0.3 ? UIColor(white: 0.08, alpha: 1) : .white
    }
}

/// Glass in the line's color. Glass can't fade by alpha, so it comes and goes by its effect.
private final class GlassBubble: UIVisualEffectView {
    var color = UIColor.clear
    var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            let glass = UIGlassEffect(style: .regular)
            // Light enough to see the map through.
            glass.tintColor = color.withAlphaComponent(0.5)
            effect = isShown ? glass : nil
            label.alpha = isShown ? 1 : 0
        }
    }

    private let label = UILabel()

    init() {
        super.init(effect: nil)
        cornerConfiguration = .capsule()
        label.alpha = 0
        label.textAlignment = .center
        contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ way: String, _ time: String?) {
        let text = NSMutableAttributedString(string: way, attributes: [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: UIColor.label.withAlphaComponent(0.8),
        ])
        if let time {
            text.append(NSAttributedString(string: "  " + time, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold), .foregroundColor: UIColor.label,
            ]))
        }
        label.attributedText = text
    }

    var fittingSize: CGSize { CGSize(width: ceil(label.intrinsicContentSize.width) + 22, height: 28) }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
    }
}

private final class LocationDot: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let halo = CALayer(), dot = CALayer()
        halo.frame = bounds.insetBy(dx: -6, dy: -6)
        halo.cornerRadius = halo.frame.width / 2
        halo.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.18).cgColor
        dot.frame = bounds.insetBy(dx: 3, dy: 3)
        dot.cornerRadius = dot.frame.width / 2
        dot.backgroundColor = UIColor.systemBlue.cgColor
        dot.borderColor = UIColor.white.cgColor
        dot.borderWidth = 2.5
        layer.addSublayer(halo)
        layer.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError() }
}
