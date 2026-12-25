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
            "Ocean Beach", "SF Zoo", "Fisherman’s Wharf", "Marina", "Daly City", "4th & King",
        ]
        static let anchorDistricts: Set<String> = ["RICHMOND", "SUNSET", "MISSION", "SOMA"]
    }

    /// What decides the look of the map, apart from where it is on screen.
    struct Style {
        let tracks: [Track]
        let places: [Place]
        var selected: String?
        var quiet: Set<String> = []
        var dark = false
    }

    /// Names, badges and symbols placed once for the whole map. Every tile draws from
    /// the same plan, so nothing moves when the map does.
    final class Plan: Sendable {
        fileprivate struct Mark: Sendable {
            let bounds: CGRect
            var isName = false
            let draw: @Sendable (GraphicsContext) -> Void
        }

        let style: Style
        let scale: CGFloat
        fileprivate let shared: (corridors: [SharedCorridor], branches: [String: [[CGPoint]]])
        /// Lines without a shared trunk, running side by side where they share a street.
        fileprivate let stripes: [String: [Stripe]]
        fileprivate let stations: [Station]
        /// Measuring text needs a graphics context, so the first tile to draw fills this in.
        fileprivate let marks = Mutex<[Mark]?>(nil)

        /// Where names and badges are, once the first tile has drawn.
        var names: [CGRect] {
            marks.withLockIfAvailable { $0?.filter(\.isName).map(\.bounds) ?? [] } ?? []
        }

        init(_ style: Style, scale: CGFloat) {
            self.style = style
            self.scale = Detail.layoutScale(scale)
            shared = SharedCorridor.layout(on: style.tracks)
            let trunked = Set(shared.corridors.flatMap(\.routeIDs))
            stripes = style.selected == nil ? Drawing.stripes(on: style.tracks.filter { !trunked.contains($0.line.id) }) : [:]
            let focus = style.tracks.first { $0.line.id == style.selected }
            let loud = focus.map { [$0] } ?? style.tracks.filter { !style.quiet.contains($0.line.id) }
            stations = Drawing.stations(on: loud).flatMap(Drawing.separated)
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
        var bridges = context
        if focus != nil { bridges.opacity = 0.4 }
        drawBridges(&bridges, ink: ink)
        // A shared section stays strong while any of its lines is near.
        func isQuiet(_ corridor: SharedCorridor) -> Bool { corridor.routeIDs.allSatisfy(hushed.contains) }
        func drawNetwork(_ layer: inout GraphicsContext) {
            if !hushed.isEmpty {
                var faint = layer
                faint.opacity *= 0.5
                faint.drawLayer { under in
                    let style = StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                    for corridor in shared.corridors where isQuiet(corridor) {
                        under.stroke(path(corridor.points), with: .color(dark ? rgb(0x9BAEB4) : rgb(0x596D76)), style: style)
                    }
                    for track in tracks where hushed.contains(track.line.id) {
                        let color = GraphicsContext.Shading.color(routeColor(track.line, in: under, dark: dark))
                        if let stripes = plan.stripes[track.line.id] {
                            for stripe in stripes {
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
                layer.stroke(shape, with: .color(dark ? rgb(0x9BAEB4) : rgb(0x596D76)), style: StrokeStyle(
                    lineWidth: 6.5, lineCap: .round, lineJoin: .round))
            }
            // Buses sit above the rail bundle so a chosen route stays traceable through junctions.
            let drawOrder = loud.filter { $0.line.mode != "bus" } + loud.filter { $0.line.mode == "bus" }
            for track in drawOrder where track.line.id != focus?.line.id {
                if let stripes = plan.stripes[track.line.id] {
                    let color = GraphicsContext.Shading.color(routeColor(track.line, in: layer, dark: dark))
                    for stripe in stripes where stripe.leads {
                        layer.stroke(stripe.center, with: .color(ink.land), style: StrokeStyle(lineWidth: stripe.total + 2, lineCap: .round, lineJoin: .round))
                    }
                    for stripe in stripes {
                        layer.stroke(stripe.path, with: color, style: StrokeStyle(lineWidth: stripe.width, lineCap: .round, lineJoin: .round))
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
                    badges[i].priority = 52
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
            case .overview: wanted = focus != nil ? major : Detail.anchorNames.contains(station.name)
            case .rider: wanted = focus != nil || major || station.isShared && !station.isLocal
            case .close: wanted = true
            }
            guard wanted, station.isNamed, !sights.contains(station.name) else { continue }
            let lines = Set(station.members.map(\.line))
            stations[index].label = shortName(station.name, on: lines.count == 1 ? lines.first : nil)
            if let caption = stationCaption(stations[index], footprint: footprint, unit: unit, ink: ink) {
                captions.append(caption)
                named.insert(station.name.lowercased())
            }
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
                let side = 21 * unit, stem = 6 * unit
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
                reserved.insert(circle(point, diameter: 18 * unit))
                captions.append(Caption(
                    text: captionText(place.name, size: 10.5 * unit, weight: .bold, color: ink.type),
                    point: point, priority: 130, gap: 11 * unit, alignments: Caption.Alignment.allCases,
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
                    anchorSize: symbol, symbol: mark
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
            .init(bounds: placement.rect, isName: true) { context in
                var target = context
                if placement.faded { target.opacity = 0.65 }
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

    private static func drawBridges(_ context: inout GraphicsContext, ink: Ink) {
        // Golden Gate: from the Presidio to the Marin Headlands.
        drawBridge(from: point(172, 100), to: point(112, 42), towers: [0.3, 0.7], height: 21,
                   color: ink.dark ? rgb(0xE0613F) : rgb(0xC8432B), in: context)
        // Bay Bridge: Rincon Hill to Yerba Buena, then on to Oakland.
        let steel = ink.dark ? rgb(0x8E9DA2) : rgb(0x8D9B9F)
        drawBridge(from: point(574, 232), to: point(598, 200), towers: [0.28, 0.74], height: 14, color: steel, in: context)
        drawAlcatraz(context, ink: ink)
        drawBridge(from: point(614, 190), to: point(650, 160), towers: [0.42], height: 15, color: steel, in: context)
    }

    /// A suspension bridge in elevation: a deck, upright towers and sagging cables.
    private static func drawBridge(
        from start: CGPoint, to end: CGPoint, towers: [CGFloat], height: CGFloat,
        color: Color, in context: GraphicsContext
    ) {
        func deck(_ t: CGFloat) -> CGPoint {
            point(start.x + (end.x - start.x) * t, start.y + (end.y - start.y) * t)
        }
        let tops = towers.map { offset(deck($0), 0, -height) }
        let cable = Path { shape in
            shape.move(to: start)
            var previous = start
            for (index, top) in (tops + [end]).enumerated() {
                // Side spans run nearly straight; the main span dips to the deck.
                let main = index > 0 && index < tops.count
                let t = main ? (towers[index - 1] + towers[index]) / 2 : 0
                let middle = point((previous.x + top.x) / 2, (previous.y + top.y) / 2)
                let control = main
                    ? offset(deck(t), 0, height * 0.7)
                    : offset(middle, 0, height * 0.18)
                shape.addQuadCurve(to: top, control: control)
                previous = top
            }
        }
        context.stroke(cable, with: .color(color), lineWidth: 1)
        context.stroke(path([start, end]), with: .color(color), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
        for (tower, top) in zip(towers, tops) {
            context.stroke(path([offset(deck(tower), 0, 4), top]), with: .color(color),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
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
            case "building.columns.fill", "binoculars.fill", "graduationcap.fill", "hammer.fill", "baseball.fill", "ticket.fill", "paintpalette.fill", "atom", "fan.fill", "point.bottomleft.forward.to.point.topright.scurvepath.fill": dark ? rgb(0xC9A98B) : rgb(0x94704F)
            case "sun.max.fill": rgb(0xDB9A35)
            default: dark ? rgb(0x86BF8C) : rgb(0x4C8A52)
            }
        }
        var stop: Color { dark ? rgb(0xF0F2F4) : .white }
        var rim: Color { dark ? rgb(0x1B1D20) : rgb(0x2B2D31) }
        var type: Color { dark ? rgb(0xF2F3F5) : rgb(0x2B2D31) }
        var minorType: Color { dark ? rgb(0xC5CACF) : rgb(0x55585E) }
        var sign: Color { dark ? rgb(0xF7F5EC) : rgb(0x17211F) }
        var onSign: Color { dark ? rgb(0x17211F) : .white }
    }

    private struct Caption {
        enum Alignment: CaseIterable {
            case east, west, north, south, northEast, northWest, southEast, southWest
            case center
        }

        let text: Text
        var compact: Text?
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
        /// A symbol that only appears along with its name.
        var symbol: Plan.Mark?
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

    private struct Placement: Sendable {
        let text: Text
        let rect: CGRect
        let center: CGPoint
        let pill: Color?
        let faded: Bool
        let symbol: Plan.Mark?
    }

    fileprivate struct Station {
        let name: String
        var members: [(line: String, stop: MapStop)]
        var label: String?
        /// False for the outlying platforms of a station named elsewhere.
        var isNamed = true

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

    /// Splits a station whose lines are drawn far apart, so that only neighbouring
    /// lines share a marker. A long bar across the map says less than separate dots.
    private static func separated(_ station: Station) -> [Station] {
        var groups: [[(line: String, stop: MapStop)]] = []
        for member in station.members {
            // The F runs on the surface, apart from the stations below it, until it ends at Castro.
            func joins(_ group: [(line: String, stop: MapStop)]) -> Bool {
                group.contains {
                    (($0.line == "F") == (member.line == "F") || station.name == "Castro") && distance($0.stop.point, member.stop.point) <= 28
                }
            }
            let near = groups.filter(joins)
            groups.removeAll(where: joins)
            groups.append(near.flatMap { $0 } + [member])
        }
        guard groups.count > 1 else { return [station] }
        let main = groups.indices.max { groups[$0].count < groups[$1].count }
        return groups.indices.map { index in
            var part = station
            part.members = groups[index]
            part.isNamed = index == main
            return part
        }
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
            // Members that do not line up (Balboa Park and Church) become linked dots, not one large blob.
            if bottom - top > 5 {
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
            compact: name.contains(" & ") ? title(name.replacingOccurrences(of: " & ", with: " &\n")) : title(name).fontWidth(Font.Width(-0.14)),
            point: station.center, priority: priority, gap: (station.isTerminal ? 5.5 : 2.8) * unit, alignments: alignments,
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

    /// A stretch of a line that shares its street, moved to its own side of it.
    fileprivate struct Stripe {
        let path: Path
        let center: Path
        let width: CGFloat
        /// All the lines on this street together.
        let total: CGFloat
        /// The first of them to be drawn clears the way for the rest.
        let leads: Bool
    }

    /// Only lines that share a street with another are in the result.
    private static func stripes(on tracks: [Track]) -> [String: [Stripe]] {
        let samples = tracks.map { sample($0.points, pitch: 2) }
        let ranked = tracks.indices.filter { tracks[$0].line.mode != "bus" } + tracks.indices.filter { tracks[$0].line.mode == "bus" }
        // Where every line passes, to the nearest couple of points.
        struct Cell: Hashable { let x: Int, y: Int }
        var cells: [Cell: [(track: Int, sample: Sample)]] = [:]
        for (index, list) in samples.enumerated() {
            for sample in list { cells[Cell(x: Int(floor(sample.point.x / 3)), y: Int(floor(sample.point.y / 3))), default: []].append((index, sample)) }
        }
        var result: [String: [Stripe]] = [:]
        for (index, list) in samples.enumerated() {
            // Who else is here, and which way the first of them is going.
            let company = list.map { here -> (lines: [Int], direction: CGVector) in
                let x = Int(floor(here.point.x / 3)), y = Int(floor(here.point.y / 3))
                var found = [index: here.direction]
                for column in (x - 1)...(x + 1) {
                    for row in (y - 1)...(y + 1) {
                        for other in cells[Cell(x: column, y: row)] ?? [] where found[other.track] == nil {
                            let along = other.sample.direction.dx * here.direction.dx + other.sample.direction.dy * here.direction.dy
                            let dx = other.sample.point.x - here.point.x, dy = other.sample.point.y - here.point.y
                            let aside = abs(dx * here.direction.dy - dy * here.direction.dx)
                            if abs(along) > 0.98, aside < 0.5 { found[other.track] = along > 0 ? here.direction : CGVector(dx: -here.direction.dx, dy: -here.direction.dy) }
                        }
                    }
                }
                let lines = found.keys.sorted()
                return (lines, found[lines[0]]!)
            }
            guard company.contains(where: { $0.lines.count > 1 }) else { continue }
            var stretches: [Stripe] = []
            var start = 0
            while start < list.count - 1 {
                var end = start + 1
                while end < list.count - 1, company[end].lines == company[start].lines { end += 1 }
                let lines = company[start].lines, count = CGFloat(lines.count)
                let total = lines.count == 1 ? 4.4 : min(3.2 * count, 9.6), width = total / count
                let place = (CGFloat(lines.firstIndex(of: index)!) - (count - 1) / 2) * width
                let moved = (start...end).map { step -> CGPoint in
                    let way = company[min(step, end - 1)].direction
                    return offset(list[step].point, -way.dy * place, way.dx * place)
                }
                stretches.append(Stripe(path: path(moved), center: path(list[start...end].map(\.point)), width: width, total: total,
                                        leads: ranked.first(where: lines.contains) == index))
                start = end
            }
            result[tracks[index].line.id] = stretches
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

    /// Home and Work: a rectangular signpost in the ink color, as vehicles are round and colorful.
    private static func drawSign(_ icon: String, _ sign: CGRect, at point: CGPoint, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let edge = sign.midY < point.y ? sign.maxY : sign.minY
        let inward = (sign.midY - edge) / 4
        var shape = rounded(sign, radius: 5.5 * unit)
        shape = shape.union(path([CGPoint(x: point.x - 5 * unit, y: edge), point, CGPoint(x: point.x + 5 * unit, y: edge),
                                  CGPoint(x: point.x + 5 * unit, y: edge + inward), CGPoint(x: point.x - 5 * unit, y: edge + inward)], closed: true))
        context.stroke(shape, with: .color(ink.land), style: StrokeStyle(lineWidth: 4 * unit, lineJoin: .round))
        context.fill(shape, with: .color(ink.sign))
        drawSymbol(icon, at: CGPoint(x: sign.midX, y: sign.midY), size: 12.5 * unit, color: ink.onSign, in: context)
    }

    /// Other saved places are smaller signs of the same kind.
    private static func drawPlace(_ place: Place, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let point = Schematic.project(lat: place.lat, lon: place.lon)
        let badge = rounded(circle(point, diameter: 15 * unit), radius: 4 * unit)
        context.stroke(badge, with: .color(ink.land), lineWidth: 3 * unit)
        context.fill(badge, with: .color(ink.sign))
        drawSymbol(place.icon, at: point, size: 8.5 * unit, color: ink.onSign, in: context)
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
                        placements.append(Placement(text: text, rect: rect, center: center, pill: caption.pill, faded: caption.faded, symbol: caption.symbol))
                        return true
                    }
                }
                return false
            }

            var fitted = place(avoidingTracks: true)
            if !fitted, let compact = caption.compact {
                text = compact
                measured = context.resolve(text).measure(in: CGSize(width: 300, height: 40))
                size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
                fitted = place(avoidingTracks: true)
            }
            if !fitted, caption.required { _ = place(avoidingTracks: false) }
        }
        return (placements, reserved)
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

extension Path {
    /// Whether any of it, with room for its outline, may show in `area`.
    func touches(_ area: CGRect) -> Bool { boundingRect.insetBy(dx: -6, dy: -6).intersects(area) }
}

// MARK: - Assembly

/// The map putting itself together, for the first launch.
extension Drawing {
    /// Seconds until everything is in place.
    static let assemblyTime = 3.7

    /// The shores near the city as open strokes, without the far edges that only close their shapes.
    private static let outlines: [Path] = {
        let near = CGRect(x: -200, y: -300, width: 1_200, height: 1_400)
        return ([Schematic.coast, Schematic.marin, Schematic.eastBay] + Schematic.islands).flatMap { shore in
            shore.split { !near.contains($0) }.filter { $0.count > 1 }.map { path(Array($0)) }
        }
    }()

    /// Draws the city as it stands `time` seconds in: shoreline, color, streets, then its neighborhoods and sights.
    /// Lines stay out of it, since those are the rider's to choose.
    static func assemble(_ context: inout GraphicsContext, plan: Plan, time: Double) {
        /// How far along a step is, easing in and out.
        func progress(_ start: Double, _ length: Double) -> Double {
            let t = min(1, max(0, (time - start) / length))
            return t * t * (3 - 2 * t)
        }
        /// Grows from nothing around a point, a little past full size and back.
        func pop(_ center: CGPoint, at start: Double, _ draw: (GraphicsContext) -> Void) {
            let t = min(1, max(0, (time - start) / 0.4))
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

        let color = progress(1.1, 0.8)
        if color > 0 {
            var layer = context
            layer.opacity = color
            layer.drawLayer {
                drawTerrain(&$0, visible: visible, ink: ink)
                drawBridges(&$0, ink: ink)
            }
        }
        if color < 1 {
            let trace = progress(0, 1.4)
            for outline in outlines {
                context.stroke(outline.trimmedPath(from: 0, to: trace), with: .color(ink.geographic.opacity(1 - color)),
                               style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            }
        }
        let streets = progress(1.5, 0.9)
        if streets > 0 {
            for street in Schematic.streets where street.major {
                context.stroke(path(street.points).trimmedPath(from: 0, to: streets), with: .color(ink.street),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }

        // The rest ripples out from the middle of the city.
        let middle = point(380, 360)
        func ripple(_ spot: CGPoint) -> Double { min(1, distance(spot, middle) / 420) }
        for mark in marks where mark.bounds.intersects(visible) {
            let center = point(mark.bounds.midX, mark.bounds.midY)
            pop(center, at: 2.1 + ripple(center) * 1.1 + (mark.isName ? 0.12 : 0)) { mark.draw($0) }
        }
    }
}
