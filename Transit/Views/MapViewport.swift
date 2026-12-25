import SwiftUI
import CoreLocation

/// The interactive map: a native scroll view over pre-drawn tiles, with live vehicles on top.
struct MapViewport: UIViewRepresentable {
    /// A request to move the map. Each new `id` is carried out once.
    struct Move: Equatable {
        enum Target { case rider, line, network }
        var id = 0
        var target = Target.rider
    }

    let tracks: [Track]
    let places: [Place]
    let location: CGPoint?
    /// The rider's position, or home, used to pick out the next vehicles.
    let focus: CLLocationCoordinate2D?
    let motion: Motion
    let demo: Bool
    /// The `Track.line.id` in focus; everything else recedes.
    @Binding var selectedLine: String?
    let move: Move
    /// Screen area covered by controls. The map centers in what remains.
    let insets: EdgeInsets
    /// Puts the map together in front of the rider, once per launch.
    var opens = false
    /// The rider's position is on its way.
    var locating = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Keep vehicle positions identical across light/dark gallery comparisons.
    static let galleryTime: Date? = ProcessInfo.processInfo.arguments.contains("-gallery-frame")
        ? Date(timeIntervalSinceReferenceDate: 75) : nil

    func makeUIView(context: Context) -> MapView { MapView() }

    func updateUIView(_ view: MapView, context: Context) {
        view.onSelect = { selectedLine = $0 }
        view.show(MapView.Content(
            tracks: tracks, places: places, location: location, focus: focus, motion: motion, demo: demo,
            selected: selectedLine, move: move, insets: insets, dark: colorScheme == .dark,
            active: scenePhase == .active, reduceMotion: reduceMotion, opens: opens, locating: locating
        ))
    }

    static func dismantleUIView(_ view: MapView, coordinator: ()) { view.stop() }
}

/// Coordinates inside `world` are artwork units; the scroll view's zoom is screen points per unit.
final class MapView: UIView, UIScrollViewDelegate {
    struct Content {
        let tracks: [Track]
        let places: [Place]
        let location: CGPoint?
        let focus: CLLocationCoordinate2D?
        let motion: Motion
        let demo: Bool
        let selected: String?
        let move: MapViewport.Move
        let insets: EdgeInsets
        let dark: Bool
        let active: Bool
        let reduceMotion: Bool
        let opens: Bool
        let locating: Bool
    }

    /// The lines that were near the rider last time.
    static let nearKey = "transit.near"

    /// Whether the map has put itself together since the app launched.
    static var hasOpened = false

    /// Everything the rider can pan to.
    private static let region = CGRect(x: -700, y: -900, width: 2_200, height: 2_600)
    /// The city itself, which the map opens on.
    private static let city = CGRect(x: 18, y: 56, width: 604, height: 660)
    /// Close enough to see each stop and vehicle.
    private static let riderScale: CGFloat = 2.4
    /// The closest that a few chosen lines are framed.
    private static let networkScale: CGFloat = 1.3
    /// A focused line is never shown smaller than this.
    private static let widestFocus: CGFloat = 0.85

    var onSelect: (String?) -> Void = { _ in }
    private let scroll = UIScrollView()
    private let world = UIView()
    private let vehicles = VehicleLayer()
    /// Oldest first. More than one only while the newest fades in.
    private var tiles: [TileSet] = []
    private var content: Content?
    private var styleKey = ""
    private var riderFocus: Motion.Focus?
    private var link: CADisplayLink?
    private var placed = false
    private var opening: UIHostingController<MapOpening>?
    /// The map changed while it was putting itself together.
    private var isOutdated = false
    private var lastSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.decelerationRate = .normal
        scroll.scrollsToTop = false
        world.frame = CGRect(origin: .zero, size: Self.region.size)
        world.bounds.origin = Self.region.origin
        scroll.addSubview(world)
        scroll.contentSize = Self.region.size
        vehicles.frame = Self.region
        vehicles.bounds.origin = Self.region.origin
        vehicles.isUserInteractionEnabled = false
        world.addSubview(vehicles)
        addSubview(scroll)

