import SwiftUI
import Synchronization

struct Drawing {
    /// What the base map says at each zoom.
    enum Detail {
        /// The shape of the network and a few names to place it by.
        case overview
        /// Stations where lines meet or end, sights and neighborhoods.
        case rider
        /// Every stop and street.
        case close

        static func at(_ scale: CGFloat) -> Detail {
            scale >= 2 ? .close : scale >= 0.9 ? .rider : .overview
        }

        /// Names are laid out at steps of zoom, so that small changes keep every name in place.
        static func layoutScale(_ scale: CGFloat) -> CGFloat {
            pow(1.3, (log(max(scale, 0.05)) / log(1.3)).rounded())
        }

        /// Small stops and minor streets fade in as the map approaches the close level.
        static func fineOpacity(_ scale: CGFloat) -> CGFloat {
            max(0, min(1, (scale - 1.7) / 0.4))
        }

        /// The stations worth naming when the whole network is in view.
        static let anchorNames: Set<String> = [
            "Embarcadero", "Powell", "Castro", "16th & Mission", "Balboa Park", "West Portal",
            "Ocean Beach", "SF Zoo", "Fisherman’s Wharf", "Marina", "Daly City", "4th & King", "Millbrae",
        ]
        static let anchorDistricts: Set<String> = ["RICHMOND", "SUNSET", "MISSION", "SOMA"]
    }

    /// What decides the look of the map, apart from where it is on screen.
    struct Style {
        let tracks: [Track]
        let places: [Place]
        var selected: String?
        var quiet: Set<String> = []
        /// Where the rider would board the selected line.
        var riderStop: RiderStop?
        var dark = false
    }

    struct RiderStop: Equatable {
        let name: String
        let point: CGPoint
        /// Roughly where the rider is, which the name keeps clear of.
        var rider: CGPoint?
    }

    /// Names, badges and symbols placed once for the whole map. Every tile draws from
    /// the same plan, so nothing moves when the map does.
    final class Plan: Sendable {
        fileprivate struct Mark: Sendable {
            let bounds: CGRect
            var isName = false
            /// The station it names, for tests.
            var station: String?
            /// Names the rider's own stop, which nothing should cover.
            var isRiderStop = false
            let draw: @Sendable (GraphicsContext) -> Void
        }

        let style: Style
        let scale: CGFloat
        fileprivate let shared: (corridors: [SharedCorridor], branches: [String: [[CGPoint]]])
        /// Lines running side by side where they share a street.
        fileprivate let ribbons: [String: Ribbon]
        fileprivate let stations: [Station]
        /// Where faded lines end and meet others, drawn as faintly as they are.
        fileprivate let faintStations: [Station]
        /// Measuring text needs a graphics context, so the first tile to draw fills this in.
        fileprivate let marks = Mutex<[Mark]?>(nil)

        /// Where names and badges are, once the first tile has drawn.
        var names: [CGRect] {
            marks.withLockIfAvailable { $0?.filter(\.isName).map(\.bounds) ?? [] } ?? []
        }
        /// The rider's stop and its name.
        var riderStop: [CGRect] {
            marks.withLockIfAvailable { $0?.filter(\.isRiderStop).map(\.bounds) ?? [] } ?? []
        }
        /// Every end and transfer that should have a name at this zoom but hasn't, for tests.
        var unnamed: [String] {
            let shown = Set(marks.withLock { $0?.compactMap(\.station) ?? [] })
            return (stations + faintStations).filter { $0.isNamed && ($0.isTerminal || $0.isTransfer) }.map(\.name)
                .filter { !shown.contains($0) }
        }

        init(_ style: Style, scale: CGFloat) {
            self.style = style
            self.scale = Detail.layoutScale(scale)
            shared = SharedCorridor.layout(on: style.tracks)
            ribbons = style.selected == nil ? Drawing.ribbons(on: style.tracks, branches: shared.branches, quiet: style.quiet) : [:]
            let focus = style.tracks.first { $0.line.id == style.selected }
            let loud = focus.map { [$0] } ?? style.tracks.filter { !style.quiet.contains($0.line.id) }
            // The rider's stop takes the place of the one drawn there.
            stations = Drawing.stations(on: loud).flatMap(Drawing.separated)
                .filter { station in focus == nil || style.riderStop.map { distance($0.point, station.center) > 5 } ?? true }
            let named = Set(stations.map(\.name))
            faintStations = focus != nil ? [] : Drawing.stations(on: style.tracks.filter { style.quiet.contains($0.line.id) })
                .flatMap(Drawing.separated).filter { $0.isTerminal || $0.isTransfer }.map { station in
                    var station = station
                    if named.contains(station.name) { station.isNamed = false }
                    return station
                }
        }
    }

    /// Where names may go: the network and the bay around it.
    private static let layoutBounds = CGRect(x: -1_100, y: -1_300, width: 3_000, height: 3_400)

    /// Draws the part of the map inside the context's clip.
    static func base(_ context: inout GraphicsContext, plan: Plan, scale: CGFloat) {
        let visible = visibleRect(context)
        drawShapes(&context, plan: plan, scale: scale, visible: visible)
        let marks = plan.marks.withLock { marks in
            if let marks { return marks }
            let new = layoutMarks(plan, in: context)
            marks = new
            return new
        }
        for mark in marks where mark.bounds.intersects(visible) { mark.draw(context) }
    }

    /// How strongly lines out of walking distance show.
    private static let faintness = 0.42

    /// A station whose stops are too small to show at every zoom.
    private static func isMinor(_ station: Station, buses: Set<String>) -> Bool {
        station.isLocal || (!station.isTerminal && !station.isTransfer && station.members.allSatisfy { buses.contains($0.line) })
    }

    private static func drawShapes(_ context: inout GraphicsContext, plan: Plan, scale: CGFloat, visible: CGRect) {
        let style = plan.style, tracks = style.tracks, dark = style.dark, shared = plan.shared
        let ink = Ink(dark: dark)
        let fine = Detail.fineOpacity(scale)
        let focus = tracks.first { $0.line.id == style.selected }
        // Lines too far off to matter right now. A focused line overrides this.
        let hushed = focus == nil ? style.quiet : []
        let loud = tracks.filter { !hushed.contains($0.line.id) }
        drawTerrain(&context, visible: visible, ink: ink)
        drawStreets(&context, visible: visible, fine: fine, ink: ink)
        // A shared section stays strong while any of its lines is near.
        let trunk = dark ? rgb(0x9BAEB4) : rgb(0x596D76)
        let subway = subwayShading(on: tracks, dark: dark, in: context) ?? .color(trunk)
        func isQuiet(_ corridor: SharedCorridor) -> Bool { corridor.routeIDs.allSatisfy(hushed.contains) }
        func drawNetwork(_ layer: inout GraphicsContext) {
            if !hushed.isEmpty {
                var faint = layer
                faint.opacity *= faintness
                faint.drawLayer { under in
                    let style = StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                    for corridor in shared.corridors where isQuiet(corridor) {
                        under.stroke(path(corridor.points), with: subway, style: style)
                    }
                    for track in tracks where hushed.contains(track.line.id) {
                        let color = GraphicsContext.Shading.color(routeColor(track.line, in: under, dark: dark))
                        if let ribbon = plan.ribbons[track.line.id] {
                            for stripe in ribbon.trunk {
                                under.stroke(stripe.path, with: .color(trunk), style: StrokeStyle(lineWidth: stripe.width * 0.75, lineCap: .round, lineJoin: .round))
                            }
                            for stripe in ribbon.stripes {
                                under.stroke(stripe.path, with: color, style: StrokeStyle(lineWidth: stripe.width * 0.8, lineCap: .round, lineJoin: .round))
                            }
                            continue
                        }
                        for points in shared.branches[track.line.id] ?? [track.points] {
                            under.stroke(path(points), with: color, style: style)
                        }
                    }
                }
            }
            for corridor in shared.corridors where !isQuiet(corridor) {
                let shape = path(corridor.points)
                layer.stroke(shape, with: .color(ink.land), style: StrokeStyle(
                    lineWidth: 9, lineCap: .round, lineJoin: .round))
                layer.stroke(shape, with: subway, style: StrokeStyle(
                    lineWidth: 6.5, lineCap: .round, lineJoin: .round))
            }
            // Whole before any color, since each line may draw only a stretch of it.
            let ribbons = loud.compactMap { plan.ribbons[$0.line.id] }
            for (stripes, color) in [(ribbons.flatMap(\.trunkCasing), ink.land), (ribbons.flatMap(\.trunk), trunk)] {
                for stripe in stripes {
                    layer.stroke(stripe.path, with: .color(color), style: StrokeStyle(lineWidth: stripe.width, lineCap: .round, lineJoin: .round))
                }
            }
            // Buses sit above the rail bundle so a chosen route stays traceable through junctions.
            let drawOrder = loud.filter { $0.line.mode != "bus" } + loud.filter { $0.line.mode == "bus" }
            for track in drawOrder where track.line.id != focus?.line.id {
                if let ribbon = plan.ribbons[track.line.id] {
                    let color = GraphicsContext.Shading.color(routeColor(track.line, in: layer, dark: dark))
                    for (stripes, shading) in [(ribbon.casing, GraphicsContext.Shading.color(ink.land)), (ribbon.stripes, color)] {
                        for stripe in stripes {
                            layer.stroke(stripe.path, with: shading, style: StrokeStyle(lineWidth: stripe.width, lineCap: .round, lineJoin: .round))
                        }
                    }
                    continue
                }
                for points in shared.branches[track.line.id] ?? [track.points] {
                    drawLine(path(points), color: routeColor(track.line, in: layer, dark: dark), in: layer, ink: ink)
                }
            }
        }
        if let focus {
            // Everything else is only a faint shape behind the focused line.
            var faded = context
            faded.opacity = 0.17
            faded.drawLayer { drawNetwork(&$0) }
            drawLine(path(focus.points), color: routeColor(focus.line, in: context, dark: dark), in: context, ink: ink)
        } else {
            drawNetwork(&context)
        }
        // Over the lines, since BART crosses the bay in a tube underneath.
        var bridges = context
        if focus != nil { bridges.opacity = 0.4 }
        drawBridges(&bridges, visible: visible, ink: ink)
        let buses = Set(tracks.filter { $0.line.mode == "bus" }.map(\.line.id))
        for station in plan.stations {
            // A focused line shows all its own stops.
            var layer = context
            layer.opacity = focus != nil || !isMinor(station, buses: buses) ? 1 : fine
            let near = visible.insetBy(dx: -8, dy: -8)
            if layer.opacity > 0, station.members.contains(where: { near.intersects(CGRect(origin: $0.stop.point, size: .zero).union(CGRect(origin: station.center, size: .zero))) }) {
                drawStation(station, in: layer, ink: ink)
            }
        }
        var faint = context
        faint.opacity = faintness + 0.1
        for station in plan.faintStations where station.isTerminal || fine > 0 { drawStation(station, in: faint, ink: ink) }
        if let focus, let stop = style.riderStop {
            // A target in the line's color, larger than any other stop.
            for (diameter, color) in [(15.5, ink.land), (13, routeColor(focus.line, in: context, dark: dark)), (6.8, ink.stop)] {
                context.fill(Path(ellipseIn: circle(stop.point, diameter: diameter)), with: .color(color))
            }
        }
    }

