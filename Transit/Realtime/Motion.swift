import Foundation

struct Motion {
    private static let freshness: TimeInterval = 120
    private static let futureTolerance: TimeInterval = 15
    private static let predictionHorizon: TimeInterval = 24

    private struct Region {
        let lat: Double
        let lon: Double
        let eastScale: Double

        func point(lat: Double, lon: Double) -> CGPoint {
            CGPoint(x: (lon - self.lon) * eastScale, y: (lat - self.lat) * 111_195)
        }

        func shape(_ coordinates: [[Double]]) -> [CGPoint] {
            coordinates.compactMap {
                guard $0.count == 2, abs($0[0]) <= 90, abs($0[1]) <= 180 else { return nil }
                return point(lat: $0[0], lon: $0[1])
            }
        }
    }

    private struct Direction {
        let path: MotionPath
        let alignment: MotionAlignment
        let name: String
        let destination: String
    }

    private struct Route {
        let line: Line
        let artwork: MotionPath
        let region: Region
        let directions: [Direction]
        let reverseDestination: String

        var speedLimit: Double {
            line.mode == "bart" || line.mode == "train" ? 52 : 30
        }

        init?(_ track: Track) {
            guard let artwork = MotionPath(track.points) else { return nil }
            let patterns = track.line.patterns
            let origin = patterns.first?.shape.first ?? []
            let lat = origin.count == 2 && abs(origin[0]) <= 90 ? origin[0] : 0
            let lon = origin.count == 2 && abs(origin[1]) <= 180 ? origin[1] : 0
            let region = Region(lat: lat, lon: lon, eastScale: 111_195 * cos(lat * .pi / 180))
            let mapStops = track.stops.compactMap { stop -> (String, Double)? in
                let name = Motion.anchorName(stop.name)
                guard !name.isEmpty, let projection = artwork.project(stop.point, tolerance: 48) else { return nil }
                return (name, projection.distance)
            }
            var directions: [Direction] = []
            if let primary = patterns.first, let path = MotionPath(region.shape(primary.shape)) {
                let stops = Motion.anchors(for: patterns, path: path, region: region, mapStops: mapStops)
                let alignment = Motion.alignment(path: path, startArtwork: 0, endArtwork: artwork.length, stops: stops)
                directions.append(Direction(path: path, alignment: alignment, name: Motion.stopName(primary.destination),
                                            destination: primary.destination))
                for pattern in patterns.dropFirst() {
                    guard let other = MotionPath(region.shape(pattern.shape)),
                          let endpoints = Motion.endpoints(for: other, relativeTo: path, alignment: alignment)
                    else { continue }
                    let stops = Motion.anchors(for: [pattern, primary], path: other, region: region, mapStops: mapStops)
                    directions.append(Direction(
                        path: other,
                        alignment: Motion.alignment(path: other, startArtwork: endpoints.0, endArtwork: endpoints.1, stops: stops),
                        name: Motion.stopName(pattern.destination), destination: pattern.destination
                    ))
                }
                if !directions.contains(where: { !$0.alignment.forward }),
                   let reverse = MotionPath(region.shape(primary.shape).reversed()) {
                    let destination = primary.stops.first?.name ?? ""
                    let reversed = alignment.anchors.reversed().map {
                        MotionAlignment.Anchor(meters: path.length - $0.meters, artwork: $0.artwork)
                    }
                    if let start = reversed.first, let end = reversed.last {
                        directions.append(Direction(
                            path: reverse, alignment: MotionAlignment(start: start, end: end, stops: reversed),
                            name: Motion.stopName(destination), destination: destination
                        ))
                    }
                }
            }
            self.line = track.line
            self.artwork = artwork
            self.region = region
            self.directions = directions
            reverseDestination = directions.first { !$0.alignment.forward }?.destination
                ?? patterns.dropFirst().first?.destination ?? patterns.first?.stops.first?.name ?? ""
        }
    }

