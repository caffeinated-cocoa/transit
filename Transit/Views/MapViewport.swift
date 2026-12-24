import SwiftUI
import CoreLocation

/// Full-screen, interactive viewport for the schematic map artwork.
struct MapViewport: View {
    let tracks: [Track]
    let places: [Place]
    let location: CGPoint?
    /// The rider's position, or home, used to pick out the next vehicles.
    let focus: CLLocationCoordinate2D?
    let motion: Motion
    let demo: Bool
    /// The `Track.line.id` in focus; everything else recedes.
    @Binding var selectedLine: String?
    /// Changing this moves the map to the rider.
    let recenter: Int
    /// Screen area covered by controls. The map centers in what remains.
    let insets: EdgeInsets
    let onVehicle: (VehicleLayout.Group) -> Void

    // Keep vehicle positions identical across light/dark gallery comparisons.
    static let galleryTime: Date? = ProcessInfo.processInfo.arguments.contains("-gallery-frame")
        ? Date(timeIntervalSinceReferenceDate: 75) : nil
    private static let riderScale: CGFloat = 1.3
    private static let maximumScale: CGFloat = 5

    @Environment(\.colorScheme) private var colorScheme
    /// Nil until the rider moves the map or it moves to the rider; the whole network fits until then.
    @State private var camera: Camera?
    @State private var gestureStart: Camera?
    @State private var pinching = false
    /// Drag distance already spent when a pinch ended.
    @State private var dragBaseline: CGSize = .zero
    @State private var foundRider = false
    @State private var navigated = false
    /// Lines within walking distance at the last position.
    @State private var nearLines: Set<String> = []

    var body: some View {
        GeometryReader { geometry in
            let stage = Stage(size: geometry.size, insets: insets, bounds: contentBounds)
            let camera = camera ?? stage.overview
            MapLayers(
                camera: camera, stage: stage, tracks: tracks, places: places, location: location,
                focus: riderFocus,
                motion: motion, demo: demo, selected: selectedLine, dark: colorScheme == .dark
            )
            .contentShape(Rectangle())
            .gesture(drag(stage))
            .simultaneousGesture(pinch(stage))
            .simultaneousGesture(taps(stage))
            .onChange(of: focusKey, initial: true) {
                nearLines = riderFocus?.near ?? []
                // Follow the first position only; after that the map is the rider's to move.
                guard focus != nil, !foundRider else { return }
                foundRider = true
                if !navigated { centerOnRider(stage, animated: false) }
            }
            .onChange(of: recenter) { centerOnRider(stage, animated: true) }
        }
        .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel("Transit map")
    }

    // MARK: - Gestures

