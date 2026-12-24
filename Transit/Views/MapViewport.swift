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
    let onVehicles: (VehicleLayout.Group) -> Void

    private let artworkSize = CGSize(width: 420, height: 750)
    // Keep vehicle positions identical across light/dark gallery comparisons.
    private static let galleryTime: Date? = ProcessInfo.processInfo.arguments.contains("-gallery-frame")
        ? Date(timeIntervalSinceReferenceDate: 75) : nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var gestureZoom: CGFloat = 1
    @State private var gesturePan: CGSize = .zero
    @State private var positionedForRider = false
    @State private var manuallyNavigated = false

    private var dark: Bool { colorScheme == .dark }
    private var effectiveZoom: CGFloat { min(max(zoom * gestureZoom, 1), 5) }

    var body: some View {
        GeometryReader { geometry in
            let bounds = contentBounds
            let fit = fitScale(in: geometry.size, bounds: bounds)
            let viewSize = geometry.size
            let focus = focus.map { motion.focus(lat: $0.latitude, lon: $0.longitude) }
            let currentScale = fit * effectiveZoom
            let currentOffset = CGSize(width: pan.width + gesturePan.width, height: pan.height + gesturePan.height)
            let center = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
            ZStack(alignment: .trailing) {
                Canvas { context, _ in
                    context.translateBy(x: center.x + currentOffset.width, y: center.y + currentOffset.height)
                    context.scaleBy(x: currentScale, y: currentScale)
                    context.translateBy(x: -bounds.midX, y: -bounds.midY)
                    Drawing.base(&context, tracks: tracks, places: places, location: location, scale: currentScale, dark: dark,
                                 covered: controls(in: context.clipBoundingRect, scale: currentScale))
                }
                TimelineView(.animation(minimumInterval: reduceMotion ? 10 : 1.0 / 30,
                                        paused: scenePhase != .active || Self.galleryTime != nil)) { timeline in
                    Canvas { context, _ in
                        context.translateBy(x: center.x + currentOffset.width, y: center.y + currentOffset.height)
                        context.scaleBy(x: currentScale, y: currentScale)
                        context.translateBy(x: -bounds.midX, y: -bounds.midY)
                        Drawing.vehicles(&context, markers: motion.markers(at: Self.galleryTime ?? timeline.date, demo: demo, focus: focus), scale: currentScale, dark: dark)
                    }
                }
                .allowsHitTesting(false)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                manuallyNavigated = true
                                let nextZoom = min(max(zoom * value.magnification, 1), 5)
                                let anchor = CGPoint(x: value.startAnchor.x * viewSize.width, y: value.startAnchor.y * viewSize.height)
                                let ratio = nextZoom / zoom
                                let anchoredPan = CGSize(
                                    width: anchor.x - center.x - (anchor.x - center.x - pan.width) * ratio,
                                    height: anchor.y - center.y - (anchor.y - center.y - pan.height) * ratio
                                )
                                gestureZoom = nextZoom / zoom
                                gesturePan = clampedPan(anchoredPan, zoom: nextZoom, fit: fit, bounds: bounds, size: viewSize).subtracting(pan)
                            }
                            .onEnded { _ in
                                zoom = min(max(zoom * gestureZoom, 1), 5)
                                pan = clampedPan(
                                    CGSize(width: pan.width + gesturePan.width, height: pan.height + gesturePan.height),
                                    zoom: zoom, fit: fit, bounds: bounds, size: viewSize
                                )
                                gestureZoom = 1
                                gesturePan = .zero
                                if zoom == 1 { pan = .zero }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                manuallyNavigated = true
                                guard zoom > 1 else { return }
                                gesturePan = clampedPan(
                                    CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height),
                                    zoom: zoom, fit: fit, bounds: bounds, size: viewSize
                                ).subtracting(pan)
                            }
                            .onEnded { value in
                                if zoom > 1 {
                                    pan = clampedPan(
                                        CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height),
                                        zoom: zoom, fit: fit, bounds: bounds, size: viewSize
                                    )
                                }
                                gesturePan = .zero
                            }
                    )
                    .gesture(
                        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                            .onEnded { result in
                                switch result {
                                case .first(let value):
                                    manuallyNavigated = true
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                        if zoom > 1.2 {
                                            zoom = 1
                                            pan = .zero
                                        } else {
                                            let nextZoom: CGFloat = 2
                                            let anchor = value.location
                                            let anchoredPan = CGSize(
                                                width: anchor.x - center.x - (anchor.x - center.x - pan.width) * nextZoom,
                                                height: anchor.y - center.y - (anchor.y - center.y - pan.height) * nextZoom
                                            )
                                            zoom = nextZoom
                                            pan = clampedPan(anchoredPan, zoom: nextZoom, fit: fit, bounds: bounds, size: viewSize)
                                        }
                                        gestureZoom = 1
                                        gesturePan = .zero
                                    }
                                case .second(let value):
                                    let markers = motion.markers(at: Self.galleryTime ?? Date(), demo: demo, focus: focus)
                                    let nearest = VehicleLayout.groups(markers, scale: currentScale)
                                        .map { ($0, screenPoint($0.point, size: viewSize, fit: fit, bounds: bounds)) }
                                        .map { ($0.0, hypot($0.1.x - value.location.x, $0.1.y - value.location.y)) }
                                        .filter { $0.1 <= 18 }
                                        .min { $0.1 < $1.1 }
                                    if let group = nearest?.0 { onVehicles(group) }
                                }
                            }
                    )
                    .ignoresSafeArea()

                if effectiveZoom > 1.02 || self.focus != nil {
                    Button {
                        manuallyNavigated = true
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            if effectiveZoom > 1.02 {
                                zoom = 1
                                pan = .zero
                            } else {
                                centerOnRider(fit: fit, bounds: bounds, size: viewSize)
                            }
                        }
                    } label: {
                        Image(systemName: effectiveZoom > 1.02 ? "arrow.up.left.and.arrow.down.right" : "location")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 42, height: 42)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 18)
                    .accessibilityLabel(effectiveZoom > 1.02 ? "Show whole network" : "Center near me")
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .onChange(of: focusKey, initial: true) {
                guard self.focus != nil, !positionedForRider, !manuallyNavigated else { return }
                centerOnRider(fit: fit, bounds: bounds, size: viewSize)
                positionedForRider = true
            }
        }
    }

    private var focusKey: String {
        focus.map { "\($0.latitude),\($0.longitude)" } ?? ""
    }

    private func centerOnRider(fit: CGFloat, bounds: CGRect, size: CGSize) {
        guard let focus else { return }
        let point = Schematic.project(lat: focus.latitude, lon: focus.longitude)
        zoom = 1.65
        gestureZoom = 1
        gesturePan = .zero
        pan = clampedPan(
            CGSize(width: (bounds.midX - point.x) * fit * zoom,
                   height: (bounds.midY - point.y) * fit * zoom),
            zoom: zoom, fit: fit, bounds: bounds, size: size
        )
    }

    /// The two buttons at the top, in artwork coordinates.
    private func controls(in visible: CGRect, scale: CGFloat) -> [CGRect] {
        let size = CGSize(width: 130 / scale, height: 118 / scale)
        return [visible.minX, visible.maxX - size.width].map { CGRect(origin: CGPoint(x: $0, y: visible.minY), size: size) }
            + [CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: 62 / scale),
               CGRect(x: visible.midX - 65 / scale, y: visible.maxY - 85 / scale,
                      width: 130 / scale, height: 85 / scale)]
    }

    private func fitScale(in size: CGSize, bounds: CGRect) -> CGFloat {
        let availableWidth = max(1, size.width - 48)
        let availableHeight = max(1, size.height - 185)
        return min(availableWidth / max(bounds.width, 1), availableHeight / max(bounds.height, 1))
    }

    private func screenPoint(_ point: CGPoint, size: CGSize, fit: CGFloat, bounds: CGRect) -> CGPoint {
        let scale = fit * effectiveZoom
        return CGPoint(
            x: size.width / 2 + pan.width + gesturePan.width + (point.x - bounds.midX) * scale,
            y: size.height / 2 + pan.height + gesturePan.height + (point.y - bounds.midY) * scale
        )
    }

    private func clampedPan(_ value: CGSize, zoom: CGFloat, fit: CGFloat, bounds: CGRect, size: CGSize) -> CGSize {
        let scale = fit * zoom
        let maxX = max(0, (bounds.width * scale - (size.width - 48)) / 2)
        let maxY = max(0, (bounds.height * scale - (size.height - 185)) / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX), height: min(max(value.height, -maxY), maxY))
    }

    private var contentBounds: CGRect {
        var points = tracks.flatMap { track in track.points + track.stops.map(\.point) }
        points += places.map { Schematic.project(lat: $0.lat, lon: $0.lon) }
        if let location { points.append(location) }
        guard let first = points.first else { return CGRect(origin: .zero, size: artworkSize) }
        let bounds = points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        // Leave room for station names and vehicle glyphs around the data bounds.
        return bounds.insetBy(dx: -10, dy: -24)
    }
}

private extension CGSize {
    func subtracting(_ other: CGSize) -> CGSize {
        CGSize(width: width - other.width, height: height - other.height)
    }
}