        let double = UITapGestureRecognizer(target: self, action: #selector(zoomIn))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tap))
        single.require(toFail: double)
        scroll.addGestureRecognizer(double)
        scroll.addGestureRecognizer(single)

        isAccessibilityElement = true
        accessibilityLabel = "Transit map"
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Content

    func show(_ new: Content) {
        let old = content
        content = new
        let previouslyNear = riderFocus?.near ?? []
        riderFocus = new.focus.map { new.motion.focus(lat: $0.latitude, lon: $0.longitude, keeping: previouslyNear) }
        if new.opens, !new.demo, new.location != nil, let near = riderFocus?.near, near != previouslyNear {
            UserDefaults.standard.set(near.sorted(), forKey: Self.nearKey)
        }
        backgroundColor = UIColor(Drawing.Ink(dark: new.dark).land)
        vehicles.location = new.location
        vehicles.dark = new.dark

        let key = Self.key(new, quiet: quiet, stop: riderStop)
        if key != styleKey {
            styleKey = key
            if placed { redraw() }
        }
        place()
        if placed, let old, old.move.id != new.move.id {
            switch new.move.target {
            case .rider: centerOnRider()
            case .line: frameLine()
            case .network:
                let network = network
                go(to: CGPoint(x: network.midX, y: network.midY), scale: min(scale(toFit: network), Self.networkScale), animated: true)
            }
        }
        updateLink()
        step()
    }

    /// Lines out of walking distance recede, even when none is nearby.
    private var quiet: Set<String> {
        guard let content else { return [] }
        let lines = Set(content.tracks.map(\.line.id))
        var near = riderFocus?.near ?? []
        // Until the rider is found, they are most likely where they were.
        if content.locating, let last = UserDefaults.standard.stringArray(forKey: Self.nearKey) { near = lines.intersection(last) }
        return riderFocus != nil || !near.isEmpty ? lines.subtracting(near) : []
    }

    /// Where the times of the selected line are for, under the name it has in the panel.
    private var riderStop: Drawing.RiderStop? {
        guard let content, let id = content.selected, let riderFocus, let found = content.motion.stop(on: id, focus: riderFocus),
              let track = content.tracks.first(where: { $0.line.id == id }) else { return nil }
        // Exactly on a stop that's already drawn there. Every station of BART and Caltrain is.
        let rail = track.line.mode == "bart" || track.line.mode == "train"
        let drawn = track.stops.map(\.point).min { hypot($0.x - found.point.x, $0.y - found.point.y) < hypot($1.x - found.point.x, $1.y - found.point.y) }
        let point = drawn.flatMap { hypot($0.x - found.point.x, $0.y - found.point.y) < (rail ? 40 : 6) ? $0 : nil } ?? found.point
        // In coarse steps, so that walking doesn't redraw the map.
        let rider = content.location.map { CGPoint(x: ($0.x / 6).rounded() * 6, y: ($0.y / 6).rounded() * 6) }
        return Drawing.RiderStop(name: Departures.displayName(found.stop.name), point: point, rider: rider)
    }

    private static func key(_ content: Content, quiet: Set<String>, stop: Drawing.RiderStop?) -> String {
        let lines = content.tracks.map(\.line.id).joined(separator: ",")
        let places = content.places.map { "\($0.name)\($0.icon)\($0.lat)\($0.lon)" }.joined()
        return "\(lines)|\(places)|\(content.selected ?? "")|\(stop.map { "\($0.name)\($0.point)\($0.rider ?? .zero)" } ?? "")|\(quiet.sorted())|\(content.dark)"
    }

    // MARK: - Camera

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.size != lastSize else { return }
        finishOpening()
        let center = placed ? self.center(of: lastSize) : nil
        lastSize = bounds.size
        scroll.frame = bounds
        scroll.minimumZoomScale = max(bounds.width / Self.region.width, bounds.height / Self.region.height, scale(toFit: Self.city) * 0.5)
        scroll.maximumZoomScale = 5
        // Rotating keeps the same spot in the middle.
        if let center { go(to: center, scale: scroll.zoomScale, animated: false) }
        place()
    }

    /// The part of the screen that controls leave free.
    private func open(_ size: CGSize) -> CGRect {
        let insets = content?.insets ?? EdgeInsets()
        return CGRect(x: insets.leading, y: insets.top, width: max(1, size.width - insets.leading - insets.trailing),
                      height: max(1, size.height - insets.top - insets.bottom))
    }

    private func center(of size: CGSize) -> CGPoint {
        let open = open(size)
        return CGPoint(x: (scroll.contentOffset.x + open.midX) / scroll.zoomScale + Self.region.minX,
                       y: (scroll.contentOffset.y + open.midY) / scroll.zoomScale + Self.region.minY)
    }