    private func drag(_ stage: Stage) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !pinching else { return }
                navigated = true
                let start = gestureStart ?? camera ?? stage.overview
                if gestureStart == nil { gestureStart = start }
                camera = stage.stretched(start.moved(by: value.translation - dragBaseline))
            }
            .onEnded { value in
                defer {
                    gestureStart = nil
                    dragBaseline = .zero
                }
                guard !pinching, let start = gestureStart else { return }
                // Carry on in the direction of a flick, then settle inside the limits.
                withAnimation(.spring(duration: 0.55, bounce: 0)) {
                    camera = stage.clamped(start.moved(by: value.predictedEndTranslation - dragBaseline))
                }
            }
    }

    private func pinch(_ stage: Stage) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                navigated = true
                if !pinching {
                    pinching = true
                    gestureStart = camera ?? stage.overview
                }
                guard let start = gestureStart else { return }
                let scale = stage.limited(start.scale * value.magnification)
                camera = start.zoomed(to: scale, around: value.startLocation, in: stage)
            }
            .onEnded { _ in
                pinching = false
                gestureStart = nil
                withAnimation(.spring(duration: 0.35, bounce: 0)) { camera = camera.map(stage.clamped) }
            }
    }

    private func taps(_ stage: Stage) -> some Gesture {
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
            .onEnded { result in
                switch result {
                case .first(let value):
                    navigated = true
                    let current = camera ?? stage.overview
                    withAnimation(.spring(duration: 0.35, bounce: 0)) {
                        camera = stage.clamped(current.zoomed(to: stage.limited(current.scale * 2), around: value.location, in: stage))
                    }
                case .second(let value):
                    tap(at: value.location, stage)
                }
            }
    }

    private func tap(at location: CGPoint, _ stage: Stage) {
        let camera = camera ?? stage.overview
        let point = camera.artwork(at: location, in: stage)
        let markers = motion.markers(
            at: Self.galleryTime ?? .now, demo: demo,
            focus: riderFocus, selected: selectedLine
        )
        if let group = VehicleLayout.hit(markers, at: point, scale: camera.scale, visible: camera.visible(in: stage),
                                         insets: insets, rider: self.location) {
            selectedLine = group.anchor.line.id
            onVehicle(group)
            return
        }
        // Lines share the subway trunk, so tapping it again moves on to the next one.
        let reach = 18 / camera.scale
        let distances = tracks.map { (id: $0.line.id, distance: nearestPoint(to: point, on: $0.points).distance) }
        guard let closest = distances.map(\.distance).min(), closest <= reach else {
            selectedLine = nil
            return
        }
        let candidates = distances.filter { $0.distance <= closest + 1 }.map(\.id)
        if let index = candidates.firstIndex(where: { $0 == selectedLine }) {
            selectedLine = candidates.count > 1 ? candidates[(index + 1) % candidates.count] : nil
        } else {
            selectedLine = candidates[0]
        }
    }

    // MARK: - Camera

    private var riderFocus: Motion.Focus? {
        focus.map { motion.focus(lat: $0.latitude, lon: $0.longitude, keeping: nearLines) }
    }

    private var focusKey: String {
        focus.map { "\($0.latitude),\($0.longitude)" } ?? ""
    }

    private func centerOnRider(_ stage: Stage, animated: Bool) {
        guard let focus else { return }
        let target = Camera(
            center: Schematic.project(lat: focus.latitude, lon: focus.longitude),
            scale: stage.limited(max(Self.riderScale, stage.overview.scale))
        )
        withAnimation(animated ? .spring(duration: 0.5, bounce: 0) : nil) { camera = target }
    }

    private var contentBounds: CGRect {
        let bounds = tracks.reduce(CGRect.null) { bounds, track in
            track.points.reduce(bounds) { $0.union(CGRect(origin: $1, size: .zero)) }
        }
        guard !bounds.isNull else { return CGRect(x: 0, y: 0, width: 640, height: 700) }
        // Leave room for station names and vehicles around the lines.
        return bounds.insetBy(dx: -28, dy: -28)
    }

    struct Camera: Hashable {
        /// The artwork point at the middle of the uncovered area.
        var center: CGPoint
        /// Screen points per artwork unit.
        var scale: CGFloat

        func moved(by translation: CGSize) -> Camera {
            Camera(center: CGPoint(x: center.x - translation.width / scale, y: center.y - translation.height / scale), scale: scale)
        }

        /// Keeps the artwork under `anchor` in place.
        func zoomed(to newScale: CGFloat, around anchor: CGPoint, in stage: Stage) -> Camera {
            let fixed = artwork(at: anchor, in: stage)
            return Camera(center: CGPoint(x: fixed.x - (anchor.x - stage.middle.x) / newScale,
                                          y: fixed.y - (anchor.y - stage.middle.y) / newScale), scale: newScale)
        }

        func artwork(at screen: CGPoint, in stage: Stage) -> CGPoint {
            CGPoint(x: center.x + (screen.x - stage.middle.x) / scale, y: center.y + (screen.y - stage.middle.y) / scale)
        }

        func visible(in stage: Stage) -> CGRect {
            CGRect(origin: artwork(at: .zero, in: stage),
                   size: CGSize(width: stage.size.width / scale, height: stage.size.height / scale))
        }
    }

    struct Stage {
        let size: CGSize
        let insets: EdgeInsets
        let bounds: CGRect

        private var open: CGRect {
            CGRect(x: insets.leading, y: insets.top,
                   width: max(1, size.width - insets.leading - insets.trailing),
                   height: max(1, size.height - insets.top - insets.bottom))
        }
        var middle: CGPoint { CGPoint(x: open.midX, y: open.midY) }
        var overview: Camera {
            Camera(center: CGPoint(x: bounds.midX, y: bounds.midY),
                   scale: min(open.width / bounds.width, open.height / bounds.height))
        }

        func limited(_ scale: CGFloat) -> CGFloat {
            min(max(scale, overview.scale * 0.5), MapViewport.maximumScale)
        }

        /// Any part of the network, and some of the bay around it, can come to the middle.
        func clamped(_ camera: Camera) -> Camera {
            let bounds = bounds.insetBy(dx: -240, dy: -240)
            return Camera(center: CGPoint(x: min(max(camera.center.x, bounds.minX), bounds.maxX),
                                   y: min(max(camera.center.y, bounds.minY), bounds.maxY)), scale: camera.scale)
        }

        /// Resists a drag beyond the limits instead of stopping it.
        func stretched(_ camera: Camera) -> Camera {
            let limit = clamped(camera).center
            return Camera(center: CGPoint(x: limit.x + (camera.center.x - limit.x) * 0.35,
                                          y: limit.y + (camera.center.y - limit.y) * 0.35), scale: camera.scale)
        }
    }
}