    private static func layoutMarks(_ plan: Plan, in context: GraphicsContext) -> [Plan.Mark] {
        let style = plan.style, tracks = style.tracks, dark = style.dark, shared = plan.shared
        let ink = Ink(dark: dark)
        let unit = fontScale(plan.scale)
        let detail = Detail.at(plan.scale)
        let visible = layoutBounds
        let focus = tracks.first { $0.line.id == style.selected }
        let hushed = focus == nil ? style.quiet : []
        var marks: [Plan.Mark] = []
        var terrain = Obstacles()
        var reserved = Obstacles()
        var captions: [Caption] = []
        let samples = tracks.map { sample($0.points, pitch: 8) }

        // Faded lines may pass under the focused line's names.
        (focus.map { [$0] } ?? tracks).forEach { reserveTrack($0.points, in: &terrain) }

        // Badges at the clearest stretches of each line, more of them on a larger map.
        for (index, track) in tracks.enumerated() where focus == nil || track.line.id == focus?.line.id {
            let color = routeColor(track.line, in: context, dark: dark)
            // A focused line is whole again, so its badge may sit anywhere along it.
            let branches = focus != nil ? nil : shared.branches[track.line.id]?.flatMap { sample($0, pitch: 8) }
            var badges = routeCaptions(index: index, track: track, samples: samples, branchSamples: branches,
                                       color: color, unit: unit * (hushed.contains(track.line.id) ? 0.85 : 1),
                                       spacing: focus == nil && !hushed.contains(track.line.id) ? 420 / plan.scale : .infinity, context: context)
            if hushed.contains(track.line.id) {
                // Placed after the nearby lines' badges and drawn faintly.
                for i in badges.indices {
                    badges[i].faded = true
                    badges[i].priority = min(badges[i].priority, 67)
                }
            }
            captions += badges
        }

        var stations = plan.stations
        let buses = Set(tracks.filter { $0.line.mode == "bus" }.map(\.line.id))
        var named: Set<String> = []
        // A sight's own label, with its symbol, names the stop beside it.
        let sights = focus == nil && detail != .overview ? Set(Schematic.landmarks.map(\.name)) : []
        for index in stations.indices {
            let station = stations[index]
            let major = station.isTerminal || station.isTransfer
            let minor = isMinor(station, buses: buses)
            guard focus != nil || detail == .close || !minor else { continue }
            var unseen = context
            unseen.opacity = 0
            let footprint = drawStation(station, in: unseen, ink: ink)
            reserved.insert(footprint.insetBy(dx: -0.7, dy: -0.7))
            let wanted: Bool
            switch detail {
            case .overview: wanted = focus != nil ? major : station.isTerminal || Detail.anchorNames.contains(station.name)
            case .rider: wanted = focus != nil || major || station.isShared && !station.isLocal
            case .close: wanted = true
            }
            guard wanted, station.isNamed, !sights.contains(station.name) else { continue }
            let lines = Set(station.members.map(\.line))
            stations[index].label = shortName(station.name, on: lines.count == 1 ? lines.first : nil)
            if var caption = stationCaption(stations[index], footprint: footprint, unit: unit, ink: ink) {
                // A station with several markers may have its name beside any of them.
                for other in stations + plan.faintStations where !other.isNamed && other.name == station.name {
                    let size = drawStation(other, in: unseen, ink: ink).size
                    caption.alternates += [1, 2, 4].map { Spot(point: other.center, alignments: caption.alignments, gap: caption.gap * $0, anchor: size) }
                }
                captions.append(caption)
                named.insert(station.name.lowercased())
            }
        }
        for station in plan.faintStations {
            let footprint = drawStation(station, in: { var unseen = context; unseen.opacity = 0; return unseen }(), ink: ink)
            guard station.isTerminal || detail == .close else { continue }
            reserved.insert(footprint.insetBy(dx: -0.7, dy: -0.7))
            guard station.isNamed, !sights.contains(station.name) else { continue }
            var faint = station
            let lines = Set(station.members.map(\.line))
            faint.label = shortName(station.name, on: lines.count == 1 ? lines.first : nil)
            if var caption = stationCaption(faint, footprint: footprint, unit: unit, ink: ink) {
                caption.faded = true
                caption.priority = station.isTerminal ? 68 : 58
                captions.append(caption)
                named.insert(station.name.lowercased())
            }
        }
        if focus != nil, let stop = style.riderStop {
            let area = circle(stop.point, diameter: 15.5)
            reserved.insert(area)
            if let rider = stop.rider { reserved.insert(circle(rider, diameter: 34 / plan.scale)) }
            marks.append(.init(bounds: area, isRiderStop: true) { _ in })
            captions.append(Caption(
                text: captionText(stop.name, size: 11.5 * unit, weight: .bold, color: ink.land),
                point: stop.point, priority: 140, gap: 4 * unit, alignments: [.east, .west, .north, .south, .northEast, .southEast, .northWest, .southWest],
                pill: ink.type, margin: CGSize(width: 5 * unit, height: 2.5 * unit), anchorSize: area.size,
                alternates: [10, 18, 28].map { Spot(point: stop.point, alignments: Caption.Alignment.allCases.filter { $0 != .center }, gap: $0 * unit) }, required: true, isRiderStop: true
            ))
        }

        // A place is named once: a station's name stands in for the district or sight.
        if focus == nil {
            captions += geographicCaptions(named: named, detail: detail, unit: unit, ink: ink)
        }

        var signs: [(icon: String, sign: CGRect, point: CGPoint)] = []
        for place in style.places {
            let point = Schematic.project(lat: place.lat, lon: place.lon)
            guard point.x.isFinite, point.y.isFinite else { continue }
            if isProminent(place) {
                // Names keep clear of these signs, whatever they cover.
                let side = 25 * unit, stem = 15 * unit
                let above = CGRect(x: point.x - side / 2, y: point.y - stem - side, width: side, height: side)
                let below = above.offsetBy(dx: 0, dy: side + 2 * stem)
                // Hang the sign wherever it hides less, and never over the other one.
                func hidden(_ sign: CGRect) -> Int {
                    let area = sign.insetBy(dx: -5 * unit, dy: -5 * unit)
                    return plan.stations.filter { $0.members.contains { area.contains($0.stop.point) } }.count
                        + signs.filter { $0.sign.intersects(area) }.count * 100
                }
                let sign = hidden(below) < hidden(above) ? below : above
                signs.append((place.icon, sign, point))
                reserved.insert(sign.insetBy(dx: -3 * unit, dy: -3 * unit))
                reserved.insert(circle(point, diameter: 10 * unit))
            } else {
                reserved.insert(circle(point, diameter: 22 * unit))
                captions.append(Caption(
                    text: captionText(place.name, size: 10.5 * unit, weight: .bold, color: ink.type),
                    point: point, priority: 130, gap: 13 * unit, alignments: Caption.Alignment.allCases,
                    pill: ink.land, margin: CGSize(width: 3.5 * unit, height: 1.4 * unit)
                ))
            }
        }

        // Sights keep their distance, so more of them appear as the map grows.
        var emblems: [CGPoint] = []
        func hasRoom(_ spot: CGPoint) -> Bool { emblems.allSatisfy { distance($0, spot) >= 56 * unit } }
        // Each neighborhood's emblem, with its name under it.
        for area in focus != nil || detail == .overview ? [] : Schematic.neighborhoods {
            let size = CGSize(width: Emblem.size.width * unit, height: Emblem.size.height * unit)
            func box(_ spot: CGPoint) -> CGRect { CGRect(x: spot.x - size.width / 2, y: spot.y - size.height / 2, width: size.width, height: size.height) }
            let spot = area.spots.first { hasRoom($0) && !terrain.intersects(box($0)) && !reserved.intersects(box($0)) }
            if let spot {
                emblems.append(spot)
                reserved.insert(box(spot))
                marks.append(.init(bounds: box(spot).insetBy(dx: -2 * unit, dy: -2 * unit)) { context in
                    var soft = context
                    soft.opacity *= 0.85
                    area.emblem.draw(at: spot, unit: unit, edge: ink.geographic, in: soft)
                })
            }
            if !named.contains(area.name.lowercased()), spot != nil || area.spots.contains(where: hasRoom) {
                captions.append(district(area.name, at: spot ?? area.spots[0], color: ink.geographic, unit: unit, under: spot == nil ? .zero : size))
            }
        }

        if focus == nil {
            // The wider bay is empty enough to name at any zoom.
            var shown: Set<String> = []
            for landmark in (detail == .overview ? [] : Schematic.landmarks) + Schematic.regionalLandmarks where !shown.contains(landmark.name) {
                var symbol = CGSize.zero
                var mark: Plan.Mark?
                if let icon = landmark.icon {
                    // Symbols differ in width, so the name keeps its distance from the actual shape.
                    symbol = context.resolve(symbolText(icon, size: 10 * unit, color: ink.geographic))
                        .measure(in: CGSize(width: 100, height: 100))
                    symbol.height = 10 * unit
                    if Emblem.sights[landmark.name] != nil { symbol = CGSize(width: 14 * unit, height: 14 * unit) }
                    let area = CGRect(x: landmark.point.x - symbol.width / 2, y: landmark.point.y - symbol.height / 2,
                                      width: symbol.width, height: symbol.height)
                    let emblem = Emblem.sights[landmark.name]
                    guard emblem != nil || hasRoom(landmark.point), !terrain.intersects(area), !reserved.intersects(area) else { continue }
                    emblems.append(landmark.point)
                    shown.insert(landmark.name)
                    mark = .init(bounds: area.insetBy(dx: -2, dy: -2)) {
                        if let emblem { return emblem.draw(at: landmark.point, unit: unit, edge: ink.geographic, in: $0) }
                        drawSymbol(icon, at: landmark.point, size: 10 * unit, color: ink.sight(icon), in: $0)
                        // The pink triangle that goes up on the hill every June.
                        if landmark.name == "Twin\nPeaks" {
                            let x = landmark.point.x - 1.6 * unit, y = landmark.point.y + 1.2 * unit
                            $0.fill(path([point(x - 2.4 * unit, y - 2 * unit), point(x + 2.4 * unit, y - 2 * unit), point(x, y + 2.2 * unit)], closed: true),
                                    with: .color(rgb(0xFF6FB5)))
                        }
                    }
                    reserved.insert(area)
                }
                guard !named.contains(landmark.name.lowercased()) else {
                    if let mark { marks.append(mark) }
                    continue
                }
                captions.append(Caption(
                    text: captionText(landmark.name, size: 8 * unit, weight: .medium, color: ink.sight(landmark.icon)),
                    point: landmark.point, priority: 54, gap: (landmark.icon == nil ? 1 : 2.2) * unit,
                    alignments: landmark.icon == nil ? [.center, .south, .north] : landmark.beside ? [.east] : [.south, .east, .west, .north],
                    anchorSize: symbol, station: landmark.name, symbol: mark
                ))
            }
        }

        let laid = layout(captions, in: context, visible: visible, terrain: terrain, reserved: reserved, unit: unit)
        // Decoration and street names only take the room the useful labels left.
        var leftover = laid.reserved
        if focus == nil, detail != .overview {
            layoutTouches(&marks, &leftover, terrain: terrain, unit: unit, ink: ink)
        }
        if focus == nil, detail == .close {
            layoutStreetNames(&marks, &leftover, terrain: terrain, visible: visible, unit: unit, in: context, ink: ink)
        }
        marks += laid.placements.compactMap(\.symbol)
        marks += laid.placements.map { placement in
            .init(bounds: placement.rect, isName: true, station: placement.station, isRiderStop: placement.isRiderStop) { context in
                var target = context
                if placement.faded { target.opacity = 0.58 }
                if let color = placement.pill {
                    target.fill(rounded(placement.rect, radius: 3.6 * unit), with: .color(color))
                }
                if placement.pill == nil {
                    // A soft edge keeps names legible over anything.
                    target.addFilter(.shadow(color: ink.land, radius: 0.9 * unit))
                    target.addFilter(.shadow(color: ink.land, radius: 0.5 * unit))
                }
                target.draw(placement.text, at: placement.center)
            }
        }
        for place in style.places where !isProminent(place) {
            let point = Schematic.project(lat: place.lat, lon: place.lon)
            guard point.x.isFinite, point.y.isFinite else { continue }
            marks.append(.init(bounds: circle(point, diameter: 30 * unit)) { drawPlace(place, in: $0, unit: unit, ink: ink) })
        }
        // Home and Work are drawn last so nothing covers them.
        for (icon, sign, point) in signs {
            let area = sign.union(circle(point, diameter: 10 * unit)).insetBy(dx: -8 * unit, dy: -8 * unit)
            marks.append(.init(bounds: area) { drawSign(icon, sign, at: point, in: $0, unit: unit, ink: ink) })
        }
        return marks
    }