    private struct Fix {
        let route: Int
        let direction: Int
        let timestamp: Date
        let received: Date
        let meters: Double
        let speed: Double
        var offset = 0.0
        let destination: String

        func artwork(at date: Date, using alignment: MotionAlignment) -> Double {
            let age = min(Motion.predictionHorizon, max(0, date.timeIntervalSince(timestamp)))
            // Bring dead reckoning gently to a halt after the last fix.
            let travel = speed * age * (1 - age / (2 * Motion.predictionHorizon))
            let t = min(1, max(0, date.timeIntervalSince(received) / 2.5))
            let correction = offset * (1 - t * t * (3 - 2 * t))
            return alignment.artwork(at: meters + travel) + correction
        }
    }

    private struct DemoVehicle {
        let id: String
        let route: Int
        let phase: Double
        let secondsPerLeg: Double
    }

    private let routes: [Route]
    private let routeByLine: [String: Int]
    private let demoVehicles: [DemoVehicle]
    private var fixes: [String: Fix] = [:]
    private var orderedIDs: [String] = []

    init(tracks: [Track]) {
        let routes = tracks.compactMap(Route.init)
        var routeByLine: [String: Int] = [:]
        for (index, route) in routes.enumerated() {
            let id = route.line.id.uppercased()
            if routeByLine[id] == nil { routeByLine[id] = index }
        }
        for (index, route) in routes.enumerated() where route.line.mode == "bus" {
            let id = route.line.id.uppercased()
            let local = id.hasSuffix("R") ? String(id.dropLast()) : id
            guard !local.isEmpty, local.allSatisfy(\.isNumber) else { continue }
            let counterpart = id == local ? local + "R" : local
            if routeByLine[counterpart] == nil { routeByLine[counterpart] = index }
        }
        var demoVehicles: [DemoVehicle] = []
        for (index, route) in routes.enumerated() {
            let count = max(3, Int(min(6, (1.5 + route.artwork.length / 150).rounded())))
            let seed = route.line.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
            let speed = 15 + Double(seed % 11)
            let secondsPerLeg = max(28, route.artwork.length / speed)
            for slot in 0..<count {
                let jitter = Double((seed + slot * 47) % 13) / 50
                let fraction = (Double(slot) + 0.38 + jitter) / Double(count)
                let phase = (slot + seed).isMultiple(of: 2) ? fraction : 2 - fraction
                demoVehicles.append(DemoVehicle(id: "demo:\(route.line.id):\(slot)", route: index,
                                                phase: phase, secondsPerLeg: secondsPerLeg))
            }
        }
        self.routes = routes
        self.routeByLine = routeByLine
        self.demoVehicles = demoVehicles
    }

    mutating func update(_ observations: [VehicleObservation], at date: Date) {
        fixes = fixes.filter { date.timeIntervalSince($0.value.timestamp) <= Self.freshness }
        for observation in observations {
            let line = observation.line.uppercased()
            guard let routeIndex = routeByLine[line], !observation.id.isEmpty,
                  abs(observation.lat) <= 90, abs(observation.lon) <= 180
            else { continue }
            let age = date.timeIntervalSince(observation.timestamp)
            guard (-Self.futureTolerance...Self.freshness).contains(age) else { continue }

            let id = "\(line):\(observation.id)"
            let old = fixes[id]
            if let old, old.timestamp >= observation.timestamp { continue }
            let route = routes[routeIndex]
            guard let match = Self.match(observation, route: route, previous: old) else { continue }
            let direction = route.directions[match.direction]
            var speed = 0.0
            if let old {
                let interval = observation.timestamp.timeIntervalSince(old.timestamp)
                if interval <= 80, interval >= 2, old.direction == match.direction {
                    let delta = match.meters - old.meters
                    if delta > 4, delta <= (route.speedLimit * interval + 25) {
                        speed = min(route.speedLimit, delta / interval * 0.7 + old.speed * 0.3)
                    }
                }
            }
            var fix = Fix(route: routeIndex, direction: match.direction, timestamp: observation.timestamp,
                          received: date, meters: match.meters, speed: speed,
                          destination: observation.destination.isEmpty ? direction.destination : observation.destination)
            if let old {
                let before = old.artwork(at: date, using: route.directions[old.direction].alignment)
                let after = fix.artwork(at: date, using: direction.alignment)
                // Reconcile small corrections on the path. Large jumps usually
                // mean a skipped fix or a change of trip, so don't animate them.
                if abs(before - after) < 12 + route.artwork.length * 0.16 {
                    fix.offset = before - after
                }
            }
            fixes[id] = fix
        }
        orderedIDs = fixes.keys.sorted()
    }