/// Animatable so that camera changes glide; a Canvas doesn't interpolate on its own.
private struct MapLayers: View, Animatable {
    var camera: MapViewport.Camera
    let stage: MapViewport.Stage
    let tracks: [Track]
    let places: [Place]
    let location: CGPoint?
    let focus: Motion.Focus?
    let motion: Motion
    let demo: Bool
    let selected: String?
    let dark: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(camera.center.x, camera.center.y), log(camera.scale)) }
        set {
            camera = MapViewport.Camera(center: CGPoint(x: newValue.first.first, y: newValue.first.second),
                                        scale: exp(newValue.second))
        }
    }

    /// Lines out of walking distance recede, unless that would be all of them.
    private var quiet: Set<String> {
        guard let near = focus?.near, !near.isEmpty else { return [] }
        return Set(tracks.map(\.line.id)).subtracting(near)
    }

    /// Where names were last laid out. They follow the map from there until it settles.
    @State private var settled: Settled?

    private struct Settled {
        var camera: MapViewport.Camera
        var detail: Drawing.Detail
    }

    private struct LabelKey: Hashable {
        let camera: MapViewport.Camera
        let selected: String?
        let quiet: Set<String>
    }

    private static let overscan: CGFloat = 1.7

    private func settle() {
        settled = Settled(camera: camera, detail: Drawing.Detail.at(camera.scale, previous: settled?.detail))
    }

    /// Far enough from the last layout that names would look the wrong size or run out.
    private var needsLabels: Bool {
        guard let last = settled?.camera else { return true }
        let ratio = camera.scale / last.scale
        guard (0.72...1.4).contains(ratio) else { return true }
        let spare = max(0, (Self.overscan * ratio - 1) / 2) * 0.9
        return abs(camera.center.x - last.center.x) * camera.scale > spare * stage.size.width
            || abs(camera.center.y - last.center.y) * camera.scale > spare * stage.size.height
    }

    var body: some View {
        // The base is drawn larger than the screen around a coarse grid point,
        // so panning only slides it.
        let step = CGSize(width: stage.size.width * 0.5, height: stage.size.height * 0.5)
        let anchor = CGPoint(x: (camera.center.x * camera.scale / step.width).rounded() * step.width / camera.scale,
                             y: (camera.center.y * camera.scale / step.height).rounded() * step.height / camera.scale)
        let labels = settled ?? Settled(camera: camera, detail: Drawing.Detail.at(camera.scale))
        let style = LabelKey(camera: .init(center: .zero, scale: 1), selected: selected, quiet: quiet)
        let key = LabelKey(camera: labels.camera, selected: selected, quiet: quiet)
        ZStack {
            ZStack {
                BaseLayer(anchor: anchor, scale: camera.scale, tracks: tracks, places: places, location: location,
                          selected: selected, quiet: quiet, dark: dark, part: .shapes, detail: labels.detail)
                    .equatable()
                    .frame(width: stage.size.width * Self.overscan, height: stage.size.height * Self.overscan)
                    .position(x: stage.middle.x + (anchor.x - camera.center.x) * camera.scale,
                              y: stage.middle.y + (anchor.y - camera.center.y) * camera.scale)
                    .id(style)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.25), value: style)
            ZStack {
                BaseLayer(anchor: labels.camera.center, scale: labels.camera.scale, tracks: tracks, places: places, location: location,
                          selected: selected, quiet: quiet, dark: dark, part: .labels, detail: labels.detail)
                    .equatable()
                    .frame(width: stage.size.width * Self.overscan, height: stage.size.height * Self.overscan)
                    .scaleEffect(camera.scale / labels.camera.scale)
                    .position(x: stage.middle.x + (labels.camera.center.x - camera.center.x) * camera.scale,
                              y: stage.middle.y + (labels.camera.center.y - camera.center.y) * camera.scale)
                    .id(key)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: key)
            TimelineView(.animation(minimumInterval: reduceMotion ? 10 : 1.0 / 30,
                                    paused: scenePhase != .active || MapViewport.galleryTime != nil)) { timeline in
                Canvas { context, _ in
                    context.translateBy(x: stage.middle.x, y: stage.middle.y)
                    context.scaleBy(x: camera.scale, y: camera.scale)
                    context.translateBy(x: -camera.center.x, y: -camera.center.y)
                    let markers = motion.markers(at: MapViewport.galleryTime ?? timeline.date, demo: demo, focus: focus, selected: selected)
                    Drawing.vehicles(&context, markers: markers, scale: camera.scale, dark: dark,
                                     insets: stage.insets, rider: location)
                }
            }
        }
        .frame(width: stage.size.width, height: stage.size.height)
        .clipped()
        .onChange(of: camera, initial: true) { if needsLabels { settle() } }
        .task(id: camera.scale) {
            // Lay names out again at their proper size once a zoom has come to rest.
            guard settled?.camera.scale != camera.scale, (try? await Task.sleep(for: .milliseconds(140))) != nil else { return }
            settle()
        }
    }
}

private struct BaseLayer: View, Equatable {
    let anchor: CGPoint
    let scale: CGFloat
    let tracks: [Track]
    let places: [Place]
    let location: CGPoint?
    let selected: String?
    let quiet: Set<String>
    let dark: Bool
    let part: Drawing.Part
    let detail: Drawing.Detail

    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -anchor.x, y: -anchor.y)
            Drawing.base(&context, tracks: tracks, places: places, location: location, scale: scale, dark: dark,
                         selected: selected, quiet: quiet, part: part, detail: detail)
        }
    }

    nonisolated static func == (a: BaseLayer, b: BaseLayer) -> Bool {
        a.anchor == b.anchor && a.scale == b.scale && a.location == b.location && a.selected == b.selected && a.quiet == b.quiet && a.dark == b.dark
            && a.part == b.part && a.detail.from == b.detail.from
            && a.tracks.map(\.line.id) == b.tracks.map(\.line.id)
            && a.places.map { "\($0.name)\($0.icon)\($0.lat)\($0.lon)" } == b.places.map { "\($0.name)\($0.icon)\($0.lat)\($0.lon)" }
    }
}

private func - (a: CGSize, b: CGSize) -> CGSize {
    CGSize(width: a.width - b.width, height: a.height - b.height)
}