    private var network: CGRect {
        // BART and Caltrain go on for miles.
        let points = content?.tracks.flatMap(\.points).filter(Self.city.contains) ?? []
        guard let first = points.first else { return CGRect(x: 0, y: 0, width: 660, height: 700) }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -28, dy: -28)
    }

    private func scale(toFit area: CGRect) -> CGFloat {
        let open = open(bounds.size)
        return min(open.width / area.width, open.height / area.height)
    }

    /// Opens on the whole city, to get oriented. The location button moves in from there.
    private func place() {
        // Not before `layoutSubviews` has sized the scroll view.
        guard bounds.width > 0, lastSize == bounds.size, content != nil else { return }
        guard !placed else { return }
        placed = true
        go(to: CGPoint(x: Self.city.midX, y: Self.city.midY), scale: scale(toFit: Self.city), animated: false)
    }

    /// Whether this map still has to put itself together.
    private var willOpen: Bool {
        guard let content, content.opens, !Self.hasOpened else { return false }
        return !content.reduceMotion && !UIAccessibility.isVoiceOverRunning && MapViewport.galleryTime == nil
    }

    /// Sits between the map and its vehicles, so either can carry on without it.
    private func startOpening(_ plan: Drawing.Plan) {
        let scale = scroll.zoomScale, area = visible
        let host = UIHostingController(rootView: MapOpening(plan: plan, scale: scale, origin: area.origin) { [weak self] in
            self?.finishOpening()
        })
        host.safeAreaRegions = []
        host.view.isUserInteractionEnabled = false
        host.view.bounds.size = bounds.size
        host.view.center = CGPoint(x: area.midX, y: area.midY)
        host.view.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
        world.insertSubview(host.view, belowSubview: vehicles)
        opening = host
        vehicles.alpha = 0
    }

    /// Vehicles come last. Moving the map brings them right away.
    private func finishOpening() {
        guard let host = opening else { return }
        opening = nil
        // The map is drawn only now, as both at once would stutter. It goes over the opening, which shows
        // through until each tile is ready.
        if let map = tiles.last {
            world.insertSubview(map.view, aboveSubview: host.view)
            map.cover(visible, spare: 0)
        }
        UIView.animate(withDuration: 0.12, delay: 0, options: [.allowUserInteraction]) { self.vehicles.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { host.view.removeFromSuperview() }
        guard isOutdated else { return }
        isOutdated = false
        // Gently, now that the map stands still.
        redraw(over: 0.6)
    }

    private func centerOnRider() {
        guard let focus = content?.focus else { return }
        go(to: Schematic.project(lat: focus.latitude, lon: focus.longitude), scale: Self.riderScale, animated: true)
    }

    /// Goes to the line's closest stop, with the rider and the vehicles coming their way where they fit.
    private func frameLine() {
        guard let content, let track = content.tracks.first(where: { $0.line.id == content.selected }) else { return }
        let open = open(bounds.size)
        func fit(_ area: CGRect) -> CGFloat { min(open.width / (area.width + 110), open.height / (area.height + 110)) }
        var area: CGRect
        var extras = markers().map(\.point)
        if let focus = content.focus {
            let rider = Schematic.project(lat: focus.latitude, lon: focus.longitude)
            guard let stop = riderStop else { return }
            // With room for its name on either side.
            area = CGRect(origin: stop.point, size: .zero).insetBy(dx: -80, dy: 0)
            extras.insert(rider, at: 0)
        } else {
            guard let first = track.points.first else { return }
            area = CGRect(origin: first, size: .zero)
            extras = track.points.filter(Self.city.contains)
        }
        for point in extras {
            let wider = area.union(CGRect(origin: point, size: .zero))
            if fit(wider) >= Self.widestFocus { area = wider }
        }
        go(to: CGPoint(x: area.midX, y: area.midY), scale: min(max(fit(area), Self.widestFocus), 1.6), animated: true)
    }

    private func go(to point: CGPoint, scale: CGFloat, animated: Bool) {
        let scale = min(max(scale, scroll.minimumZoomScale), scroll.maximumZoomScale)
        let middle = open(bounds.size)
        func apply() {
            scroll.zoomScale = scale
            let limit = CGPoint(x: Self.region.width * scale - bounds.width, y: Self.region.height * scale - bounds.height)
            scroll.contentOffset = CGPoint(x: min(max(0, (point.x - Self.region.minX) * scale - middle.midX), limit.x),
                                           y: min(max(0, (point.y - Self.region.minY) * scale - middle.midY), limit.y))
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            apply()
            redraw()
            return
        }
        finishOpening()
        UIView.animate(springDuration: 0.55, bounce: 0, options: [.allowUserInteraction], animations: apply)
        redraw()
    }

    // MARK: - Tiles

    private var visible: CGRect { world.convert(bounds, from: self) }

    /// Draws a fresh set of tiles for the current zoom and look, then fades it in over the old one.
    private func redraw(over duration: TimeInterval = 0.22) {
        guard let content, bounds.width > 0 else { return }
        guard opening == nil else { return isOutdated = true }
        let style = Drawing.Style(tracks: content.tracks, places: content.places,
                                  selected: content.selected, quiet: quiet, riderStop: riderStop, dark: content.dark)
        let set = TileSet(style: style, scale: scroll.zoomScale, region: Self.region)
        world.insertSubview(set.view, belowSubview: vehicles)
        if willOpen { startOpening(set.plan) }
        if content.opens { Self.hasOpened = true }
        if opening == nil { set.cover(visible, spare: 0) }
        let old = tiles
        tiles.append(set)
        guard !old.isEmpty else { return }
        set.view.alpha = 0
        UIView.animate(withDuration: duration, delay: 0.04, options: [.allowUserInteraction, .curveEaseInOut]) {
            set.view.alpha = 1
        } completion: { _ in
            old.forEach { $0.view.removeFromSuperview() }
            self.tiles.removeAll { tile in old.contains { $0 === tile } }
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { finishOpening() }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { finishOpening() }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { world }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if opening == nil { tiles.last?.cover(visible, spare: 160 / scroll.zoomScale) }
        vehicles.mapMoved()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        vehicles.scale = scroll.zoomScale
        guard let set = tiles.last, tiles.count == 1 else { return }
        // Far into a pinch the old names are too large or small to leave until it ends.
        if !(0.6...1.75).contains(scroll.zoomScale / set.scale) { redraw() }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        // Settles on the whole city when a pinch ends close to it.
        let whole = self.scale(toFit: Self.city), middle = center(of: bounds.size)
        if abs(log(scale / whole)) < 0.16, hypot(middle.x - Self.city.midX, middle.y - Self.city.midY) < 220 {
            if abs(scale / whole - 1) > 0.005 { UIImpactFeedbackGenerator(style: .light, view: self).impactOccurred() }
            return go(to: CGPoint(x: Self.city.midX, y: Self.city.midY), scale: whole, animated: true)
        }
        if let set = tiles.last, abs(set.scale / scale - 1) > 0.01 { redraw() }
    }

    // MARK: - Taps

    @objc private func zoomIn(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: world), scale = min(scroll.zoomScale * 2, scroll.maximumZoomScale)
        let screen = gesture.location(in: self), middle = open(bounds.size)
        // Keep the tapped spot under the finger.
        go(to: CGPoint(x: point.x - (screen.x - middle.midX) / scale, y: point.y - (screen.y - middle.midY) / scale), scale: scale, animated: true)
    }

    @objc private func tap(_ gesture: UITapGestureRecognizer) {
        guard let content else { return }
        let point = gesture.location(in: world), scale = scroll.zoomScale
        func reach(_ other: CGPoint) -> CGFloat { hypot(point.x - other.x, point.y - other.y) * scale }
        if let marker = markers().min(by: { reach($0.point) < reach($1.point) }), reach(marker.point) <= 20 {
            onSelect(marker.line.id)
            return
        }
        // Lines share the subway trunk, so tapping it again moves on to the next one.
        let distances = content.tracks.map { (id: $0.line.id, distance: nearestPoint(to: point, on: $0.points).distance) }
        guard let closest = distances.map(\.distance).min(), closest * scale <= 18 else {
            onSelect(nil)
            return
        }
        let candidates = distances.filter { $0.distance <= closest + 1 }.map(\.id)
        if let index = candidates.firstIndex(where: { $0 == content.selected }) {
            onSelect(candidates.count > 1 ? candidates[(index + 1) % candidates.count] : nil)
        } else {
            onSelect(candidates[0])
        }
    }

    // MARK: - Vehicles

    private func markers() -> [Marker] {
        guard let content else { return [] }
        return content.motion.markers(at: MapViewport.galleryTime ?? .now, demo: content.demo, focus: riderFocus, selected: content.selected)
    }

    private func updateLink() {
        let run = content?.active == true && MapViewport.galleryTime == nil
        if run, link == nil {
            let link = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.fire))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if !run {
            stop()
        }
        link?.preferredFrameRateRange = content?.reduceMotion == true
            ? CAFrameRateRange(minimum: 1, maximum: 1) : CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    fileprivate func step() {
        guard placed, opening == nil, let content else { return }
        vehicles.scale = scroll.zoomScale
        vehicles.show(markers(), focused: content.selected != nil, names: content.selected == nil ? [] : tiles.last?.plan.names ?? [],
                      stop: tiles.last?.plan.riderStop ?? [],
                      visible: world.convert(open(bounds.size), from: self))
    }
}

