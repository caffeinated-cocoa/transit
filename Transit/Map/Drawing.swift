import SwiftUI

struct Drawing {
    static func base(
        _ context: inout GraphicsContext, tracks: [Track], places: [Place],
        location: CGPoint?, scale: CGFloat, dark: Bool
    ) {
        let ink = Ink(dark: dark)
        let unit = fontScale(scale)
        let visible = visibleRect(context)
        let coast = path(Schematic.coast, closed: true)
        context.fill(Path(visible), with: .color(ink.water))
        context.fill(coast, with: .color(ink.land))
        context.stroke(coast, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))

        for park in Schematic.parks {
            let shape = path(park.points, closed: true)
            let isLake = park.name == "Lake Merced"
            context.fill(shape, with: .color(isLake ? ink.water : ink.park))
            context.stroke(shape, with: .color(isLake ? ink.shore : ink.parkEdge), style: StrokeStyle(lineWidth: 0.7, lineJoin: .round))
        }
        context.stroke(path(Schematic.market), with: .color(ink.street), style: StrokeStyle(
            lineWidth: 2.1, lineCap: .round, lineJoin: .round
        ))

        var terrain = Obstacles()
        var reserved = Obstacles()
        let stations = stations(on: tracks)
        var captions = geographicCaptions(stations: stations, unit: unit, scale: scale, ink: ink)

        let samples = tracks.map { sample($0.points, pitch: 8) }
        // Buses sit above the rail bundle so a chosen route stays traceable through junctions.
        let drawOrder = tracks.filter { $0.line.mode != "bus" } + tracks.filter { $0.line.mode == "bus" }
        for track in drawOrder {
            let shape = path(track.points)
            context.stroke(shape, with: .color(ink.land), style: StrokeStyle(lineWidth: 6.4, lineCap: .round, lineJoin: .round))
            context.stroke(shape, with: .color(routeColor(track.line, in: context, dark: dark)), style: StrokeStyle(
                lineWidth: 4.4, lineCap: .round, lineJoin: .round
            ))
            reserveTrack(track.points, in: &terrain)
        }
        for (index, track) in tracks.enumerated() {
            let color = routeColor(track.line, in: context, dark: dark)
            captions += routeCaptions(index: index, track: track, samples: samples, color: color, unit: unit, scale: scale, context: context)
        }
        captions += nearbyLandmarkCaptions(samples: samples, stations: stations, unit: unit, scale: scale, ink: ink)

        for station in stations {
            let footprint = drawStation(station, in: context, ink: ink)
            reserved.insert(footprint.insetBy(dx: -0.7, dy: -0.7))
            if let caption = stationCaption(station, footprint: footprint, unit: unit, scale: scale, ink: ink) {
                captions.append(caption)
            }
        }

        for landmark in Schematic.landmarks {
            guard scale >= 0.64, !terrain.intersects(circle(landmark.point, diameter: 10 * unit)),
                  !reserved.intersects(circle(landmark.point, diameter: 10 * unit))
            else { continue }
            if landmark.name == "Golden Gate" {
                drawBridge(at: landmark.point, unit: unit, in: context, ink: ink)
                reserved.insert(circle(landmark.point, diameter: 14 * unit))
            } else if let icon = landmark.icon {
                drawSymbol(icon, at: landmark.point, size: 10 * unit, color: ink.landmark, in: context)
                reserved.insert(circle(landmark.point, diameter: 12 * unit))
            }
            let alreadyNamed = stations.contains { station in
                station.name.caseInsensitiveCompare(landmark.name) == .orderedSame
                    && distance(station.center, landmark.point) < 45
            }
            guard !alreadyNamed else { continue }
            captions.append(Caption(
                text: captionText(landmark.name, size: 8.9 * unit, weight: .semibold, color: ink.landmark),
                point: landmark.point, priority: 54, gap: 7.5 * unit,
                alignments: [.south, .north, .east, .west]
            ))
        }

        for place in places {
            let point = Schematic.project(lat: place.lat, lon: place.lon)
            guard point.x.isFinite, point.y.isFinite else { continue }
            reserved.insert(circle(point, diameter: 18 * unit))
            captions.append(Caption(
                text: captionText(place.name, size: 11 * unit, weight: .bold, color: ink.type),
                point: point, priority: 130, gap: 11 * unit, alignments: Caption.Alignment.allCases,
                pill: ink.land, margin: CGSize(width: 3.5 * unit, height: 1.4 * unit)
            ))
        }

