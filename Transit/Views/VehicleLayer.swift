import SwiftUI

/// Live vehicles and the rider's position, on top of the map. Everything keeps its size on screen
/// at any zoom, and moves with the map because it is part of it.
final class VehicleLayer: UIView {
    var dark = false
    /// Screen points per artwork unit.
    var scale: CGFloat = 1 {
        didSet {
            guard scale != oldValue else { return }
            for view in views.values { view.zoom = scale }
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
    func mapMoved() { dot.rest() }

    private let dot = LocationDot(frame: CGRect(x: 0, y: 0, width: 27, height: 27))

    override init(frame: CGRect) {
        super.init(frame: frame)
        dot.isHidden = true
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Vehicles are small dots riding in their line, so the map stays readable.
    /// With a line in focus, its closest ones grow a symbol and minutes.
    func show(_ markers: [Marker], focused: Bool, names: [CGRect], stop: [CGRect], visible: CGRect) {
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
                new.zoom = scale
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
        label(focused ? markers.filter (\.isNext) : [], names: names, stop: stop, visible: visible)
    }

    private func label(_ markers: [Marker], names: [CGRect], stop: [CGRect], visible: CGRect) {
        let labelled = Set(markers.map(\.id))
        for (id, view) in views where !labelled.contains(id) { view.caption = nil }
        // The rider's dot and stop stay in view, so they count as bubbles.
        let reach = 16 / scale
        var taken = location.map { [CGRect(x: $0.x - reach, y: $0.y - reach, width: reach * 2, height: reach * 2)] } ?? []
        taken += stop
        for marker in markers {
            guard let view = views[marker.id] else { continue }
            view.caption = (marker.line.shortDestination(inbound: marker.inbound), marker.minutes.map { $0 < 1 ? "<1 min" : "\($0) min" })
            let half = 18 / scale
            let others = markers.filter { $0.id != marker.id }.map {
                CGRect(x: $0.point.x - half, y: $0.point.y - half, width: half * 2, height: half * 2)
            }
            view.avoid(names, vehicles: others, bubbles: taken, within: visible, at: marker.point, scale: scale)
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
    private let pointer = CAShapeLayer()
    private let bubble = GlassBubble()
    private var side = Side.above

    /// Screen points per artwork unit. Keeps its size on screen, except that a small one shrinks to a plain
    /// dot as the whole city comes into view.
    var zoom: CGFloat = 1 {
        didSet {
            let size = look.large ? 1 : min(1, max(0.45, 0.45 + (zoom - 0.7) * 0.9))
            transform = CGAffineTransform(scaleX: size / zoom, y: size / zoom)
            let plain = size < 0.65
            guard pointer.isHidden != plain else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            pointer.isHidden = plain
            CATransaction.commit()
        }
    }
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
        shape.fillColor = Self.standout(color, dark: look.dark).cgColor
        shape.lineJoin = .round
        shape.strokeColor = (look.dark ? UIColor(white: 0.1, alpha: 1) : .white).cgColor
        shape.lineWidth = 2.2
        shape.shadowOpacity = look.dark ? 0.7 : 0.4
        shape.shadowRadius = 2.5
        shape.shadowOffset = CGSize(width: 0, height: 1)
        guard look.large else {
            drawDot(color)
            return
        }
        let radius: CGFloat = 13.5
        let path = UIBezierPath(arcCenter: .zero, radius: radius, startAngle: 0.7, endAngle: -0.7, clockwise: true)
        path.addLine(to: CGPoint(x: radius * 1.5, y: 0))
        path.close()
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath

        let name = line.id == "F" ? "cablecar.fill" : line.mode == "bus" ? "bus.fill"
            : line.mode == "bart" || line.mode == "train" ? "tram.fill" : "lightrail.fill"
        let symbol = UIImageView(image: UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
        symbol.tintColor = Self.ink(on: Self.standout(color, dark: look.dark))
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
        let across = bubble.bounds.width / 2 + 23
        return switch side {
        case .above: CGPoint(x: 0, y: -38)
        case .below: CGPoint(x: 0, y: 38)
        case .farAbove: CGPoint(x: 0, y: -72)
        case .farBelow: CGPoint(x: 0, y: 72)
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

    /// Moves the bubble to a side that is on screen and covers no other bubble, vehicle, name or the rider, staying put while it can.
    func avoid(_ names: [CGRect], vehicles: [CGRect], bubbles: [CGRect], within visible: CGRect, at point: CGPoint, scale: CGFloat) {
        func cost(_ side: Side) -> Int {
            let area = area(on: side, at: point, scale: scale)
            // Far from its vehicle is worth it only to clear another bubble.
            return (side == .farAbove || side == .farBelow ? 3 : 0) + (bubbles.contains { $0.intersects(area) } ? 7 : 0) + (visible.contains(area) ? 0 : 5) + (vehicles.contains { $0.intersects(area) } ? 4 : 0) + (names.contains { $0.intersects(area) } ? 1 : 0)
        }
        let current = cost(side)
        guard current > 0, let clear = Side.allCases.min(by: { cost($0) < cost($1) }), cost(clear) < current else { return }
        side = clear
        UIView.animate(withDuration: 0.25) { self.bubble.center = self.center(on: clear) }
    }

    /// A dot with an arrow in it, a little wider than the line.
    private func drawDot(_ color: UIColor) {
        let radius: CGFloat = 9.8
        shape.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2), transform: nil)
        shape.shadowPath = shape.path
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 6.7, y: 0))
        for (x, y) in [(-4.6, 5.2), (-2.1, 0), (-4.6, -5.2)] { arrow.addLine(to: CGPoint(x: x, y: y)) }
        arrow.close()
        pointer.path = arrow.cgPath
        pointer.fillColor = Self.ink(on: Self.standout(color, dark: look.dark)).cgColor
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

    /// A shade apart from the line it rides on: deeper on a light map, brighter on a dark one.
    private static func standout(_ color: UIColor, dark: Bool) -> UIColor {
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return dark ? UIColor(red: r + (1 - r) * 0.3, green: g + (1 - g) * 0.3, blue: b + (1 - b) * 0.3, alpha: 1)
            : UIColor(red: r * 0.78, green: g * 0.78, blue: b * 0.78, alpha: 1)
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

    var fittingSize: CGSize { CGSize(width: ceil(label.intrinsicContentSize.width) + 26, height: 30) }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
    }
}

/// Breathes and sends out a ring now and then, like the one in Maps.
private final class LocationDot: UIView {
    private let ring = CALayer(), dot = CALayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let halo = CALayer()
        for (layer, inset) in [(ring, -7.0), (halo, -7), (dot, 3.5)] {
            layer.frame = bounds.insetBy(dx: inset, dy: inset)
            layer.cornerRadius = layer.frame.width / 2
            layer.backgroundColor = UIColor.systemBlue.cgColor
            self.layer.addSublayer(layer)
        }
        ring.opacity = 0
        halo.opacity = 0.18
        dot.borderColor = UIColor.white.cgColor
        dot.borderWidth = 3
        NotificationCenter.default.addObserver(self, selector: #selector(beat), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(beat), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        beat()
    }

    /// Holds still while the map moves, which keeps scrolling smooth.
    func rest() {
        if ring.animationKeys() != nil {
            ring.removeAllAnimations()
            dot.removeAllAnimations()
        }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(beat), object: nil)
        perform(#selector(beat), with: nil, afterDelay: 0.5)
    }

    /// Animations end when the app leaves the screen, so they start over when it returns.
    @objc private func beat() {
        ring.removeAllAnimations()
        dot.removeAllAnimations()
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        func animate(_ layer: CALayer, _ key: String, _ values: [Double], _ times: [NSNumber]) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times
            animation.duration = 2.8
            animation.repeatCount = .infinity
            animation.timingFunctions = values.dropFirst().map { _ in CAMediaTimingFunction(name: .easeInEaseOut) }
            layer.add(animation, forKey: key)
        }
        animate(dot, "transform.scale", [1, 0.84, 1], [0, 0.5, 1])
        animate(ring, "transform.scale", [0.5, 0.5, 2.1], [0, 0.45, 1])
        animate(ring, "opacity", [0, 0.4, 0], [0, 0.5, 1])
    }
}