/// A display link keeps its target alive, so it gets this instead of the view.
private final class LinkTarget {
    weak var view: MapView?
    init(_ view: MapView) { self.view = view }
    @MainActor @objc func fire() { view?.step() }
}

/// The map drawn at one zoom, as a grid of tiles that are added as they come near the screen.
@MainActor
private final class TileSet {
    private static let side: CGFloat = 320

    @Observable
    final class Grid {
        var tiles: Set<SIMD2<Int>> = []
    }

    let scale: CGFloat
    let plan: Drawing.Plan
    private let grid = Grid()
    private let host: UIHostingController<TileGrid>
    private let region: CGRect
    var view: UIView { host.view }

    init(style: Drawing.Style, scale: CGFloat, region: CGRect) {
        self.scale = scale
        // Overscrolling shows a little beyond the edge.
        let region = region.insetBy(dx: -400, dy: -400)
        self.region = region
        plan = Drawing.Plan(style, scale: scale)
        host = UIHostingController(rootView: TileGrid(grid: grid, plan: plan, scale: scale, region: region, side: Self.side))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.bounds.size = CGSize(width: region.width * scale, height: region.height * scale)
        host.view.center = CGPoint(x: region.midX, y: region.midY)
        host.view.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
    }

    /// `area` and `spare` are in artwork units.
    func cover(_ area: CGRect, spare: CGFloat) {
        let unit = Self.side / scale
        func range(_ area: CGRect) -> (x: ClosedRange<Int>, y: ClosedRange<Int>) {
            func index(_ value: CGFloat, _ limit: CGFloat) -> Int { Int(floor(min(max(value, 0), limit - 0.01) / unit)) }
            return (index(area.minX - region.minX, region.width)...index(area.maxX - region.minX, region.width),
                    index(area.minY - region.minY, region.height)...index(area.maxY - region.minY, region.height))
        }
        let near = range(area.insetBy(dx: -spare, dy: -spare))
        let kept = range(area.insetBy(dx: -spare - unit, dy: -spare - unit))
        var tiles = grid.tiles.filter { kept.x.contains($0.x) && kept.y.contains($0.y) }
        for y in near.y { for x in near.x { tiles.insert(SIMD2(x, y)) } }
        if tiles != grid.tiles { grid.tiles = tiles }
    }
}

private struct TileGrid: View {
    let grid: TileSet.Grid
    let plan: Drawing.Plan
    let scale: CGFloat
    let region: CGRect
    let side: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(grid.tiles), id: \.self) { tile in
                Tile(plan: plan, scale: scale, side: side,
                     origin: CGPoint(x: region.minX + CGFloat(tile.x) * side / scale, y: region.minY + CGFloat(tile.y) * side / scale))
                    .equatable()
                    .frame(width: side, height: side)
                    .offset(x: CGFloat(tile.x) * side, y: CGFloat(tile.y) * side)
            }
        }
    }
}

private struct Tile: View, Equatable {
    let plan: Drawing.Plan
    let scale: CGFloat
    let side: CGFloat
    let origin: CGPoint

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: true) { context, _ in
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -origin.x, y: -origin.y)
            Drawing.base(&context, plan: plan, scale: scale)
        }
        .multilineTextAlignment(.center)
    }

    nonisolated static func == (a: Tile, b: Tile) -> Bool { a.plan === b.plan && a.origin == b.origin }
}