    func markers(at date: Date, demo: Bool) -> [Marker] {
        if demo {
            return demoVehicles.map { vehicle in
                let route = routes[vehicle.route]
                let period = 2 * vehicle.secondsPerLeg
                let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                var phase = (time / vehicle.secondsPerLeg + vehicle.phase).truncatingRemainder(dividingBy: 2)
                if phase < 0 { phase += 2 }
                let forward = phase < 1
                let fraction = forward ? phase : 2 - phase
                let destination = forward ? route.line.patterns.first?.destination ?? "" : route.reverseDestination
                return Self.marker(vehicle.id, on: route, at: fraction * route.artwork.length,
                                   forward: forward, destination: destination)
            }
        }
        return orderedIDs.compactMap { id in
            guard let fix = fixes[id],
                  (-Self.futureTolerance...Self.freshness).contains(date.timeIntervalSince(fix.timestamp))
            else { return nil }
            let route = routes[fix.route]
            let alignment = route.directions[fix.direction].alignment
            return Self.marker(id, on: route, at: fix.artwork(at: date, using: alignment),
                               forward: alignment.forward, destination: fix.destination)
        }
    }

    private static func marker(_ id: String, on route: Route, at distance: Double,
                               forward: Bool, destination: String) -> Marker {
        let (point, angle) = route.artwork.pose(at: distance, forward: forward)
        return Marker(id: id, line: route.line, point: point, angle: angle, destination: destination)
    }

    private static func match(_ observation: VehicleObservation, route: Route, previous: Fix?) -> (direction: Int, meters: Double)? {
        let point = route.region.point(lat: observation.lat, lon: observation.lon)
        let heading = observation.bearing.flatMap { degrees -> CGPoint? in
            guard degrees.isFinite, (0...360).contains(degrees) else { return nil }
            let radians = degrees * .pi / 180
            return CGPoint(x: sin(radians), y: cos(radians))
        }
        let destination = stopName(observation.destination)
        let namedDirections = route.directions.map { nameMatches($0.name, destination) }
        let hasName = namedDirections.contains(true)
        let elapsed = previous.map { observation.timestamp.timeIntervalSince($0.timestamp) } ?? .infinity
        var best: (direction: Int, meters: Double, score: Double)?
        for (index, direction) in route.directions.enumerated() {
            let range = direction.alignment.range
            // Permit a little terminal GPS noise, but exclude portions that
            // are outside the illustrated route.
            let visible = (range.lowerBound - 60)...(range.upperBound + 60)
            let sameDirection = previous?.direction == index
            let close = elapsed < 80 ? previous : nil
            guard let projection = direction.path.project(
                point, heading: heading, near: sameDirection ? close?.meters : nil,
                reach: 70 + elapsed * route.speedLimit, within: visible,
                tolerance: route.line.mode == "bart" || route.line.mode == "train" ? 350 : 175
            ) else { continue }
            var score = projection.score
            if hasName, !namedDirections[index] { score += 37 }
            if close != nil, !sameDirection { score += 26 }
            if score < (best?.score ?? .infinity) {
                best = (index, projection.distance, score)
            }
        }
        return best.map { ($0.direction, $0.meters) }
    }

