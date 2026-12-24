import SwiftUI

struct Drawing {
    /// What the base map says at each zoom. `from` is screen points per artwork unit.
    struct Detail {
        let from: CGFloat
        /// Station names: only the anchors, rail and transfers, or every stop.
        let stations: Stations
        /// Small dots for local and ordinary bus stops.
        let localStops: Bool
        let minorStreets: Bool
        let streetNames: Set<String>?  // nil names every drawn street
        let districts: Set<String>?    // nil names every neighbourhood
        let landmarks: Bool
        let touches: Bool

        enum Stations { case anchors, major, all }

        static let overview = Detail(
            from: 0, stations: .anchors, localStops: false, minorStreets: false,
            streetNames: ["Market St", "Geary Blvd"], districts: ["RICHMOND", "SUNSET", "MISSION", "SOMA"],
            landmarks: false, touches: false)
        static let rider = Detail(
            from: 0.9, stations: .major, localStops: false, minorStreets: false,
            streetNames: ["Market St", "Geary Blvd", "Divisadero St", "Van Ness Ave", "19th Ave"], districts: nil,
            landmarks: true, touches: true)
        static let close = Detail(
            from: 2.0, stations: .all, localStops: true, minorStreets: true,
            streetNames: nil, districts: nil, landmarks: true, touches: true)

        /// `previous` is the scale last shown. A level is left a little below where it
        /// is entered, so small zoom changes don't add and remove names.
        static func at(_ scale: CGFloat, previous: Detail? = nil) -> Detail {
            func reached(_ level: Detail) -> Bool {
                scale >= level.from * ((previous?.from ?? 0) >= level.from ? 0.88 : 1)
            }
            return reached(close) ? close : reached(rider) ? rider : overview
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
    }

    /// The map is drawn in two layers so names can fade while lines stay sharp.
    enum Part { case all, shapes, labels }