        if let location, location.x.isFinite, location.y.isFinite {
            reserved.insert(circle(location, diameter: 19 * unit))
        }

        for placement in layout(captions, in: context, visible: visible, terrain: terrain, reserved: reserved, unit: unit) {
            if let color = placement.pill {
                context.fill(rounded(placement.rect, radius: 3.6 * unit), with: .color(color))
            }
            context.draw(placement.text, at: placement.center)
        }
        for place in places {
            drawPlace(place, in: context, unit: unit, ink: ink)
        }
        if let location, location.x.isFinite, location.y.isFinite {
            drawLocation(location, in: context, unit: unit, ink: ink)
        }
    }

    static func vehicles(_ context: inout GraphicsContext, markers: [Marker], scale: CGFloat, dark: Bool) {
        let unit = fontScale(scale)
        let visible = visibleRect(context).insetBy(dx: -14 * unit, dy: -14 * unit)
        let time = Date.timeIntervalSinceReferenceDate
        var colors: [String: Color] = [:]
        for marker in markers where visible.contains(marker.point) {
            let color = colors[marker.line.id] ?? routeColor(marker.line, in: context, dark: dark)
            colors[marker.line.id] = color
            var body = context
            body.translateBy(x: marker.point.x, y: marker.point.y)
            body.rotate(by: .radians(Double(marker.angle)))
            body.scaleBy(x: unit, y: unit)
            let phase = time * 4 + Double(marker.point.x + marker.point.y) * 0.038
            drawVehicle(in: body, mode: marker.line.mode, color: color, light: 0.82 + 0.18 * sin(phase))
        }
    }

    private struct Ink {
        let dark: Bool

        var water: Color { dark ? rgb(0x142C37) : rgb(0xDEF0F3) }
        var land: Color { dark ? rgb(0x22292A) : rgb(0xFCFAF3) }
        var shore: Color { dark ? rgb(0x385153) : rgb(0xBFDADD) }
        var park: Color { dark ? rgb(0x293D34) : rgb(0xE7EEDC) }
        var parkEdge: Color { dark ? rgb(0x3A4A3C) : rgb(0xD8E5CE) }
        var street: Color { dark ? rgb(0x414545) : rgb(0xE1DBCF) }
        var geographic: Color { dark ? rgb(0xA4AF9F) : rgb(0x657665) }
        var landmark: Color { dark ? rgb(0xB1B4A6) : rgb(0x6E786D) }
        var maritime: Color { dark ? rgb(0x83ADB6) : rgb(0x557983) }
        var bridge: Color { dark ? rgb(0xE99782) : rgb(0xAE5B45) }
        var stop: Color { dark ? rgb(0xE7EDE7) : rgb(0xFFFEF9) }
        var rim: Color { rgb(0x202B2C) }
        var type: Color { dark ? rgb(0xF0F1E9) : rgb(0x22302E) }
        var minorType: Color { dark ? rgb(0xCAD0C6) : rgb(0x3C4A45) }
        var blue: Color { dark ? rgb(0x6DB9FF) : rgb(0x167BDE) }
        var violet: Color { dark ? rgb(0xC2A3FF) : rgb(0x774AC4) }
    }

    private struct Caption {
        enum Alignment: CaseIterable {
            case east, west, north, south, northEast, northWest, southEast, southWest
            case center
        }

        let text: Text
        let point: CGPoint
        let priority: Int
        let gap: CGFloat
        let alignments: [Alignment]
        var pill: Color?
        var margin: CGSize = .zero
        var anchorSize: CGSize = .zero
        /// Other places to try, in order, when the preferred one is crowded.
        var alternates: [Spot] = []
        /// Route badges may overlap a track rather than disappear.
        var required = false
    }

    private struct Spot {
        let point: CGPoint
        let alignments: [Caption.Alignment]
        let gap: CGFloat
    }

    private struct Sample {
        let point: CGPoint
        let direction: CGVector
    }

    private struct Placement {
        let text: GraphicsContext.ResolvedText
        let rect: CGRect
        let center: CGPoint
        let pill: Color?
    }

    private struct Station {
        let name: String
        var members: [(line: String, stop: MapStop)]

        var center: CGPoint {
            CGPoint(
                x: members.reduce(0) { $0 + $1.stop.point.x } / CGFloat(members.count),
                y: members.reduce(0) { $0 + $1.stop.point.y } / CGFloat(members.count)
            )
        }

        var isShared: Bool { Set(members.map(\.line)).count > 1 }
        var isTerminal: Bool { members.contains { $0.stop.kind == .terminal } }
        var isTransfer: Bool { members.contains { $0.stop.kind == .transfer } }
        var isLocal: Bool { members.allSatisfy { $0.stop.kind == .local } }
    }

    /// A small spatial index keeps route and label collision tests local.
    private struct Obstacles {
        private struct Cell: Hashable {
            let x: Int
            let y: Int
        }

        private let pitch: CGFloat = 18
        private var cells: [Cell: [CGRect]] = [:]

        mutating func insert(_ rect: CGRect) {
            for cell in keys(in: rect) {
                cells[cell, default: []].append(rect)
            }
        }

        func intersects(_ rect: CGRect) -> Bool {
            keys(in: rect).contains { cell in
                cells[cell]?.contains { $0.intersects(rect) } ?? false
            }
        }

        private func keys(in rect: CGRect) -> [Cell] {
            let minX = Int(floor(rect.minX / pitch))
            let maxX = Int(floor(rect.maxX / pitch))
            let minY = Int(floor(rect.minY / pitch))
            let maxY = Int(floor(rect.maxY / pitch))
            return (minY...maxY).flatMap { y in
                (minX...maxX).map { Cell(x: $0, y: y) }
            }
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }

    private static func path(_ points: [CGPoint], closed: Bool = false) -> Path {
        Path { shape in
            guard !points.isEmpty else { return }
            shape.addLines(points)
            if closed { shape.closeSubpath() }
        }
    }

    private static func circle(_ point: CGPoint, diameter: CGFloat) -> CGRect {
        CGRect(
            x: point.x - diameter / 2, y: point.y - diameter / 2,
            width: diameter, height: diameter
        )
    }

    private static func rounded(_ rect: CGRect, radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: radius)
    }

    private static func offset(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: point.x + x, y: point.y + y)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    private static func routeColor(_ line: Line, in context: GraphicsContext, dark: Bool) -> Color {
        let baseColor = line.mode == "bart" ? rgb(0x008DAD) : line.color
        guard dark else { return baseColor }
        let color = baseColor.resolve(in: context.environment)
        return Color(
            red: Double(color.red) * 0.77 + 0.23,
            green: Double(color.green) * 0.77 + 0.23,
            blue: Double(color.blue) * 0.77 + 0.23
        )
    }

    private static func badgeInk(_ color: Color, in context: GraphicsContext) -> Color {
        let resolved = color.resolve(in: context.environment)
        let luminance = 0.2126 * resolved.linearRed + 0.7152 * resolved.linearGreen + 0.0722 * resolved.linearBlue
        return luminance > 0.177 ? rgb(0x111C20) : .white
    }

    private static func reserveTrack(_ points: [CGPoint], in terrain: inout Obstacles) {
        for (a, b) in zip(points, points.dropFirst()) {
            let count = max(1, Int(ceil(distance(a, b) / 4)))
            let dx = (b.x - a.x) / CGFloat(count)
            let dy = (b.y - a.y) / CGFloat(count)
            for index in 0..<count {
                let from = offset(a, dx * CGFloat(index), dy * CGFloat(index))
                let rect = CGRect(
                    x: from.x + min(0, dx), y: from.y + min(0, dy),
                    width: abs(dx), height: abs(dy)
                )
                terrain.insert(rect.insetBy(dx: -2.4, dy: -2.4))
            }
        }
    }

    private static func stations(on tracks: [Track]) -> [Station] {
        var stations: [Station] = []
        var names: [String: Int] = [:]
        for track in tracks {
            for stop in track.stops {
                let key = stop.name.lowercased().filter { $0.isLetter || $0.isNumber }
                if let index = names[key] {
                    stations[index].members.append((track.line.id, stop))
                } else {
                    names[key] = stations.count
                    stations.append(Station(name: stop.name, members: [(track.line.id, stop)]))
                }
            }
        }
        return stations
    }

    private static func drawStation(_ station: Station, in context: GraphicsContext, ink: Ink) -> CGRect {
        let center = station.center
        // Shared curbside bus stops are not interchanges: keep them as quiet dots.
        if station.isShared, station.isLocal {
            var bounds = CGRect.null
            for member in station.members {
                let rect = circle(member.stop.point, diameter: 2.7)
                context.fill(Path(ellipseIn: rect), with: .color(ink.stop))
                bounds = bounds.union(rect)
            }
            return bounds
        }
        if station.isShared {
            let points = station.members.map { $0.stop.point }
            // The furthest two markers determine the cross-lane direction; include every
            // member in the span so staggered lanes still read as one station.
            var furthest = (center, center)
            var extent: CGFloat = 0
            for (index, a) in points.enumerated() {
                for b in points.dropFirst(index + 1) {
                    let length = distance(a, b)
                    if length > extent {
                        extent = length
                        furthest = (a, b)
                    }
                }
            }
            let dx = extent > 0 ? (furthest.1.x - furthest.0.x) / extent : 1
            let dy = extent > 0 ? (furthest.1.y - furthest.0.y) / extent : 0
            let projections = points.map { (($0.x - center.x) * dx + ($0.y - center.y) * dy) }
            let cross = points.map { (-($0.x - center.x) * dy + ($0.y - center.y) * dx) }
            let start = min(-2.2, projections.min() ?? 0)
            let end = max(2.2, projections.max() ?? 0)
            let top = min(0, cross.min() ?? 0)
            let bottom = max(0, cross.max() ?? 0)
            // Members that do not line up (Balboa Park) become linked dots, not one large blob.
            if bottom - top > 9 {
                let ordered = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
                let link = path(ordered)
                context.stroke(link, with: .color(ink.rim), style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round))
                context.stroke(link, with: .color(ink.stop), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                var bounds = CGRect.null
                for point in ordered {
                    let dot = circle(point, diameter: 6.4)
                    context.fill(Path(ellipseIn: dot), with: .color(ink.stop))
                    context.stroke(Path(ellipseIn: dot), with: .color(ink.rim), lineWidth: 1.1)
                    bounds = bounds.union(dot)
                }
                return bounds
            }
            let rect = CGRect(x: start - 3.1, y: top - 2.9, width: end - start + 6.2, height: bottom - top + 5.8)
            let transform = CGAffineTransform(a: dx, b: dy, c: -dy, d: dx, tx: center.x, ty: center.y)
            let shape = rounded(rect, radius: rect.height / 2).applying(transform)
            context.fill(shape, with: .color(ink.stop))
            context.stroke(shape, with: .color(ink.rim), lineWidth: 1.25)
            return shape.boundingRect
        }

        let large = station.isTerminal || station.isTransfer
        let rect = circle(center, diameter: large ? 6.8 : (station.isLocal ? 3.05 : 3.8))
        let shape = Path(ellipseIn: rect)
        context.fill(shape, with: .color(ink.stop))
        if large { context.stroke(shape, with: .color(ink.rim), lineWidth: 1.15) }
        return rect
    }

    private static func stationCaption(
        _ station: Station, footprint: CGRect, unit: CGFloat, scale: CGFloat, ink: Ink
    ) -> Caption? {
        guard !station.isLocal || scale >= 1.22 else { return nil }
        let major = !station.isLocal && (station.isShared || station.isTerminal || station.isTransfer)
        let priority = station.isLocal ? 48 : station.isTerminal ? 108 : station.isShared ? 104 : station.isTransfer ? 92 : 69
        let across = footprint.width > footprint.height
        let alignments: [Caption.Alignment] = across
            ? [.east, .west, .north, .south, .northEast, .southWest, .southEast, .northWest]
            : [.north, .south, .east, .west, .northWest, .southEast, .southWest, .northEast]
        let halfWidth = max(footprint.maxX - station.center.x, station.center.x - footprint.minX)
        let halfHeight = max(footprint.maxY - station.center.y, station.center.y - footprint.minY)
        return Caption(
            text: captionText(
                station.name, size: (major ? 11.2 : station.isLocal ? 9.15 : 10.2) * unit,
                weight: major ? .bold : .medium, color: major ? ink.type : ink.minorType
            ),
            point: station.center, priority: priority, gap: 2.8 * unit, alignments: alignments,
            anchorSize: CGSize(width: halfWidth * 2, height: halfHeight * 2),
            alternates: station.isTerminal
                ? [10, 20].map { Spot(point: station.center, alignments: alignments, gap: CGFloat($0) * unit) }
                : []
        )
    }

    private static func sample(_ points: [CGPoint], pitch: CGFloat) -> [Sample] {
        var samples: [Sample] = []
        var traversed: CGFloat = 0
        var next: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = distance(a, b)
            guard length > 0 else { continue }
            let direction = CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length)
            while traversed + length >= next {
                let t = (next - traversed) / length
                samples.append(Sample(point: offset(a, (b.x - a.x) * t, (b.y - a.y) * t), direction: direction))
                next += pitch
            }
            traversed += length
        }
        if let last = points.last, let direction = samples.last?.direction {
            samples.append(Sample(point: last, direction: direction))
        }
        return samples
    }

    /// One badge per route, on the stretch farthest from other routes (termini win ties).
    private static func routeCaptions(
        index: Int, track: Track, samples: [[Sample]], color: Color,
        unit: CGFloat, scale: CGFloat, context: GraphicsContext
    ) -> [Caption] {
        let own = samples[index]
        guard !own.isEmpty else { return [] }
        let others = samples.enumerated().filter { $0.offset != index }.flatMap { $0.element.map(\.point) }
        let badge = track.line.mode == "bart" ? "BART" : track.line.badge
        let text = captionText(badge, size: 10.4 * unit, weight: .black, color: badgeInk(color, in: context))
        let margin = CGSize(width: 3.4 * unit, height: 0.8 * unit)
        let gap = 5.5 * unit

        func spot(_ position: Int) -> Spot {
            let sample = own[position]
            let dx = abs(sample.direction.dx), dy = abs(sample.direction.dy)
            let alignments: [Caption.Alignment]
            if position == 0 || position == own.count - 1 {
                alignments = [.north, .south, .east, .west, .northEast, .southWest, .southEast, .northWest]
            } else if dx > 2 * dy {
                alignments = [.north, .south]
            } else if dy > 2 * dx {
                alignments = [.east, .west]
            } else if sample.direction.dx * sample.direction.dy > 0 {
                alignments = [.northEast, .southWest, .east, .west]
            } else {
                alignments = [.northWest, .southEast, .west, .east]
            }
            return Spot(point: sample.point, alignments: alignments, gap: gap)
        }

        let scores = own.indices.map { position -> CGFloat in
            let point = own[position].point
            let clearance = others.reduce(CGFloat(34)) { min($0, distance(point, $1)) }
            let terminus = position == 0 || position == own.count - 1
            return clearance + (terminus ? 6 : 0)
        }
        let ranked = own.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }.map(spot)
        var captions = [Caption(
            text: text, point: ranked[0].point, priority: 100, gap: gap, alignments: ranked[0].alignments,
            pill: color, margin: margin, alternates: Array(ranked.dropFirst()), required: true
        )]

        // When zoomed in, the single badge may be off screen, so repeat it sparingly.
        guard scale >= 1.7 else { return captions }
        for position in stride(from: 8, to: own.count, by: 16) where distance(own[position].point, ranked[0].point) > 90 {
            let repeated = spot(position)
            captions.append(Caption(
                text: text, point: repeated.point, priority: 46, gap: gap,
                alignments: repeated.alignments, pill: color, margin: margin
            ))
        }
        return captions
    }

    /// Extra places appear only beside the chosen routes, and only where there is room.
    private static func nearbyLandmarkCaptions(
        samples: [[Sample]], stations: [Station], unit: CGFloat, scale: CGFloat, ink: Ink
    ) -> [Caption] {
        let extras: [(name: String, icon: String, lat: Double, lon: Double)] = [
            ("Coit Tower", "binoculars", 37.8024, -122.4058),
            ("Transamerica Pyramid", "triangle", 37.7952, -122.4028),
            ("Dragon Gate", "building", 37.7907, -122.4056),
            ("City Hall", "building.columns", 37.7793, -122.4193),
            ("Painted Ladies", "house", 37.7763, -122.4328),
            ("Palace of Fine Arts", "building.columns", 37.8029, -122.4484),
            ("Castro Theatre", "theatermasks", 37.7620, -122.4349),
            ("Mission Dolores", "bell", 37.7643, -122.4269),
            ("Dolores Park", "sun.max", 37.7596, -122.4269),
            ("Sutro Tower", "antenna.radiowaves.left.and.right", 37.7552, -122.4528),
            ("Chase Center", "basketball", 37.7680, -122.3877),
            ("SF Zoo", "pawprint", 37.7330, -122.5030),
            ("Stern Grove", "music.note", 37.7361, -122.4769),
        ]
        let reach: CGFloat = scale >= 1.4 ? 55 : 32
        let routes = samples.flatMap { $0.map(\.point) }
        return extras.compactMap { extra in
            let point = Schematic.project(lat: extra.lat, lon: extra.lon)
            guard routes.contains(where: { distance(point, $0) <= reach }),
                  !stations.contains(where: { $0.name.caseInsensitiveCompare(extra.name) == .orderedSame })
            else { return nil }
            let text = Text("\(Image(systemName: extra.icon)) \(extra.name)")
                .font(.system(size: 8.6 * unit, weight: .semibold).width(.condensed))
                .foregroundColor(ink.landmark)
            return Caption(
                text: text, point: point, priority: 40, gap: 3 * unit,
                alignments: [.center, .north, .south, .east, .west]
            )
        }
    }

    private static func geographicCaptions(stations: [Station], unit: CGFloat, scale: CGFloat, ink: Ink) -> [Caption] {
        func district(_ name: String, at point: CGPoint, color: Color) -> Caption {
            let text = Text(verbatim: name.uppercased())
                .font(.system(size: 8.45 * unit, weight: .semibold).width(.condensed))
                .tracking(1.4 * unit)
                .foregroundColor(color)
            return Caption(text: text, point: point, priority: 57, gap: 1.5 * unit, alignments: [.center, .north, .south])
        }

        let places = Schematic.neighborhoods.compactMap { label -> Caption? in
            let alreadyNamed = stations.contains { station in
                station.name.caseInsensitiveCompare(label.name) == .orderedSame
                    && distance(station.center, label.point) < 75
            }
            guard !alreadyNamed else { return nil }
            return district(label.name, at: label.point, color: ink.geographic)
        }
        let namedLabels = Schematic.neighborhoods + (scale >= 0.64 ? Schematic.landmarks : [])
        let names = Set(namedLabels.map { $0.name.lowercased() })
        let parks = Schematic.parks.compactMap { park -> Caption? in
            let bounds = path(park.points, closed: true).boundingRect
            guard bounds.width > 58, bounds.height > 22, !names.contains(park.name.lowercased()) else { return nil }
            return Caption(
                text: captionText(park.name, size: 9 * unit, weight: .medium, color: ink.geographic).italic(),
                point: CGPoint(x: bounds.midX, y: bounds.midY), priority: 55, gap: 1 * unit,
                alignments: [.center, .north, .south]
            )
        }
        let bay = district("San Francisco Bay", at: CGPoint(x: 303, y: 35), color: ink.maritime)
        return [bay] + places + parks
    }

    private static func drawSymbol(
        _ name: String, at point: CGPoint, size: CGFloat, color: Color, in context: GraphicsContext
    ) {
        let symbol = Text(Image(systemName: name))
            .font(.system(size: size, weight: .semibold))
            .foregroundColor(color)
        context.draw(context.resolve(symbol), at: point)
    }

    private static func drawBridge(at point: CGPoint, unit: CGFloat, in context: GraphicsContext, ink: Ink) {
        var symbol = context
        symbol.translateBy(x: point.x, y: point.y)
        symbol.scaleBy(x: unit, y: unit)
        let bridge = Path { shape in
            shape.move(to: CGPoint(x: -8, y: 2.5))
            shape.addLine(to: CGPoint(x: 8, y: 2.5))
            for x: CGFloat in [-4, 4] {
                shape.move(to: CGPoint(x: x, y: -4.2))
                shape.addLine(to: CGPoint(x: x, y: 4.5))
            }
            shape.move(to: CGPoint(x: -7.8, y: 1.6))
            shape.addQuadCurve(to: CGPoint(x: -4, y: -3.6), control: CGPoint(x: -5.5, y: 0.2))
            shape.addQuadCurve(to: CGPoint(x: 4, y: -3.6), control: CGPoint(x: 0, y: 3.4))
            shape.addQuadCurve(to: CGPoint(x: 7.8, y: 1.6), control: CGPoint(x: 5.5, y: 0.2))
        }
        symbol.stroke(bridge, with: .color(ink.bridge), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
    }

    private static func drawPlace(_ place: Place, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let point = Schematic.project(lat: place.lat, lon: place.lon)
        guard point.x.isFinite, point.y.isFinite else { return }
        let center = offset(point, 0, -3.8 * unit)
        let pin = Path { shape in
            shape.move(to: offset(point, 0, 4.6 * unit))
            shape.addQuadCurve(to: offset(center, -7.0 * unit, 0), control: offset(point, -7.0 * unit, 0))
            shape.addArc(center: center, radius: 7 * unit, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            shape.addQuadCurve(to: offset(point, 0, 4.6 * unit), control: offset(point, 7 * unit, 0))
            shape.closeSubpath()
        }
        context.stroke(pin, with: .color(ink.land), lineWidth: 2.7 * unit)
        context.fill(pin, with: .color(ink.violet))
        drawSymbol(place.icon, at: center, size: 7.5 * unit, color: ink.dark ? rgb(0x222334) : .white, in: context)
    }

    private static func drawLocation(_ point: CGPoint, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        context.fill(Path(ellipseIn: circle(point, diameter: 23 * unit)), with: .color(ink.blue.opacity(0.17)))
        context.stroke(Path(ellipseIn: circle(point, diameter: 23 * unit)), with: .color(ink.blue.opacity(0.34)), lineWidth: 0.7 * unit)
        let dot = Path(ellipseIn: circle(point, diameter: 8.5 * unit))
        context.stroke(dot, with: .color(ink.stop), lineWidth: 3.4 * unit)
        context.fill(dot, with: .color(ink.blue))
    }

    private static func drawVehicle(in context: GraphicsContext, mode: String, color: Color, light: Double) {
        let isBus = mode == "bus"
        let half: CGFloat = isBus ? 7.2 : 9.05
        let width: CGFloat = isBus ? 7.35 : 7.85
        let shell = CGRect(x: -half, y: -width / 2, width: 2 * half, height: width)
        let body = rounded(shell, radius: isBus ? 2 : 3.1)
        let shadow = rounded(shell.offsetBy(dx: -0.7, dy: 1.1), radius: 2.4)
        context.fill(shadow, with: .color(.black.opacity(0.26)))
        context.stroke(body, with: .color(rgb(0x18252D)), lineWidth: 1.8)
        context.fill(body, with: .color(color))
        context.stroke(body, with: .color(rgb(0xF6FBF6)), lineWidth: 0.72)

        let frontGlass = CGRect(x: half - 4.1, y: -width / 2 + 1.15, width: 2.15, height: width - 2.3)
        let rearGlass = CGRect(x: -half + 1.45, y: -width / 2 + 1.4, width: 1.45, height: width - 2.8)
        let glass = rgb(0x1C3442)
        context.fill(rounded(frontGlass, radius: 0.75), with: .color(glass))
        context.fill(rounded(rearGlass, radius: 0.65), with: .color(glass))
        context.fill(rounded(CGRect(x: frontGlass.maxX - 0.78, y: frontGlass.minY + 0.6, width: 0.48, height: frontGlass.height - 1.2), radius: 0.24), with: .color(rgb(0xAFCFDB)))

        let windowCount = isBus ? 2 : 3
        let step = (half * 2 - 7.5) / CGFloat(windowCount)
        var windows = Path()
        var lights = Path()
        var tails = Path()
        for side: CGFloat in [-1, 1] {
            for index in 0..<windowCount {
                let y = side * (width / 2 - 1.05) - 0.37
                let x = -half + 3.2 + CGFloat(index) * step
                windows.addPath(rounded(CGRect(x: x, y: y, width: step - 0.5, height: 0.74), radius: 0.32))
            }
            lights.addEllipse(in: circle(CGPoint(x: half - 0.9, y: side * (width / 2 - 1.3)), diameter: 1.1))
            tails.addEllipse(in: circle(CGPoint(x: -half + 0.95, y: side * (width / 2 - 1.25)), diameter: 0.95))
        }
        context.fill(windows, with: .color(glass))
        if !isBus {
            let seam = Path { path in
                path.move(to: CGPoint(x: -0.45, y: -width / 2 + 0.55))
                path.addLine(to: CGPoint(x: -0.45, y: width / 2 - 0.55))
            }
            context.stroke(seam, with: .color(glass.opacity(0.64)), lineWidth: 0.55)
        }
        context.fill(tails, with: .color(rgb(0xFF8C78)))
        context.fill(lights, with: .color(rgb(0xFFF5C8).opacity(light)))
    }

    private static func visibleRect(_ context: GraphicsContext) -> CGRect {
        let clip = context.clipBoundingRect
        if !clip.isNull, !clip.isInfinite, !clip.isEmpty {
            return clip
        }
        return CGRect(x: -2_000, y: -2_000, width: 4_420, height: 4_750)
    }

    private static func fontScale(_ scale: CGFloat) -> CGFloat {
        max(0.54, min(1.3, pow(max(scale, 0.08), -0.66)))
    }

    private static func captionText(_ title: String, size: CGFloat, weight: Font.Weight, color: Color) -> Text {
        Text(verbatim: title)
            .font(.system(size: size, weight: weight).width(.condensed))
            .foregroundColor(color)
    }

    private static func layout(
        _ captions: [Caption],
        in context: GraphicsContext,
        visible: CGRect,
        terrain: Obstacles,
        reserved: Obstacles,
        unit: CGFloat
    ) -> [Placement] {
        var reserved = reserved
        var placements: [Placement] = []
        let stableOrder = captions.enumerated().sorted {
            $0.element.priority == $1.element.priority
                ? $0.offset < $1.offset
                : $0.element.priority > $1.element.priority
        }
        let inset = visible.insetBy(dx: 2 * unit, dy: 2 * unit)

        for (_, caption) in stableOrder {
            let text = context.resolve(caption.text)
            let measured = text.measure(in: CGSize(width: 300, height: 40))
            let size = CGSize(
                width: ceil(measured.width) + 2 * caption.margin.width,
                height: ceil(measured.height) + 2 * caption.margin.height
            )
            let spots = [Spot(point: caption.point, alignments: caption.alignments, gap: caption.gap)] + caption.alternates

            func place(avoidingTracks: Bool) -> Bool {
                for spot in spots where visible.insetBy(dx: -12 * unit, dy: -12 * unit).contains(spot.point) {
                    for alignment in spot.alignments {
                        let center = labelCenter(caption, at: spot, size: size, alignment: alignment)
                        let rect = CGRect(
                            x: center.x - size.width / 2, y: center.y - size.height / 2,
                            width: size.width, height: size.height
                        )
                        guard inset.contains(rect),
                              !reserved.intersects(rect),
                              !avoidingTracks || !terrain.intersects(rect.insetBy(dx: -0.6 * unit, dy: -0.35 * unit))
                        else { continue }
                        reserved.insert(rect.insetBy(dx: -2.35 * unit, dy: -1.2 * unit))
                        placements.append(Placement(text: text, rect: rect, center: center, pill: caption.pill))
                        return true
                    }
                }
                return false
            }

            if !place(avoidingTracks: true), caption.required {
                _ = place(avoidingTracks: false)
            }
        }
        return placements
    }

    private static func labelCenter(
        _ caption: Caption, at spot: Spot, size: CGSize, alignment: Caption.Alignment
    ) -> CGPoint {
        let point = spot.point
        let x = (size.width + caption.anchorSize.width) / 2 + spot.gap
        let y = (size.height + caption.anchorSize.height) / 2 + spot.gap
        let corner = spot.gap * 0.35
        switch alignment {
        case .east: return offset(point, x, 0)
        case .west: return offset(point, -x, 0)
        case .north: return offset(point, 0, -y)
        case .south: return offset(point, 0, y)
        case .northEast: return offset(point, x - corner, -y + corner)
        case .northWest: return offset(point, -x + corner, -y + corner)
        case .southEast: return offset(point, x - corner, y - corner)
        case .southWest: return offset(point, -x + corner, y - corner)
        case .center: return point
        }
    }
}