    private static func endpoints(for path: MotionPath, relativeTo primary: MotionPath,
                                  alignment: MotionAlignment) -> (Double, Double)? {
        let start = primary.project(path.first, tolerance: 600)
        let end = primary.project(path.last, tolerance: 600)
        if let start, let end, abs(start.distance - end.distance) > 10 {
            let startArtwork = alignment.artwork(at: start.distance)
            let endArtwork = alignment.artwork(at: end.distance)
            if abs(startArtwork - endArtwork) > 0.5 { return (startArtwork, endArtwork) }
        }
        // Some opposite directions have different terminal loops. Fall back
        // to reversed full length only for a similarly sized path.
        guard (0.65...1.45).contains(path.length / primary.length) else { return nil }
        return (alignment.anchors[alignment.anchors.count - 1].artwork, alignment.anchors[0].artwork)
    }

    private static func anchors(for patterns: [Pattern], path: MotionPath, region: Region,
                                mapStops: [(String, Double)]) -> [MotionAlignment.Anchor] {
        let stopLists = patterns.map { $0.stops.map { (anchorName($0.name), $0) } }
        return mapStops.compactMap { name, artwork in
            for namedStops in stopLists {
                var matches = namedStops.filter { $0.0 == name }
                if matches.isEmpty { matches = namedStops.filter { nameMatches($0.0, name) } }
                if matches.count == 1, let stop = matches.first?.1,
                   let projection = path.project(region.point(lat: stop.lat, lon: stop.lon), tolerance: 225) {
                    return MotionAlignment.Anchor(meters: projection.distance, artwork: artwork)
                }
            }
            return nil
        }
    }

    private static func alignment(path: MotionPath, startArtwork: Double, endArtwork: Double,
                                  stops: [MotionAlignment.Anchor]) -> MotionAlignment {
        // A stop drawn at the very end can also identify the edge of a map
        // that illustrates only part of a route.
        let startStop = stops.min {
            abs($0.artwork - startArtwork) < abs($1.artwork - startArtwork)
        }.flatMap { abs($0.artwork - startArtwork) < 2 ? $0.meters : nil }
        let endStop = stops.min {
            abs($0.artwork - endArtwork) < abs($1.artwork - endArtwork)
        }.flatMap { abs($0.artwork - endArtwork) < 2 ? $0.meters : nil }
        let start = startStop ?? 0, end = endStop ?? path.length
        let valid = end - start > 10
        return MotionAlignment(
            start: .init(meters: valid ? start : 0, artwork: startArtwork),
            end: .init(meters: valid ? end : path.length, artwork: endArtwork), stops: stops
        )
    }

    private static func stopName(_ name: String) -> String {
        let abbreviations = ["street": "st", "avenue": "ave", "boulevard": "blvd", "road": "rd"]
        let words = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
            .split { !$0.isLetter && !$0.isNumber }
        return words.map { abbreviations[String($0)] ?? String($0) }.joined(separator: " ")
    }

    private static func anchorName(_ name: String) -> String {
        let normalized = stopName(name)
        let parts = normalized.components(separatedBy: " and ")
        guard parts.count == 2 else { return normalized }
        let streetTypes = ["st", "ave", "blvd", "rd"]
        return parts.map { part in
            let words = part.split(separator: " ")
            if words.count > 1, let last = words.last, streetTypes.contains(String(last)) {
                return words.dropLast().joined(separator: " ")
            }
            return part
        }.sorted().joined(separator: " and ")
    }

    private static func nameMatches(_ first: String, _ second: String) -> Bool {
        guard !first.isEmpty, !second.isEmpty else { return false }
        if first == second { return true }
        let shorter = first.count < second.count ? first : second
        let longer = first.count < second.count ? second : first
        return shorter.count >= 4 && " \(longer) ".contains(" \(shorter) ")
    }
}