    static func base(
        _ context: inout GraphicsContext, tracks: [Track], places: [Place],
        location: CGPoint?, scale: CGFloat, dark: Bool, covered: [CGRect] = [],
        selected: String? = nil, quiet: Set<String> = [], part: Part = .all, detail: Detail? = nil
    ) {
        let ink = Ink(dark: dark)
        let unit = fontScale(scale)
        let visible = visibleRect(context)
        let detail = detail ?? Detail.at(scale)
        let fine = Detail.fineOpacity(scale)
        let focus = tracks.first { $0.line.id == selected }
        // Lines too far off to matter right now. A focused line overrides this.
        let hushed = focus == nil ? quiet : []
        let loud = tracks.filter { !hushed.contains($0.line.id) }
        if part != .labels {
            drawTerrain(&context, visible: visible, ink: ink)
            drawStreets(&context, fine: fine, ink: ink)
            var bridges = context
            if focus != nil { bridges.opacity = 0.4 }
            drawBridges(&bridges, ink: ink)
        }

        var terrain = Obstacles()
        var reserved = Obstacles()
        // Keep names and icons out from under the controls.
        covered.forEach { reserved.insert($0) }
        var captions: [Caption] = []

        let samples = tracks.map { sample($0.points, pitch: 8) }
        let shared = SharedCorridor.layout(on: tracks)
        // A shared section stays strong while any of its lines is near.
        func isQuiet(_ corridor: SharedCorridor) -> Bool { corridor.routeIDs.allSatisfy(hushed.contains) }
        func drawNetwork(_ layer: inout GraphicsContext) {
            if !hushed.isEmpty {
                var faint = layer
                faint.opacity *= 0.27
                faint.drawLayer { under in
                    let style = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    for corridor in shared.corridors where isQuiet(corridor) {
                        under.stroke(path(corridor.points), with: .color(dark ? rgb(0x9BAEB4) : rgb(0x596D76)), style: style)
                    }
                    for track in tracks where hushed.contains(track.line.id) {
                        for points in shared.branches[track.line.id] ?? [track.points] {
                            under.stroke(path(points), with: .color(routeColor(track.line, in: under, dark: dark)), style: style)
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
                for points in shared.branches[track.line.id] ?? [track.points] {
                    drawLine(path(points), color: routeColor(track.line, in: layer, dark: dark), in: layer, ink: ink)
                }
            }
        }
        if part == .labels {
            // The lines are in the other layer.
        } else if let focus {
            // Everything else is only a faint shape behind the focused line.
            var faded = context
            faded.opacity = 0.17
            faded.drawLayer { drawNetwork(&$0) }
            drawLine(path(focus.points), color: routeColor(focus.line, in: context, dark: dark), in: context, ink: ink)
        } else {
            drawNetwork(&context)
        }
        // Faded lines may pass under the focused line's names.
        (focus.map { [$0] } ?? tracks).forEach { reserveTrack($0.points, in: &terrain) }

        // One badge per line, at its clearest visible stretch.
        for (index, track) in tracks.enumerated() where focus == nil || track.line.id == focus?.line.id {
            let color = routeColor(track.line, in: context, dark: dark)
            // A focused line is whole again, so its badge may sit anywhere along it.
            let branches = focus != nil ? nil : shared.branches[track.line.id]?.flatMap { sample($0, pitch: 8) }
            var badges = routeCaptions(index: index, track: track, samples: samples, branchSamples: branches,
                                       color: color, unit: unit * (hushed.contains(track.line.id) ? 0.85 : 1), context: context)
            if hushed.contains(track.line.id) {
                // Placed after the nearby lines' badges and drawn faintly.
                for i in badges.indices {
                    badges[i].faded = true
                    badges[i].priority = 52
                }
            }
            captions += badges
        }

        var stations = stations(on: focus.map { [$0] } ?? loud).flatMap(separated)
        let buses = Set(tracks.filter { $0.line.mode == "bus" }.map(\.line.id))
        var named: Set<String> = []
        // A sight's own label, with its symbol, names the stop beside it.
        let sights = focus == nil && detail.landmarks ? Set(Schematic.landmarks.map(\.name)) : []
        for index in stations.indices {
            let station = stations[index]
            let major = station.isTerminal || station.isTransfer
            let onlyBus = station.members.allSatisfy { buses.contains($0.line) }
            let minor = station.isLocal || (onlyBus && !major)
            // A focused line shows all its own stops; names still wait for room.
            let presence = focus != nil || !minor ? 1 : fine
            guard presence > 0 || detail.localStops else { continue }
            var layer = context
            layer.opacity = part == .labels ? 0 : presence
            let footprint = drawStation(station, in: layer, ink: ink)
            guard part != .shapes, focus != nil || detail.localStops || !minor else { continue }
            reserved.insert(footprint.insetBy(dx: -0.7, dy: -0.7))
            let wanted: Bool
            switch detail.stations {
            case .anchors: wanted = focus != nil ? major : Detail.anchorNames.contains(station.name)
            case .major: wanted = focus != nil || !minor
            case .all: wanted = true
            }
            guard wanted, station.isNamed, !sights.contains(station.name) else { continue }
            let lines = Set(station.members.map(\.line))
            stations[index].label = shortName(station.name, on: lines.count == 1 ? lines.first : nil)
            if let caption = stationCaption(stations[index], footprint: footprint, unit: unit, ink: ink) {
                captions.append(caption)
                named.insert(station.name.lowercased())
            }
        }

        guard part != .shapes else { return }
        // A place is named once: a station's name stands in for the district or sight.
        if focus == nil {
            captions += geographicCaptions(named: named, detail: detail, unit: unit, ink: ink)
            // The wider bay is empty enough to name at any zoom.
            for landmark in (detail.landmarks ? Schematic.landmarks : []) + Schematic.regionalLandmarks {
                var symbol = CGSize.zero
                if let icon = landmark.icon {
                    // Symbols differ in width, so the name keeps its distance from the actual shape.
                    symbol = context.resolve(symbolText(icon, size: 10 * unit, color: ink.geographic))
                        .measure(in: CGSize(width: 100, height: 100))
                    symbol.height = 10 * unit
                    let area = CGRect(x: landmark.point.x - symbol.width / 2, y: landmark.point.y - symbol.height / 2,
                                      width: symbol.width, height: symbol.height)
                    guard !terrain.intersects(area), !reserved.intersects(area) else { continue }
                    drawSymbol(icon, at: landmark.point, size: 10 * unit, color: ink.geographic, in: context)
                    reserved.insert(area)
                }
                guard !named.contains(landmark.name.lowercased()) else { continue }
                captions.append(Caption(
                    text: captionText(landmark.name, size: 8.6 * unit, weight: .semibold, color: ink.geographic),
                    point: landmark.point, priority: 54, gap: (landmark.icon == nil ? 1 : 2.2) * unit,
                    alignments: landmark.icon == nil ? [.center, .south, .north] : [.south, .east, .west, .north],
                    anchorSize: symbol
                ))
            }
        }

        for place in places {
            let point = Schematic.project(lat: place.lat, lon: place.lon)
            guard point.x.isFinite, point.y.isFinite else { continue }
            if isProminent(place) {
                let head = offset(point, 0, -14 * unit)
                reserved.insert(circle(head, diameter: 27 * unit))
                captions.append(Caption(
                    text: captionText(place.name, size: 12.5 * unit, weight: .heavy, color: ink.onPlace),
                    point: head, priority: 2_000, gap: 2 * unit,
                    alignments: [.east, .west, .north, .south, .northEast, .northWest, .southEast, .southWest],
                    pill: ink.violet, margin: CGSize(width: 6 * unit, height: 2.5 * unit),
                    anchorSize: CGSize(width: 27 * unit, height: 27 * unit), required: true, forced: true
                ))
            } else {
                reserved.insert(circle(point, diameter: 18 * unit))
                captions.append(Caption(
                    text: captionText(place.name, size: 10.5 * unit, weight: .bold, color: ink.type),
                    point: point, priority: 130, gap: 11 * unit, alignments: Caption.Alignment.allCases,
                    pill: ink.land, margin: CGSize(width: 3.5 * unit, height: 1.4 * unit)
                ))
            }
        }

        if let location, location.x.isFinite, location.y.isFinite {
            reserved.insert(circle(location, diameter: 19 * unit))
        }

        let laid = layout(captions, in: context, visible: visible, terrain: terrain, reserved: reserved, unit: unit)
        // Decoration and street names only take the room the useful labels left.
        var leftover = laid.reserved
        if detail.touches, focus == nil {
            drawTouches(&leftover, terrain: terrain, unit: unit, in: context, ink: ink)
        }
        drawStreetNames(&leftover, terrain: terrain, visible: visible, detail: detail, unit: unit, in: context, ink: ink)
        for placement in laid.placements {
            var target = context
            if placement.faded { target.opacity = 0.42 }
            if let color = placement.pill {
                target.fill(rounded(placement.rect, radius: 3.6 * unit), with: .color(color))
            }
            target.draw(placement.text, at: placement.center)
        }
        // Home and Work are drawn last so nothing covers them.
        for place in places.sorted(by: { !isProminent($0) && isProminent($1) }) {
            drawPlace(place, in: context, unit: unit, ink: ink)
        }
        if let location, location.x.isFinite, location.y.isFinite {
            drawLocation(location, in: context, unit: unit, ink: ink)
        }
    }

    private static func isProminent(_ place: Place) -> Bool {
        place.icon == "house.fill" || place.icon == "briefcase.fill"
    }

    private static func drawLine(_ shape: Path, color: Color, in context: GraphicsContext, ink: Ink) {
        context.stroke(shape, with: .color(ink.land), style: StrokeStyle(lineWidth: 6.4, lineCap: .round, lineJoin: .round))
        context.stroke(shape, with: .color(color), style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round))
    }

    private static func drawTerrain(_ context: inout GraphicsContext, visible: CGRect, ink: Ink) {
        context.fill(Path(visible), with: .color(ink.water))
        for shore in [Schematic.coast, Schematic.marin, Schematic.eastBay] + Schematic.islands {
            let shape = path(shore, closed: true)
            context.fill(shape, with: .color(ink.land))
            context.stroke(shape, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        }
        surroundings(&context, dark: ink.dark)
        // Edges first, so that a park surveyed in sections reads as one.
        let parks = Schematic.parks.map { path($0.points, closed: true) }
        for park in parks {
            context.stroke(park, with: .color(ink.parkEdge), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        }
        for park in parks {
            context.fill(park, with: .color(ink.park))
            context.stroke(park, with: .color(ink.park), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        let lake = path(Schematic.lakeMerced, closed: true)
        context.fill(lake, with: .color(ink.water))
        context.stroke(lake, with: .color(ink.shore), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
        context.stroke(path(Schematic.countyLine), with: .color(ink.geographic.opacity(0.55)), style: StrokeStyle(
            lineWidth: 0.9, lineCap: .round, dash: [5, 4]
        ))
    }

    private static func drawStreets(_ context: inout GraphicsContext, fine: CGFloat, ink: Ink) {
        var major = Path()
        var minor = Path()
        for street in Schematic.streets {
            if street.major { major.addLines(street.points) } else { minor.addLines(street.points) }
        }
        context.stroke(minor, with: .color(ink.street.opacity(fine)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        context.stroke(major, with: .color(ink.street), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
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
    private static func drawStreetNames(
        _ reserved: inout Obstacles, terrain: Obstacles, visible: CGRect,
        detail: Detail, unit: CGFloat, in context: GraphicsContext, ink: Ink
    ) {
        for street in Schematic.streets.sorted(by: { $0.major && !$1.major }) {
            guard street.major || detail.minorStreets, detail.streetNames?.contains(street.name) != false else { continue }
            let text = context.resolve(captionText(street.name, size: 8 * unit, weight: .medium, color: ink.streetName))
            let size = text.measure(in: CGSize(width: 300, height: 40))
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
                    var turned = context
                    turned.translateBy(x: center.x, y: center.y)
                    turned.rotate(by: .radians(atan2(direction.dy, direction.dx)))
                    turned.draw(text, at: .zero)
                    break search
                }
            }
        }
    }

    /// One small, static nod to a few neighbourhoods.
    private static func drawTouches(
        _ reserved: inout Obstacles, terrain: Obstacles, unit: CGFloat,
        in context: GraphicsContext, ink: Ink
    ) {
        var soft = context
        soft.opacity *= 0.78
        func clear(_ center: CGPoint, _ width: CGFloat, _ height: CGFloat) -> Bool {
            let area = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
            guard !terrain.intersects(area), !reserved.intersects(area) else { return false }
            reserved.insert(area)
            return true
        }
        let symbols: [(String, CGFloat, CGFloat, UInt32)] = [
            ("cloud.fog.fill", 112, 458, 0x8A9EAA), // Sunset fog
            ("sun.max.fill", 363, 502, 0xD9A23B), // Dolores Park
        ]
        for (name, x, y, color) in symbols where clear(point(x, y), 12 * unit, 11 * unit) {
            drawSymbol(name, at: point(x, y), size: 10 * unit, color: rgb(color), in: soft)
        }
        // The Castro's rainbow flag.
        let flag = point(240, 452)
        if clear(flag, 17 * unit, 15 * unit) {
            let colors: [UInt32] = [0xD9685F, 0xE39B55, 0xE5C95C, 0x72A968, 0x5C8FC4, 0x8B73B5]
            let left = flag.x - 6 * unit, top = flag.y - 6 * unit
            for (index, color) in colors.enumerated() {
                soft.fill(Path(CGRect(x: left, y: top + CGFloat(index) * 1.5 * unit, width: 13 * unit, height: 1.6 * unit)),
                          with: .color(rgb(color)))
            }
            soft.stroke(path([point(left, top), point(left, top + 13.5 * unit)]), with: .color(ink.geographic),
                        style: StrokeStyle(lineWidth: 1.7 * unit, lineCap: .round))
        }
        // Three painted Victorians at Alamo Square.
        let houses = point(289.5, 283)
        if clear(houses, 25 * unit, 13 * unit) {
            for (index, color) in ([0xC98B84, 0x8FAE9C, 0xD3B171] as [UInt32]).enumerated() {
                let x = houses.x + (CGFloat(index) - 1) * 8 * unit, y = houses.y
                let house = Path { shape in
                    shape.addLines([point(x - 2.8 * unit, y + 5 * unit), point(x - 2.8 * unit, y - 1.5 * unit),
                                    point(x, y - 5.5 * unit), point(x + 2.8 * unit, y - 1.5 * unit),
                                    point(x + 2.8 * unit, y + 5 * unit)])
                    shape.closeSubpath()
                }
                soft.fill(house, with: .color(rgb(color)))
                soft.stroke(house, with: .color(rgb(color)), style: StrokeStyle(lineWidth: 1.2 * unit, lineJoin: .round))
            }
        }
        // Mural colours in the Mission.
        let mural = point(460, 418)
        if clear(mural, 22 * unit, 6 * unit) {
            for (index, color) in ([0xD9685F, 0xE5B04C, 0x4FA39A, 0x8B73B5] as [UInt32]).enumerated() {
                let x = mural.x + (CGFloat(index) - 1.5) * 5 * unit
                soft.stroke(path([point(x - 1.2 * unit, mural.y + 2 * unit), point(x + 1.2 * unit, mural.y - 2 * unit)]),
                            with: .color(rgb(color)), style: StrokeStyle(lineWidth: 3.2 * unit, lineCap: .round))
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

    private struct Ink {
        let dark: Bool

        var water: Color { dark ? rgb(0x142C37) : rgb(0xDEF0F3) }
        var land: Color { dark ? rgb(0x22292A) : rgb(0xFCFAF3) }
        var shore: Color { dark ? rgb(0x385153) : rgb(0xBFDADD) }
        var park: Color { dark ? rgb(0x293D34) : rgb(0xE7EEDC) }
        var parkEdge: Color { dark ? rgb(0x3A4A3C) : rgb(0xD8E5CE) }
        var street: Color { dark ? rgb(0x2E3636) : rgb(0xF0ECE1) }
        var streetName: Color { dark ? rgb(0x7F8983) : rgb(0x9C9A8C) }
        var geographic: Color { dark ? rgb(0xA4AF9F) : rgb(0x657665) }
        var maritime: Color { dark ? rgb(0x83ADB6) : rgb(0x557983) }
        var stop: Color { dark ? rgb(0xE7EDE7) : rgb(0xFFFEF9) }
        var rim: Color { rgb(0x202B2C) }
        var type: Color { dark ? rgb(0xF0F1E9) : rgb(0x22302E) }
        var minorType: Color { dark ? rgb(0xCAD0C6) : rgb(0x3C4A45) }
        var blue: Color { dark ? rgb(0x6DB9FF) : rgb(0x167BDE) }
        var violet: Color { dark ? rgb(0xC2A3FF) : rgb(0x6A3DBB) }
        var onPlace: Color { dark ? rgb(0x1E1B2E) : .white }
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
        /// Never dropped, even if it has to cover another name.
        var forced = false
        var faded = false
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
        let faded: Bool
    }

    private struct Station {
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
            // The F runs on the surface, apart from the stations below it.
            func joins(_ group: [(line: String, stop: MapStop)]) -> Bool {
                group.contains {
                    ($0.line == "F") == (member.line == "F") && distance($0.stop.point, member.stop.point) <= 26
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
                string, size: 10.5 * unit,
                weight: major ? .bold : .medium, color: major ? ink.type : ink.minorType
            )
        }
        return Caption(
            text: title(name),
            // Between close lines an intersection fits better on two rows.
            compact: name.contains(" & ") ? title(name.replacingOccurrences(of: " & ", with: " &\n")) : nil,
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

    /// One badge per route, on the stretch farthest from other routes (termini win ties).
    private static func routeCaptions(
        index: Int, track: Track, samples: [[Sample]], branchSamples: [Sample]?, color: Color,
        unit: CGFloat, context: GraphicsContext
    ) -> [Caption] {
        let own = branchSamples ?? samples[index]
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
        return [Caption(
            // After sights and districts: a badge has a whole line to choose from.
            text: text, point: ranked[0].point, priority: 53, gap: gap, alignments: ranked[0].alignments,
            pill: color, margin: margin, alternates: Array(ranked.dropFirst()), required: true
        )]
    }

    /// Neighbourhoods, parks and water share one quiet style.
    private static func geographicCaptions(named: Set<String>, detail: Detail, unit: CGFloat, ink: Ink) -> [Caption] {
        func district(_ name: String, at point: CGPoint, color: Color) -> Caption {
            let text = Text(verbatim: name.uppercased())
                .font(.system(size: 8.4 * unit, weight: .semibold).width(.condensed))
                .tracking(1.4 * unit)
                .foregroundColor(color)
            return Caption(text: text, point: point, priority: 57, gap: 1.5 * unit, alignments: [.center, .north, .south])
        }
        let labels = Schematic.neighborhoods.filter {
            !named.contains($0.name.lowercased()) && detail.districts?.contains($0.name) != false
        }
        return (labels + Schematic.regionalNames).map { district($0.name, at: $0.point, color: ink.geographic) }
            + [district("San Francisco Bay", at: CGPoint(x: 540, y: 50), color: ink.maritime)]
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

    private static func drawPlace(_ place: Place, in context: GraphicsContext, unit: CGFloat, ink: Ink) {
        let point = Schematic.project(lat: place.lat, lon: place.lon)
        guard point.x.isFinite, point.y.isFinite else { return }
        if isProminent(place) {
            let head = offset(point, 0, -14 * unit)
            let tail = Path { shape in
                shape.addLines([offset(head, -8 * unit, 8 * unit), point, offset(head, 8 * unit, 8 * unit)])
                shape.closeSubpath()
            }
            let badge = Path(ellipseIn: circle(head, diameter: 25 * unit))
            context.stroke(tail, with: .color(ink.stop), style: StrokeStyle(lineWidth: 4 * unit, lineJoin: .round))
            context.stroke(badge, with: .color(ink.stop), lineWidth: 5 * unit)
            context.fill(tail, with: .color(ink.violet))
            context.fill(badge, with: .color(ink.violet))
            drawSymbol(place.icon, at: head, size: 12.5 * unit, color: ink.onPlace, in: context)
            return
        }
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
            var text = context.resolve(caption.text)
            var measured = text.measure(in: CGSize(width: 300, height: 40))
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
                        placements.append(Placement(text: text, rect: rect, center: center, pill: caption.pill, faded: caption.faded))
                        return true
                    }
                }
                return false
            }

            var fitted = place(avoidingTracks: true)
            if !fitted, let compact = caption.compact {
                text = context.resolve(compact)
                measured = text.measure(in: CGSize(width: 300, height: 40))
                size = CGSize(width: ceil(measured.width), height: ceil(measured.height))
                fitted = place(avoidingTracks: true)
            }
            if !fitted, caption.required,
               !place(avoidingTracks: false), caption.forced, visible.contains(caption.point) {
                let center = labelCenter(caption, at: spots[0], size: size, alignment: caption.alignments[0])
                let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                  width: size.width, height: size.height)
                placements.append(Placement(text: text, rect: rect, center: center, pill: caption.pill, faded: false))
            }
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