    private static func isProminent(_ place: Place) -> Bool {
        place.icon == "house.fill" || place.icon == "briefcase.fill"
    }

    /// The Market Street Subway turns into the color of each line where that line leaves. Colors change along
    /// it and never across it, so that it stays one clean line.
    private static func subwayShading(on tracks: [Track], dark: Bool, in context: GraphicsContext) -> GraphicsContext.Shading? {
        func color(_ id: String) -> Color? { tracks.first { $0.line.id == id }.map { routeColor($0.line, in: context, dark: dark) } }
        let start = SharedCorridor.start, end = SharedCorridor.departures.last!.point
        var stops = SharedCorridor.departures.compactMap { leaving in
            color(leaving.line).map { Gradient.Stop(color: $0, location: distance(start, leaving.point) / distance(start, end)) }
        }
        guard let first = stops.first else { return nil }
        // The K leaves with the M, so its color comes first, downtown.
        stops.insert(.init(color: color("K") ?? first.color, location: 0), at: 0)
        // Some neighbors would meet in a muddy middle. Purple goes to green by way of blue, and orange comes and goes by way of pink.
        if color("L") != nil, color("M") != nil {
            stops.insert(.init(color: rgb(0x3F7FD0), location: (stops[stops.count - 2].location + 1) / 2), at: stops.count - 1)
        }
        if let j = color("J"), let index = stops.firstIndex(where: { $0.color == j && $0.location > 0 }) {
            let place = stops[index].location
            if index + 1 < stops.count {
                stops.insert(.init(color: rgb(0xE0607A), location: place + (stops[index + 1].location - place) * 0.4), at: index + 1)
            }
            stops.insert(.init(color: rgb(0xC9549A), location: (stops[index - 1].location + place) / 2), at: index)
        }
        return .linearGradient(Gradient(stops: stops), startPoint: start, endPoint: end)
    }

    private static func drawLine(_ shape: Path, color: Color, in context: GraphicsContext, ink: Ink) {
        context.stroke(shape, with: .color(ink.land), style: StrokeStyle(lineWidth: 6.4, lineCap: .round, lineJoin: .round))
        context.stroke(shape, with: .color(color), style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))
    }

    /// Outlines that never change, built once. Tiles skip the ones they don't touch.
    private enum Terrain {
        static let shores = ([Schematic.coast, Schematic.marin, Schematic.eastBay] + Schematic.islands).map { path($0, closed: true) }
        static let parks = Schematic.parks.map { path($0.points, closed: true) }
        static let lake = path(Schematic.lakeMerced, closed: true)
        static let majorStreets = streets(major: true)
        static let minorStreets = streets(major: false)

        private static func streets(major: Bool) -> Path {
            Path { shape in
                for street in Schematic.streets where street.major == major { shape.addLines(street.points) }
            }
        }
    }

    private static func drawTerrain(_ context: inout GraphicsContext, visible: CGRect, ink: Ink) {
        context.fill(Path(visible), with: .color(ink.water))
        for shore in Terrain.shores where shore.touches(visible) {
            context.fill(shore, with: .color(ink.land))
            context.stroke(shore, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
        surroundings(&context, visible: visible, ink: ink)
        // Edges first, so that a park surveyed in sections reads as one.
        let parks = Terrain.parks.filter { $0.touches(visible) }
        for park in parks {
            context.stroke(park, with: .color(ink.parkEdge), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
        for park in parks {
            context.fill(park, with: .color(ink.park))
            context.stroke(park, with: .color(ink.park), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        if Terrain.lake.touches(visible) {
            context.fill(Terrain.lake, with: .color(ink.water))
            context.stroke(Terrain.lake, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
    }

    private static func drawStreets(_ context: inout GraphicsContext, visible: CGRect, fine: CGFloat, ink: Ink) {
        if fine > 0, Terrain.minorStreets.touches(visible) {
            context.stroke(Terrain.minorStreets, with: .color(ink.street.opacity(fine)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        if Terrain.majorStreets.touches(visible) {
            context.stroke(Terrain.majorStreets, with: .color(ink.street), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    /// The street a line's stops are on goes without saying.
    private static func shortName(_ name: String, on line: String?) -> String {
        // Stations are known by their street and district.
        if name == "16th & Mission" { return "16th St Mission" }
        if name == "24th & Mission" { return "24th St Mission" }
        let own: [String: [String]] = [
            "14": ["Mission"], "14R": ["Mission"], "22": ["Fillmore"],
            "24": ["Divisadero", "Castro"], "49": ["Van Ness", "Mission", "Ocean"],
            "J": ["Church"], "K": ["Ocean"], "L": ["Taraval"], "N": ["Judah"],
        ]
        var parts = name.components(separatedBy: " & ")
        // "Lyon St & Greenwich St" needs neither suffix.
        if parts.count == 2 { parts = parts.map { $0.hasSuffix(" St") ? String($0.dropLast(3)) : $0 } }
        let name = parts.joined(separator: " & ")
        guard parts.count == 2, let line, let streets = own[line] else { return name }
        for street in streets {
            // "San Jose" alone would read as the city.
            if parts[0] == street, parts[1] != "San Jose" { return parts[1] }
            if parts[1] == street { return parts[0] }
        }
        return name
    }

    /// Small names lying along their street, never upside down, only where clear.
    private static func layoutStreetNames(
        _ marks: inout [Plan.Mark], _ reserved: inout Obstacles, terrain: Obstacles, visible: CGRect,
        unit: CGFloat, in context: GraphicsContext, ink: Ink
    ) {
        for street in Schematic.streets.sorted(by: { $0.major && !$1.major }) {
            let text = captionText(street.name, size: 8 * unit, weight: .medium, color: ink.streetName)
            let size = context.resolve(text).measure(in: CGSize(width: 300, height: 40))
            let samples = sample(street.points, pitch: 14)
            // Work outwards from the middle of the street.
            let order = samples.indices.sorted { abs($0 - samples.count / 2) < abs($1 - samples.count / 2) }
            search: for index in order {
                var direction = samples[index].direction
                if direction.dx < -0.01 || (abs(direction.dx) <= 0.01 && direction.dy > 0) {
                    direction = CGVector(dx: -direction.dx, dy: -direction.dy)
                }
                for side: CGFloat in [-1, 1] {
                    let away = side * (size.height / 2 + 1.8)
                    let center = offset(samples[index].point, -direction.dy * away, direction.dx * away)
                    guard visible.contains(center) else { continue }
                    let count = max(2, Int(ceil(size.width / (size.height * 0.7))))
                    let boxes = (0...count).map { step -> CGRect in
                        let along = (CGFloat(step) / CGFloat(count) - 0.5) * (size.width - size.height * 0.6)
                        return circle(offset(center, direction.dx * along, direction.dy * along), diameter: size.height * 0.72)
                    }
                    guard boxes.allSatisfy({ !terrain.intersects($0) && !reserved.intersects($0) }) else { continue }
                    boxes.forEach { reserved.insert($0) }
                    let angle = atan2(direction.dy, direction.dx)
                    marks.append(.init(bounds: circle(center, diameter: size.width + size.height)) { context in
                        var turned = context
                        turned.translateBy(x: center.x, y: center.y)
                        turned.rotate(by: .radians(angle))
                        turned.draw(text, at: .zero)
                    })
                    break search
                }
            }
        }
    }

    /// The painted ladies.
    private static func layoutTouches(
        _ marks: inout [Plan.Mark], _ reserved: inout Obstacles, terrain: Obstacles, unit: CGFloat, ink: Ink
    ) {
        func add(at center: CGPoint, _ width: CGFloat, _ height: CGFloat, draw: @escaping @Sendable (GraphicsContext) -> Void) -> Bool {
            let area = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            guard !terrain.intersects(area), !reserved.intersects(area) else { return false }
            reserved.insert(area)
            marks.append(.init(bounds: area.insetBy(dx: -3, dy: -3)) { context in
                var soft = context
                soft.opacity *= 0.78
                draw(soft)
            })
            return true
        }
        // Three Victorians at Alamo Square.
        let houses = point(289.5, 283)
        _ = add(at: houses, 25 * unit, 13 * unit) { context in
            for (index, color) in ([0xC98B84, 0x8FAE9C, 0xD3B171] as [UInt32]).enumerated() {
                let x = houses.x + (CGFloat(index) - 1) * 8 * unit, y = houses.y
                let house = path([point(x - 2.8 * unit, y + 5 * unit), point(x - 2.8 * unit, y - 1.5 * unit),
                                  point(x, y - 5.5 * unit), point(x + 2.8 * unit, y - 1.5 * unit),
                                  point(x + 2.8 * unit, y + 5 * unit)], closed: true)
                context.fill(house, with: .color(rgb(color)))
                context.stroke(house, with: .color(rgb(color)), style: StrokeStyle(lineWidth: 1.2 * unit, lineJoin: .round))
            }
        }
    }

    /// Alcatraz's cellhouse and lighthouse, as heavy as a bold symbol.
    private static func drawAlcatraz(_ context: GraphicsContext, ink: Ink) {
        let style = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
        context.fill(rounded(CGRect(x: 434, y: 39, width: 12, height: 5.5), radius: 1.5), with: .color(ink.geographic))
        context.stroke(path([point(450, 43), point(450, 31)]), with: .color(ink.geographic), style: style)
        context.fill(Path(ellipseIn: circle(point(450, 31), diameter: 4.2)), with: .color(ink.geographic))
    }

    private static func drawBridges(_ context: inout GraphicsContext, visible: CGRect, ink: Ink) {
        // Golden Gate: from the Presidio to the Marin Headlands.
        drawBridge(from: point(172, 100), to: point(112, 42), towers: [0.28, 0.72], height: 22, colors: ink.dark ? (0xD9603F, 0x9C3F29, 0xEE8464) : (0xCB4A30, 0x9A3421, 0xE2694D), visible: visible, in: context)
        drawAlcatraz(context, ink: ink)
        // Bay Bridge: Rincon Hill to Oakland, over Yerba Buena Island on the way.
        let steel: (UInt32, UInt32, UInt32) = ink.dark ? (0x8797A0, 0x5D6C75, 0xA9B7BE) : (0x94A3AA, 0x6E7E86, 0xB9C5CA)
        drawBridge(from: point(570, 238), to: point(652, 158), towers: [0.1, 0.28, 0.8], ashore: [0.38, 0.6],
                   height: 14, colors: steel, visible: visible, in: context)
    }

    /// A suspension bridge seen from above and a little to the south: a roadway with an edge to it,
    /// towers that straddle it, a cable down each side, and a shadow on the water.
    /// `towers` and `ashore`, where the cables come down to an island, are fractions of its length.
    private static func drawBridge(
        from start: CGPoint, to end: CGPoint, towers: [CGFloat], ashore: [CGFloat] = [], height: CGFloat,
        colors: (face: UInt32, shade: UInt32, light: UInt32), visible: CGRect, in context: GraphicsContext
    ) {
        let area = CGRect(origin: start, size: .zero).union(CGRect(origin: end, size: .zero))
        guard visible.intersects(area.insetBy(dx: -8, dy: -8 - height)) else { return }
        let length = distance(start, end)
        // Half the roadway's width. The far side is the one higher on the map.
        var across = CGVector(dx: (end.y - start.y) / length * 2.3, dy: (start.x - end.x) / length * 2.3)
        if across.dy > 0 { across = CGVector(dx: -across.dx, dy: -across.dy) }
        func side(_ t: CGFloat, _ far: CGFloat, up: CGFloat = 0) -> CGPoint {
            point(start.x + (end.x - start.x) * t + across.dx * far, start.y + (end.y - start.y) * t + across.dy * far - up)
        }
        let face = GraphicsContext.Shading.color(rgb(colors.face)), shade = GraphicsContext.Shading.color(rgb(colors.shade))
        func roadway(dropped: CGFloat = 0) -> Path {
            path([side(0, 1, up: -dropped), side(1, 1, up: -dropped), side(1, -1, up: -dropped), side(0, -1, up: -dropped)], closed: true)
        }
        // How high the cable hangs over the roadway. Side spans run nearly straight, and the main span dips almost to it.
        let posts = ([0, 1] + towers + ashore).sorted()
        func rise(at t: CGFloat) -> CGFloat {
            let next = max(1, posts.firstIndex { $0 >= t } ?? posts.count - 1), a = posts[next - 1], b = posts[next]
            let u = (t - a) / (b - a), from = towers.contains(a) ? height : 0, to = towers.contains(b) ? height : 0
            let middle = from + to == 0 ? 0 : from == to ? -height * 0.75 : height * 0.32
            return (1 - u) * (1 - u) * from + 2 * u * (1 - u) * middle + u * u * to
        }
        func cable(_ far: CGFloat) -> Path {
            path((posts + (1..<40).map { CGFloat($0) / 40 }).sorted().map { side($0, far, up: rise(at: $0)) })
        }
        func legs(_ far: CGFloat, _ shading: GraphicsContext.Shading) {
            for t in towers {
                context.stroke(path([side(t, far, up: -6), side(t, far, up: height)]), with: shading, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
        }
        // The towers stand in the water on piers, with only a thin shadow beneath the roadway.
        context.fill(roadway(dropped: 4), with: .color(.black.opacity(0.07)))
        for far: CGFloat in [1, -1] {
            for t in towers {
                let foot = side(t, far, up: -6)
                context.fill(Path(ellipseIn: CGRect(x: foot.x - 2.6, y: foot.y - 1.2, width: 5.2, height: 2.4)), with: shade)
            }
        }
        legs(1, shade)
        context.stroke(cable(1), with: shade, lineWidth: 0.7)
        context.fill(roadway(dropped: 1.8), with: shade)
        context.fill(roadway(), with: .color(rgb(colors.light)))
        for t in towers {
            for level in [1, 0.62] {
                context.stroke(path([side(t, 1, up: height * level - 0.6), side(t, -1, up: height * level - 0.6)]), with: shade, lineWidth: 1.5)
            }
        }
        legs(-1, face)
        // Hangers, from the near cable to the roadway.
        context.stroke(Path { hangers in
            for step in 1..<Int(length / 4) {
                let t = CGFloat(step) * 4 / length
                hangers.move(to: side(t, -1))
                hangers.addLine(to: side(t, -1, up: rise(at: t)))
            }
        }, with: .color(rgb(colors.face).opacity(0.55)), lineWidth: 0.35)
        context.stroke(cable(-1), with: face, lineWidth: 0.9)
    }

    struct Ink {
        let dark: Bool

        var water: Color { dark ? rgb(0x17324A) : rgb(0xBCE4F4) }
        var land: Color { dark ? rgb(0x26292D) : rgb(0xF7F4EC) }
        var shore: Color { dark ? rgb(0x2C4B63) : rgb(0xA5D6EA) }
        var park: Color { dark ? rgb(0x263E31) : rgb(0xD5EDC5) }
        var parkEdge: Color { dark ? rgb(0x304A3B) : rgb(0xC6E4B4) }
        var street: Color { dark ? rgb(0x393E44) : .white }
        var streetName: Color { dark ? rgb(0x8E959C) : rgb(0x8B8B8F) }
        var geographic: Color { dark ? rgb(0x9DA3A9) : rgb(0x77787C) }
        var maritime: Color { dark ? rgb(0x7FAFD0) : rgb(0x4A90B8) }
        /// Sights in the greens, blues and browns of a street map.
        func sight(_ icon: String?) -> Color {
            switch icon {
            case "airplane", "sailboat.fill", "surfboard.fill", "water.waves", "ferry.fill", "wind", "beach.umbrella.fill", "paperplane.fill": dark ? rgb(0x7DB4DE) : rgb(0x3D7FB0)
            case "building.columns.fill", "antenna.radiowaves.left.and.right", "binoculars.fill", "graduationcap.fill", "hammer.fill", "baseball.fill", "ticket.fill", "paintpalette.fill", "atom", "fan.fill", "point.bottomleft.forward.to.point.topright.scurvepath.fill": dark ? rgb(0xC9A98B) : rgb(0x94704F)
            case "sun.max.fill": rgb(0xDB9A35)
            default: dark ? rgb(0x86BF8C) : rgb(0x4C8A52)
            }
        }
        var stop: Color { dark ? rgb(0xF0F2F4) : .white }
        var rim: Color { dark ? rgb(0x1B1D20) : rgb(0x2B2D31) }
        var type: Color { dark ? rgb(0xF2F3F5) : rgb(0x2B2D31) }
        var minorType: Color { dark ? rgb(0xC5CACF) : rgb(0x55585E) }
        /// The app's accent color.
        var sign: Color { dark ? rgb(0xC98073) : rgb(0xBC7468) }
    }

    private struct Caption {
        enum Alignment: CaseIterable {
            case east, west, north, south, northEast, northWest, southEast, southWest
            case center
        }

        let text: Text
        /// Narrower versions, in the order to try them.
        var compact: [Text] = []
        let point: CGPoint
        var priority: Int
        let gap: CGFloat
        let alignments: [Alignment]
        var pill: Color?
        var margin: CGSize = .zero
        var anchorSize: CGSize = .zero
        /// Other places to try, in order, when the preferred one is crowded.
        var alternates: [Spot] = []
        /// Route badges may overlap a track rather than disappear.
        var required = false
        var faded = false
        /// The station it names.
        var station: String?
        var isRiderStop = false
        /// A symbol that only appears along with its name.
        var symbol: Plan.Mark?
    }

    private struct Spot {
        let point: CGPoint
        let alignments: [Caption.Alignment]
        let gap: CGFloat
        /// The size of what is there, when it isn't the caption's own.
        var anchor: CGSize?
    }

    private struct Sample {
        let point: CGPoint
        let direction: CGVector
    }

    private struct Placement: Sendable {
        let text: Text
        let rect: CGRect
        let center: CGPoint
        let pill: Color?
        let faded: Bool
        let station: String?
        let isRiderStop: Bool
        let symbol: Plan.Mark?
    }

    fileprivate struct Station {
        let name: String
        var members: [(line: String, stop: MapStop)]
        var label: String?
        /// False for the outlying platforms of a station named elsewhere.
        var isNamed = true
        /// Where its marker runs from and to.
        var bar: (from: CGPoint, to: CGPoint)?

        var center: CGPoint {
            if let bar { return point((bar.from.x + bar.to.x) / 2, (bar.from.y + bar.to.y) / 2) }
            return CGPoint(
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

    static func rgb(_ hex: UInt32) -> Color {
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

    static func circle(_ point: CGPoint, diameter: CGFloat) -> CGRect {
        CGRect(
            x: point.x - diameter / 2, y: point.y - diameter / 2,
            width: diameter, height: diameter
        )
    }

    static func rounded(_ rect: CGRect, radius: CGFloat) -> Path {
        Path(roundedRect: rect, cornerRadius: radius)
    }

    private static func offset(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: point.x + x, y: point.y + y)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }

    static func routeColor(_ line: Line, in context: GraphicsContext, dark: Bool) -> Color {
        let baseColor = line.serviceColor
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

    /// The longest a marker reaches between the outermost of its lines, such as the 49 and 14 either side of BART.
    static let longestBar: CGFloat = 40
    /// Markers run square across Market, level or upright, and nothing else. Earlier ones win ties.
    private static let barDirections = [CGVector(dx: 0.5.squareRoot(), dy: 0.5.squareRoot()), CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: 1)]

    /// Gives a station the fewest markers that keep to those directions and that length.
    private static func separated(_ station: Station) -> [Station] {
        typealias Member = (line: String, stop: MapStop)
        // The F runs on the surface, apart from the stations below it, until it ends at Castro.
        let surface = station.name == "Castro" ? [] : station.members.filter { $0.line == "F" }
        var left = station.members.filter { member in !surface.contains { $0.line == member.line } }
        var parts: [(members: [Member], bar: (from: CGPoint, to: CGPoint))] = surface.map { ([$0], ($0.stop.point, $0.stop.point)) }
        while !left.isEmpty {
            var best: (members: [Int], bar: (from: CGPoint, to: CGPoint), length: CGFloat)?
            for way in barDirections {
                func along(_ index: Int) -> CGFloat { left[index].stop.point.x * way.dx + left[index].stop.point.y * way.dy }
                func across(_ index: Int) -> CGFloat { left[index].stop.point.y * way.dx - left[index].stop.point.x * way.dy }
                for first in left.indices {
                    let row = left.indices.filter { abs(across($0) - across(first)) < 2 && along($0) >= along(first) && along($0) <= along(first) + longestBar }
                    let length = row.map(along).max()! - along(first)
                    if let best, best.members.count >= row.count { continue }
                    let start = left[first].stop.point
                    best = (row, (start, offset(start, way.dx * length, way.dy * length)), length)
                }
            }
            guard let best else { break }
            // Anything already under the marker belongs to it.
            let covered = left.indices.filter { best.members.contains($0) || nearestPoint(to: left[$0].stop.point, on: [best.bar.from, best.bar.to]).distance < 5 }
            parts.append((covered.map { left[$0] }, best.bar))
            left = left.indices.filter { !covered.contains($0) }.map { left[$0] }
        }
        let main = parts.indices.max { parts[$0].members.count < parts[$1].members.count }
        return parts.indices.map { index in
            var part = station
            part.members = parts[index].members
            part.bar = parts[index].bar
            part.isNamed = index == main
            return part
        }
    }

    /// Every marker that joins lines, for tests.
    static func bars(on tracks: [Track]) -> [(name: String, from: CGPoint, to: CGPoint, isNamed: Bool)] {
        stations(on: tracks).flatMap(separated).compactMap { part in part.bar.map { (part.name, $0.from, $0.to, part.isNamed) } }
    }

    @discardableResult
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
            let bar = station.bar ?? (center, center), length = distance(bar.from, bar.to), reach = max(length, 4.4) / 2
            let dx = length > 0 ? (bar.to.x - bar.from.x) / length : 1, dy = length > 0 ? (bar.to.y - bar.from.y) / length : 0
            // Always as thick.
            let rect = CGRect(x: -reach - 3.1, y: -2.9, width: 2 * reach + 6.2, height: 5.8)
            let transform = CGAffineTransform(a: dx, b: dy, c: -dy, d: dx, tx: center.x, ty: center.y)
            let shape = rounded(rect, radius: rect.height / 2).applying(transform)
            context.fill(shape, with: .color(ink.stop))
            context.stroke(shape, with: .color(ink.rim), lineWidth: 1.25)
            return shape.boundingRect
        }

        let large = station.isTerminal || (station.isTransfer && station.isNamed)
        let rect = circle(center, diameter: large ? 6.8 : (station.isLocal ? 3.05 : 3.8))
        let shape = Path(ellipseIn: rect)
        context.fill(shape, with: .color(ink.stop))
        if large { context.stroke(shape, with: .color(ink.rim), lineWidth: 1.15) }
        return rect
    }

    private static func stationCaption(
        _ station: Station, footprint: CGRect, unit: CGFloat, ink: Ink
    ) -> Caption? {
        let major = !station.isLocal && (station.isShared || station.isTerminal || station.isTransfer)
        let priority = station.isLocal ? 48 : station.isTerminal ? 108 : station.isShared ? 104 : station.isTransfer ? 92 : 69
        let across = footprint.width > footprint.height
        // The Mission stations have other markers to their west, so they read eastward.
        let alignments: [Caption.Alignment] = station.name.hasSuffix("& Mission")
            ? [.northEast, .southEast, .east, .north, .south, .northWest, .southWest, .west]
            : across
            ? [.east, .west, .north, .south, .northEast, .southWest, .southEast, .northWest]
            : [.north, .south, .east, .west, .northWest, .southEast, .southWest, .northEast]
        let halfWidth = max(footprint.maxX - station.center.x, station.center.x - footprint.minX)
        let halfHeight = max(footprint.maxY - station.center.y, station.center.y - footprint.minY)
        let name = station.label ?? station.name
        func title(_ string: String) -> Text {
            captionText(
                string, size: 10 * unit,
                weight: major ? .semibold : .medium, color: major ? ink.type : ink.minorType
            )
        }
        return Caption(
            text: title(name),
            // Between close lines an intersection fits better on two rows, and a single name a little narrower.
            compact: name.contains(" & ") ? [title(name.replacingOccurrences(of: " & ", with: " &\n"))]
                : [title(name).fontWidth(Font.Width(-0.14))] + (name.lastIndex(of: " ").map { [title(name.replacingCharacters(in: $0...$0, with: "\n"))] } ?? []),
            point: station.center, priority: priority, gap: (station.isTerminal ? 5.5 : 2.8) * unit, alignments: alignments,
            anchorSize: CGSize(width: halfWidth * 2, height: halfHeight * 2),
            alternates: major
                ? (station.isTerminal ? [6, 9, 13, 18, 24] : [6, 9, 13]).map { Spot(point: station.center, alignments: alignments, gap: CGFloat($0) * unit) }
                : [],
            station: station.name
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

    /// A piece of a line that shares a street somewhere along it.
    fileprivate struct Stripe {
        let path: Path
        let width: CGFloat
    }

    /// A line in its own lane wherever it shares a street, easing over as others join and leave.
    fileprivate struct Ribbon {
        var stripes: [Stripe] = []
        /// Clears the way over other lines, but never over a line on the same street.
        var casing: [Stripe] = []
        /// Buses on Market come together in one line, as Muni Metro does underneath.
        var trunk: [Stripe] = []
        var trunkCasing: [Stripe] = []
    }

    /// Only lines that share a street with another are in the result.
    private static func ribbons(on tracks: [Track], branches: [String: [[CGPoint]]], quiet: Set<String>) -> [String: Ribbon] {
        // Metro lines join in once they have left their shared tunnel.
        let pieces = tracks.indices.flatMap { index in (branches[tracks[index].line.id] ?? [tracks[index].points]).map { (track: index, samples: sample($0, pitch: 2)) } }
        // In the order they are drawn, so that the first one here clears the way for all.
        let ranked = tracks.indices.sorted {
            func rank(_ line: Line) -> Int { (quiet.contains(line.id) ? 2 : 0) + (line.mode == "bus" ? 1 : 0) }
            let a = rank(tracks[$0].line), b = rank(tracks[$1].line)
            return a == b ? $0 < $1 : a < b
        }
        // Where every line passes, to the nearest couple of points.
        struct Cell: Hashable { let x: Int, y: Int }
        var cells: [Cell: [(track: Int, sample: Sample)]] = [:]
        for piece in pieces {
            for sample in piece.samples { cells[Cell(x: Int(floor(sample.point.x / 3)), y: Int(floor(sample.point.y / 3))), default: []].append((piece.track, sample)) }
        }
        // A bus and its Rapid or express are one line for as long as they run together.
        let families = tracks.map { track in track.line.mode == "bus" && track.line.id.first!.isNumber ? String(track.line.id.prefix(while: \.isNumber)) : track.line.id }
        var result: [String: Ribbon] = [:], sharing: Set<Int> = []
        for (index, list) in pieces where list.count > 1 {
            var place: [CGFloat] = [], width: [CGFloat] = [], clear: [CGFloat] = [], leading: [Int: CGFloat] = [:], merged: Set<Int> = []
            for (step, here) in list.enumerated() {
                // Who else is here, and whether the first of them is going the other way.
                let x = Int(floor(here.point.x / 3)), y = Int(floor(here.point.y / 3))
                var found: [Int: CGFloat] = [index: 1]
                for column in (x - 1)...(x + 1) {
                    for row in (y - 1)...(y + 1) {
                        for other in cells[Cell(x: column, y: row)] ?? [] where found[other.track] == nil {
                            let along = other.sample.direction.dx * here.direction.dx + other.sample.direction.dy * here.direction.dy
                            let dx = other.sample.point.x - here.point.x, dy = other.sample.point.y - here.point.y
                            if abs(along) > 0.98, abs(dx * here.direction.dy - dy * here.direction.dx) < 0.5 { found[other.track] = along > 0 ? 1 : -1 }
                        }
                    }
                }
                let everyone = found.keys.sorted(), family = everyone.filter { families[$0] == families[index] }
                let lines = everyone.filter { line in !everyone.contains { $0 < line && families[$0] == families[line] } }, count = CGFloat(lines.count)
                let lane = lines.firstIndex { families[$0] == families[index] }!
                let onMarket = lines.count > 1 && abs(here.point.x + here.point.y - Grid.marketBuses) < 0.5
                if onMarket { merged.insert(step) }
                let total: CGFloat = lines.count == 1 ? 4.4 : onMarket ? 6.5 : min(3.2 * count, 9.6)
                width.append(onMarket ? 4.4 : total / count)
                place.append(onMarket ? 0 : (CGFloat(lane) - (count - 1) / 2) * total / count * found[lines[0]]!)
                clear.append(lines.count == 1 && ranked.first(where: family.contains) == index ? 1 : 0)
                if everyone.count > 1 { sharing.insert(index) }
                if lines.count > 1 {
                    if ranked.first(where: everyone.contains) == index { leading[step] = total + 2 }
                }
            }
            // The space beside a line closes before it reaches the others.
            let open = clear.indices.map { step in clear[max(0, step - 6)...min(clear.count - 1, step + 6)].min()! }
            let place2 = eased(place), width2 = eased(width), open2 = eased(open, by: 3)
            let moved = list.indices.map { step in
                offset(list[step].point, -list[step].direction.dy * place2[step], list[step].direction.dx * place2[step])
            }
            var ribbon = result[tracks[index].line.id] ?? Ribbon()
            ribbon.casing += runs(of: list.map(\.point), widths: list.indices.map { merged.contains($0) ? 0 : leading[$0] ?? 0 })
            ribbon.trunkCasing += runs(of: list.map(\.point), widths: list.indices.map { merged.contains($0) ? leading[$0] ?? 0 : 0 })
            ribbon.casing += runs(of: moved, widths: list.indices.map { open2[$0] > 0.05 ? width2[$0] + 2 * open2[$0] : 0 })
            ribbon.stripes += runs(of: moved, widths: list.indices.map { merged.contains($0) ? 0 : width2[$0] })
            ribbon.trunk += runs(of: list.map(\.point), widths: list.indices.map { merged.contains($0) && leading[$0] != nil ? 6.5 : 0 })
            result[tracks[index].line.id] = ribbon
        }
        let alone = Set(tracks.indices).subtracting(sharing).map { tracks[$0].line.id }
        return result.filter { !alone.contains($0.key) }
    }

    /// Spreads each change over a stretch either side of it.
    private static func eased(_ values: [CGFloat], by reach: Int = 5) -> [CGFloat] {
        (0..<2).reduce(values) { values, _ in
            values.indices.map { index in
                // Narrower toward the ends, so that they stay where they are.
                let reach = min(reach, index, values.count - 1 - index)
                return values[(index - reach)...(index + reach)].reduce(0, +) / CGFloat(2 * reach + 1)
            }
        }
    }

    /// Strokes of one width each. Nothing is drawn where the width is zero.
    private static func runs(of points: [CGPoint], widths: [CGFloat]) -> [Stripe] {
        let steps = widths.map { ($0 * 8).rounded() / 8 }
        var result: [Stripe] = [], start = 0
        while start < points.count - 1 {
            var end = start + 1
            while end < points.count - 1, steps[end] == steps[start] { end += 1 }
            if steps[start] > 0 { result.append(Stripe(path: path(Array(points[start...end])), width: steps[start])) }
            start = end
        }
        return result
    }

    /// One badge per route, on the stretch farthest from other routes (termini win ties).
    private static func routeCaptions(
        index: Int, track: Track, samples: [[Sample]], branchSamples: [Sample]?, color: Color,
        unit: CGFloat, spacing: CGFloat, context: GraphicsContext
    ) -> [Caption] {
        let own = branchSamples ?? samples[index]
        guard !own.isEmpty else { return [] }
        let others = samples.enumerated().filter { $0.offset != index }.flatMap { $0.element.map(\.point) }
        let badge = track.line.mode == "bart" ? "BART" : track.line.badge
        let text = captionText(badge, size: 10.4 * unit, weight: .bold, color: badgeInk(color, in: context))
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
        let ranked = own.indices.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
        func caption(_ positions: [Int], required: Bool) -> Caption {
            let spots = positions.map(spot)
            return Caption(
                // After sights and districts: a badge has a whole line to choose from.
                text: text, point: spots[0].point, priority: required ? 53 : 51, gap: gap, alignments: spots[0].alignments,
                pill: color, margin: margin, alternates: Array(spots.dropFirst()), required: required
            )
        }
        // One close to each end, which matter more than any other name but the ends' own.
        let reach = 110 * unit
        var ends: [Caption] = [], taken: [CGPoint] = []
        for end in [samples[index].first, samples[index].last].compactMap({ $0?.point }) where taken.allSatisfy({ distance($0, end) > reach * 0.8 }) {
            // Lines that end together in the subway are told apart where they leave it.
            let close = own.indices.filter { distance(own[$0].point, end) < reach }.sorted { distance(own[$0].point, end) < distance(own[$1].point, end) }
            guard !close.isEmpty else { continue }
            var badge = caption(close, required: false)
            badge.priority = 106
            ends.append(badge)
            taken.append(end)
        }
        if !ends.isEmpty {
            // More along the way, once the map is large enough.
            var middle: [Int] = []
            while middle.count < 3, let next = ranked.first(where: { candidate in
                scores[candidate] > 16 && (taken + middle.map { own[$0].point }).allSatisfy { distance($0, own[candidate].point) > spacing }
            }) { middle.append(next) }
            return ends + middle.map { position in
                caption(ranked.filter { distance(own[$0].point, own[position].point) < spacing / 4 }, required: false)
            }
        }
        var chosen = [ranked[0]]
        while chosen.count < 4, let next = ranked.first(where: { candidate in
            scores[candidate] > 16 && chosen.allSatisfy { distance(own[$0].point, own[candidate].point) > spacing }
        }) { chosen.append(next) }
        return chosen.enumerated().map { index, position in
            // The first may go anywhere the others won't, starting close to its best place.
            index == 0 ? caption(ranked.filter { candidate in
                chosen.dropFirst().allSatisfy { distance(own[$0].point, own[candidate].point) > spacing * 0.9 }
            }, required: true)
                : caption(ranked.filter { distance(own[$0].point, own[position].point) < spacing / 4 }, required: false)
        }
    }

    /// Neighbourhoods, parks and water share one quiet style.
    private static func geographicCaptions(named: Set<String>, detail: Detail, unit: CGFloat, ink: Ink) -> [Caption] {
        let regions = Schematic.regionalNames.map { district($0.name, at: $0.point, color: ink.geographic, unit: unit) }
        let bay = district("San Francisco Bay", at: CGPoint(x: 540, y: 50), color: ink.maritime, unit: unit)
        // From afar there's only room for a few names.
        let anchors = detail != .overview ? [] : Schematic.neighborhoods.filter { Detail.anchorDistricts.contains($0.name) && !named.contains($0.name.lowercased()) }
        return regions + [bay] + anchors.map { district($0.name, at: $0.spots[0], color: ink.geographic, unit: unit) }
    }

    private static func district(_ name: String, at point: CGPoint, color: Color, unit: CGFloat, under emblem: CGSize = .zero) -> Caption {
        let text = Text(verbatim: name.uppercased())
            .font(.system(size: 8 * unit, weight: .semibold))
            .tracking(0.7 * unit)
            .foregroundColor(color)
        return Caption(text: text, point: point, priority: 57, gap: 1.5 * unit,
                       alignments: emblem == .zero ? [.center, .north, .south] : [.south, .north, .east, .west], anchorSize: emblem)
    }

    private static func drawSymbol(
        _ name: String, at point: CGPoint, size: CGFloat, color: Color, in context: GraphicsContext
    ) {
        context.draw(context.resolve(symbolText(name, size: size, color: color)), at: point)
    }

    private static func symbolText(_ name: String, size: CGFloat, color: Color) -> Text {
        Text(Image(systemName: name))
            .font(.system(size: size, weight: .bold))
            .foregroundColor(color)
    }

    /// Home and Work: a rectangular signpost, as vehicles are round.
    private static func drawSign(_ icon: String, _ sign: CGRect, at point: CGPoint, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let edge = sign.midY < point.y ? sign.maxY : sign.minY
        let inward = (sign.midY - edge) / 4
        var shape = rounded(sign, radius: 7 * unit)
        // Its tip stops short, leaving room for the rider's dot, and a small dot marks the spot.
        let tip = CGPoint(x: point.x, y: edge + (point.y - edge) * 0.4)
        shape = shape.union(path([CGPoint(x: point.x - 5 * unit, y: edge), tip, CGPoint(x: point.x + 5 * unit, y: edge),
                                  CGPoint(x: point.x + 5 * unit, y: edge + inward), CGPoint(x: point.x - 5 * unit, y: edge + inward)], closed: true))
        context.stroke(shape, with: .color(ink.land), style: StrokeStyle(lineWidth: 6 * unit, lineJoin: .round))
        context.fill(shape, with: .color(ink.sign))
        context.fill(Path(ellipseIn: circle(point, diameter: 8.5 * unit)), with: .color(ink.land))
        context.fill(Path(ellipseIn: circle(point, diameter: 5.5 * unit)), with: .color(ink.sign))
        drawSymbol(icon, at: CGPoint(x: sign.midX, y: sign.midY), size: 12.5 * unit, color: .white, in: context)
    }

    /// Other saved places are smaller signs of the same kind.
    private static func drawPlace(_ place: Place, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let point = Schematic.project(lat: place.lat, lon: place.lon)
        let badge = rounded(circle(point, diameter: 18 * unit), radius: 5 * unit)
        context.stroke(badge, with: .color(ink.land), lineWidth: 5 * unit)
        context.fill(badge, with: .color(ink.sign))
        drawSymbol(place.icon, at: point, size: 9 * unit, color: .white, in: context)
    }

    static func visibleRect(_ context: GraphicsContext) -> CGRect {
        let clip = context.clipBoundingRect
        if !clip.isNull, !clip.isInfinite, !clip.isEmpty {
            return clip
        }
        return CGRect(x: -2_000, y: -2_000, width: 4_660, height: 4_700)
    }

    private static func fontScale(_ scale: CGFloat) -> CGFloat {
        max(0.54, min(1.3, pow(max(scale, 0.08), -0.66)))
    }

    private static func captionText(_ title: String, size: CGFloat, weight: Font.Weight, color: Color) -> Text {
        Text(verbatim: title)
            .font(.system(size: size, weight: weight))
            .foregroundColor(color)
    }

    private static func layout(
        _ captions: [Caption],
        in context: GraphicsContext,
        visible: CGRect,
        terrain: Obstacles,
        reserved: Obstacles,
        unit: CGFloat
    ) -> (placements: [Placement], reserved: Obstacles) {
        var reserved = reserved
        var placements: [Placement] = []
        let stableOrder = captions.enumerated().sorted {
            $0.element.priority == $1.element.priority
                ? $0.offset < $1.offset
                : $0.element.priority > $1.element.priority
        }
        let inset = visible.insetBy(dx: 2 * unit, dy: 2 * unit)

        for (_, caption) in stableOrder {
            var text = caption.text
            var measured = context.resolve(text).measure(in: CGSize(width: 300, height: 40))
            var size = CGSize(
                width: ceil(measured.width) + 2 * caption.margin.width,
                height: ceil(measured.height) + 2 * caption.margin.height
            )
            let spots = [Spot(point: caption.point, alignments: caption.alignments, gap: caption.gap)] + caption.alternates

            func place(avoidingTracks: Bool, slid: CGFloat = 0) -> Bool {
                for spot in spots where visible.insetBy(dx: -12 * unit, dy: -12 * unit).contains(spot.point) {
                    for alignment in spot.alignments {
                        var center = labelCenter(caption, at: spot, size: size, alignment: alignment)
                        if slid != 0 {
                            // Above or below, a name needn't be centered.
                            guard alignment == .north || alignment == .south else { continue }
                            center.x += slid * size.width
                        }
                        let rect = CGRect(
                            x: center.x - size.width / 2, y: center.y - size.height / 2,
                            width: size.width, height: size.height
                        )
                        guard inset.contains(rect),
                              !reserved.intersects(rect),
                              !avoidingTracks || !terrain.intersects(rect.insetBy(dx: -0.6 * unit, dy: -0.35 * unit))
                        else { continue }
                        reserved.insert(rect.insetBy(dx: -2.35 * unit, dy: -1.2 * unit))
                        placements.append(Placement(text: text, rect: rect, center: center, pill: caption.pill, faded: caption.faded, station: caption.station, isRiderStop: caption.isRiderStop, symbol: caption.symbol))
                        return true
                    }
                }
                return false
            }

            var fitted = place(avoidingTracks: true)
            func slide() -> Bool { !caption.compact.isEmpty && [-0.3, 0.3, -0.45, 0.45].contains { place(avoidingTracks: true, slid: $0) } }
            if !fitted { fitted = slide() }
            for compact in caption.compact where !fitted {
                text = compact
                measured = context.resolve(text).measure(in: CGSize(width: 300, height: 40))
                size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
                fitted = place(avoidingTracks: true) || slide()
            }
            if !fitted, caption.required { _ = place(avoidingTracks: false) }
        }
        return (placements, reserved)
    }

    private static func labelCenter(
        _ caption: Caption, at spot: Spot, size: CGSize, alignment: Caption.Alignment
    ) -> CGPoint {
        let point = spot.point
        let anchor = spot.anchor ?? caption.anchorSize
        let x = (size.width + anchor.width) / 2 + spot.gap
        let y = (size.height + anchor.height) / 2 + spot.gap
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

extension Path {
    /// Whether any of it, with room for its outline, may show in `area`.
    func touches(_ area: CGRect) -> Bool { boundingRect.insetBy(dx: -6, dy: -6).intersects(area) }
}

// MARK: - Assembly

/// The map putting itself together.
extension Drawing {
    /// When each step starts and how long it takes, in seconds.
    struct Pace {
        let outline, color, streets, lines: (start: Double, length: Double)
        /// `spread` is how much later the farthest names and symbols come than the middle ones.
        let marks: (start: Double, spread: Double, length: Double)
        /// Seconds until everything is in place.
        var total: Double { marks.start + marks.spread * 1.1 + marks.length }

        /// The first launch. Lines stay out of it, since those are the rider's to choose.
        static let first = Pace(outline: (0, 1.4), color: (1.1, 0.8), streets: (1.5, 0.9), lines: (0, 0), marks: (2.1, 1.1, 0.4))
        /// Every launch after that, with the rider's lines.
        static let usual = Pace(outline: (0, 0.24), color: (0.08, 0.2), streets: (0.1, 0.28), lines: (0.16, 0.4), marks: (0.24, 0.2, 0.2))
    }

    /// The shores near the city as open strokes, without the far edges that only close their shapes.
    private static let outlines: [Path] = {
        let near = CGRect(x: -200, y: -300, width: 1_200, height: 1_400)
        return ([Schematic.coast, Schematic.marin, Schematic.eastBay] + Schematic.islands).flatMap { shore in
            shore.split { !near.contains($0) }.filter { $0.count > 1 }.map { path(Array($0)) }
        }
    }()

    /// Draws the city as it stands `time` seconds in: shoreline, color, streets, then its neighborhoods and sights.
    /// The rider's lines, if any, run from one end to the other along the way.
    static func assemble(_ context: inout GraphicsContext, plan: Plan, pace: Pace, time: Double) {
        /// How far along a step is, easing in and out.
        func progress(_ step: (start: Double, length: Double)) -> Double {
            let t = min(1, max(0, (time - step.start) / step.length))
            return t * t * (3 - 2 * t)
        }
        /// Grows from nothing around a point, a little past full size and back.
        func pop(_ center: CGPoint, at start: Double, _ draw: (GraphicsContext) -> Void) {
            let t = min(1, max(0, (time - start) / pace.marks.length))
            guard t > 0 else { return }
            guard t < 1 else { return draw(context) }
            let size = 1 + 2.7 * pow(t - 1, 3) + 1.7 * pow(t - 1, 2)
            var layer = context
            layer.opacity = min(1, t * 2.5)
            layer.translateBy(x: center.x, y: center.y)
            layer.scaleBy(x: max(0.01, size), y: max(0.01, size))
            layer.translateBy(x: -center.x, y: -center.y)
            draw(layer)
        }

        let ink = Ink(dark: plan.style.dark), visible = visibleRect(context)
        // Placed on the first frame, while there is nothing to see yet.
        let marks = plan.marks.withLock { marks in
            if let marks { return marks }
            let new = layoutMarks(plan, in: context)
            marks = new
            return new
        }
        context.fill(Path(visible), with: .color(ink.land))

        let color = progress(pace.color)
        if color > 0 {
            var layer = context
            layer.opacity = color
            layer.drawLayer {
                drawTerrain(&$0, visible: visible, ink: ink)
                drawBridges(&$0, visible: visibleRect($0), ink: ink)
            }
        }
        if color < 1 {
            let trace = progress(pace.outline)
            for outline in outlines {
                context.stroke(outline.trimmedPath(from: 0, to: trace), with: .color(ink.geographic.opacity(1 - color)),
                               style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
        }
        let streets = progress(pace.streets)
        if streets > 0 {
            for street in Schematic.streets where street.major {
                context.stroke(path(street.points).trimmedPath(from: 0, to: streets), with: .color(ink.street),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }

        let tracks = plan.style.tracks, run = tracks.isEmpty ? 0 : progress(pace.lines)
        if run > 0 {
            var layer = context
            if run < 1 {
                // Uncovers the finished map along each line, which keeps shared streets and colors right.
                layer.clipToLayer { mask in
                    for track in tracks {
                        mask.stroke(path(track.points).trimmedPath(from: 0, to: run), with: .color(.black),
                                    style: StrokeStyle(lineWidth: 18, lineCap: .round, lineJoin: .round))
                    }
                }
            }
            drawShapes(&layer, plan: plan, scale: plan.scale, visible: visible)
        }

        // The rest ripples out from the middle of the city.
        let middle = point(380, 360)
        func ripple(_ spot: CGPoint) -> Double { min(1, distance(spot, middle) / 420) }
        for mark in marks where mark.bounds.intersects(visible) {
            let center = point(mark.bounds.midX, mark.bounds.midY)
            pop(center, at: pace.marks.start + (ripple(center) + (mark.isName ? 0.1 : 0)) * pace.marks.spread) { mark.draw($0) }
        }
    }
}
