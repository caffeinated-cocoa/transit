import Foundation

struct Motion {
    private static let freshness: TimeInterval = 120
    private static let futureTolerance: TimeInterval = 15
    private static let coastHorizon: TimeInterval = 45
    private static let predictionHorizon: TimeInterval = 75
    /// Station times stay useful longer than a single position does.
    private static let trainFreshness: TimeInterval = 420
    private static let trainSpeed = 15.0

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

    private struct PathStop {
        let stop: Stop
        let meters: Double

        func arrival(in predictions: [String: Date]) -> Date? {
            if let id = Int(stop.id), (0..<10_000).contains(id),
               let arrival = predictions[String(id + 10_000)] {
                return arrival
            }
            return predictions[stop.id]
        }
    }

    private struct Direction {
        let pattern: Int
        let path: MotionPath
        let alignment: MotionAlignment
        let stops: [PathStop]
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
                guard let projection = artwork.project(stop.point, tolerance: 48) else { return nil }
                return (stop.name, projection.distance)
            }
            var directions: [Direction] = []
            if let primary = patterns.first, let path = MotionPath(region.shape(primary.shape)) {
                let primaryStops = Motion.pathStops(primary.stops, on: path, region: region)
                let stops = Motion.anchors(for: primaryStops, borrowing: Array(patterns.dropFirst()),
                                           path: path, region: region, mapStops: mapStops)
                let alignment = Motion.alignment(path: path, startArtwork: 0, endArtwork: artwork.length, stops: stops)
                directions.append(Direction(pattern: 0, path: path, alignment: alignment, stops: primaryStops,
                                             name: Motion.stopName(primary.destination),
                                             destination: primary.destination))
                for (index, pattern) in patterns.enumerated().dropFirst() {
                    guard let other = MotionPath(region.shape(pattern.shape)) else { continue }
                    let endpoints: (Double, Double)?
                    if index == 1, track.line.mode != "bart", track.line.mode != "train" {
                        // The reciprocal Muni patterns use the same schematic
                        // terminals even when their streets or loops differ.
                        endpoints = (artwork.length, 0)
                    } else {
                        endpoints = Motion.endpoints(for: other, relativeTo: path, alignment: alignment)
                    }
                    guard let endpoints else { continue }
                    let pathStops = Motion.pathStops(pattern.stops, on: other, region: region)
                    let stops = Motion.anchors(for: pathStops, borrowing: [primary], path: other,
                                               region: region, mapStops: mapStops)
                    directions.append(Direction(
                        pattern: index, path: other,
                        alignment: Motion.alignment(path: other, startArtwork: endpoints.0, endArtwork: endpoints.1, stops: stops),
                        stops: pathStops,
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
                            pattern: 1, path: reverse, alignment: MotionAlignment(start: start, end: end, stops: reversed),
                            stops: [],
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
        let horizon: TimeInterval
        let limit: Double
        var offset = 0.0
        var correctionDuration: TimeInterval = 2.5
        let destination: String
        let predictions: [String: Date]

        func position(at date: Date) -> Double {
            let age = min(horizon, max(0, date.timeIntervalSince(timestamp)))
            let brake = min(12, horizon)
            let brakingTime = max(0, age - (horizon - brake))
            let travel = speed * (age - brakingTime * brakingTime / (2 * brake))
            let t = min(1, max(0, date.timeIntervalSince(received) / correctionDuration))
            let correction = offset * (1 - t * t * (3 - 2 * t))
            let estimate = min(limit, meters + travel)
            // A newly reported stop may already be behind the displayed
            // position. Reconcile it without carrying the marker farther on.
            return min(limit + max(0, offset), estimate + correction)
        }
    }

    private struct DemoVehicle {
        let id: String
        let route: Int
        let phase: Double
        let secondsPerLeg: Double
    }

    private struct Train {
        let run: TrainRun
        let route: Int
        let direction: Int
        let received: Date
        /// Blends a revised estimate in instead of jumping to it.
        var offset = 0.0
    }

    private let routes: [Route]
    private let routeByLine: [String: Int]
    private let demoVehicles: [DemoVehicle]
    private var fixes: [String: Fix] = [:]
    private var orderedIDs: [String] = []
    private var trains: [Train] = []
    var retainedTrainCountForTesting: Int { trains.count }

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
            let prior = old.flatMap { $0.direction == match.direction ? $0 : nil }
            let motion = Self.forecast(observation, meters: match.meters,
                                       direction: direction, previous: prior, speedLimit: route.speedLimit)
            var fix = Fix(route: routeIndex, direction: match.direction, timestamp: observation.timestamp,
                          received: date, meters: match.meters, speed: motion.speed,
                          horizon: motion.horizon, limit: motion.limit,
                          destination: observation.destination.isEmpty ? direction.destination : observation.destination,
                          predictions: observation.predictions)
            if let prior {
                let before = prior.position(at: date)
                let correction = before - fix.position(at: date)
                if abs(correction) <= 420 {
                    fix.offset = correction
                    // Smoothstep's peak rate is 1.5 times its average rate.
                    fix.correctionDuration = max(2.5, 1.5 * abs(correction) / 12)
                }
            }
            fixes[id] = fix
        }
        orderedIDs = fixes.keys.sorted()
    }

    /// Replaces every train on one service, "BART" or "CT".
    mutating func update(_ runs: [TrainRun], line: String, at date: Date) {
        let mode = line == "BART" ? "bart" : "train"
        guard let route = routes.firstIndex(where: { $0.line.mode == mode }) else { return }
        let old = Dictionary(trains.map { ("\($0.run.line):\($0.run.id)", $0) },
                             uniquingKeysWith: { first, _ in first })
        let current = Set(runs.map(\.id))
        let existing = trains
        trains = existing.filter { train in
            guard train.run.line == line else { return false }
            if current.contains(train.run.id) { return false }
            // Feeds can drop a train just after its last listed station. Keep
            // only a still-visible completed run long enough to finish the map.
            let completed = train.run.calls.allSatisfy { $0.departure <= date }
            return completed && position(of: train, at: date) != nil
        }
        for run in runs {
            guard let direction = routes[route].directions.firstIndex(where: { $0.pattern == run.directionIndex }) else { continue }
            var train = Train(run: run, route: route, direction: direction, received: date)
            if let before = old["\(line):\(run.id)"], before.direction == direction,
               let shown = position(of: before, at: date), let estimate = position(of: train, at: date),
               abs(shown - estimate) < 1_500 {
                train.offset = shown - estimate
            }
            trains.append(train)
        }
        trains.sort { $0.run.id < $1.run.id }
    }

    /// Meters along the train's direction, or nil while it is off the map.
    private func position(of train: Train, at date: Date) -> Double? {
        guard date.timeIntervalSince(train.received) <= Self.trainFreshness else { return nil }
        let stops = routes[train.route].directions[train.direction].stops
        guard let origin = stops.first?.meters, let end = stops.last?.meters else { return nil }
        let calls = train.run.calls.map { call in
            (call: call, meters: stops.first { $0.stop.station == call.station }?.meters)
        }
        let meters: Double
        let next = calls.firstIndex { $0.call.departure > date }
        let previous = next.map { $0 > 0 ? calls[$0 - 1] : nil } ?? calls.last
        if let next, let target = calls[next].meters {
            let wait = calls[next].call.arrival.timeIntervalSince(date)
            if wait <= 0 {
                meters = target
            } else if let previous, let from = previous.meters {
                let total = calls[next].call.arrival.timeIntervalSince(previous.call.departure)
                let t = max(0, min(1, 1 - wait / max(1, total)))
                // Pull away and arrive gently without exaggerating it.
                meters = from + (target - from) * (t + t * t * (3 - 2 * t)) / 2
            } else {
                // The station before this one is not in the feed. Work back
                // from the arrival, never behind the station it came from.
                let floor = stops.last { $0.meters < target - 1 }?.meters
                guard let floor else { return wait <= 120 && previous == nil || wait <= 15 ? origin : nil }
                let estimate = target - wait * Self.trainSpeed
                guard estimate > floor - 60 * Self.trainSpeed else { return nil }
                meters = max(floor, estimate)
            }
        } else if let previous, let from = previous.meters {
            // Heading past the edge of the map.
            meters = from + date.timeIntervalSince(previous.call.departure) * Self.trainSpeed
            guard meters <= end + 15 * Self.trainSpeed else { return nil }
        } else {
            return nil
        }
        let t = max(0, min(1, date.timeIntervalSince(train.received) / 8))
        return min(end, max(origin, meters + train.offset * (1 - t * t * (3 - 2 * t))))
    }

    /// The rider's nearest stop on each route, by direction.
    struct Focus {
        fileprivate struct Pass {
            let stop: Stop
            let meters: Double
        }
        fileprivate let passes: [(forward: Pass?, backward: Pass?)]
        /// Lines within walking distance. Empty when there are none.
        let near: Set<String>
    }

    /// Only routes with a stop within about a 15-minute walk have a next vehicle.
    /// Lines in `keeping` stay near a little longer, so they don't flicker at the edge.
    func focus(lat: Double, lon: Double, keeping: Set<String> = []) -> Focus {
        let passes = routes.map { route -> (forward: Focus.Pass?, backward: Focus.Pass?) in
            let reach: Double = keeping.contains(route.line.id) ? 1_400 : 1_200
            let point = route.region.point(lat: lat, lon: lon)
            func pass(forward: Bool) -> Focus.Pass? {
                guard let direction = route.directions.first(where: { $0.alignment.forward == forward }) else { return nil }
                let distances = direction.stops.map { stop -> Double in
                    let place = route.region.point(lat: stop.stop.lat, lon: stop.stop.lon)
                    return hypot(point.x - place.x, point.y - place.y)
                }
                guard let index = distances.indices.min(by: { distances[$0] < distances[$1] }),
                      distances[index] <= reach else { return nil }
                return Focus.Pass(stop: direction.stops[index].stop, meters: direction.stops[index].meters)
            }
            return (pass(forward: true), pass(forward: false))
        }
        let near = zip(routes, passes).filter { $1.forward != nil || $1.backward != nil }.map(\.0.line.id)
        return Focus(passes: passes, near: Set(near))
    }

    /// With a line selected, every vehicle on it. Otherwise only the next one to
    /// reach the rider each way on lines within walking distance. Without a rider near
    /// any line, every vehicle is `.other`.
    func markers(at date: Date, demo: Bool, focus: Focus? = nil, selected: String? = nil) -> [Marker] {
        let placed = placements(at: date, demo: demo).filter { selected == nil || $0.marker.line.id == selected }
        var next: [String: (index: Int, gap: Double)] = [:]
        var arrivals: [Int: Marker.Arrival] = [:]
        for (index, vehicle) in placed.enumerated() {
            guard let pass = focus.flatMap({ vehicle.forward ? $0.passes[vehicle.route].forward : $0.passes[vehicle.route].backward }),
                  let meters = vehicle.meters, pass.meters - meters >= -1 else { continue }
            let gap = pass.meters - meters
            let line = vehicle.marker.line
            if let time = vehicle.schedule.arrival(at: pass.stop, after: date) {
                arrivals[index] = .init(minutes: Int(time.timeIntervalSince(date) / 60), estimated: false)
            } else {
                // Typical speeds including stops, in meters per second.
                let pace: Double = ["bus": 3.5, "metro": 6, "bart": 14, "train": 14][line.mode] ?? 3
                arrivals[index] = .init(minutes: Int(gap / pace / 60), estimated: true)
            }
            // Metro lines boarding at the same platform compete for one place.
            let shared = selected == nil && ["J", "K", "L", "M", "N"].contains(line.id)
            let key = "\(shared ? "stop:" + pass.stop.id : "route:\(vehicle.route)"):\(vehicle.forward)"
            if gap < next[key]?.gap ?? .infinity { next[key] = (index, gap) }
        }
        let chosen = Set(next.values.map(\.index))
        return placed.enumerated().compactMap { index, vehicle in
            if selected == nil, !chosen.contains(index), focus?.near.isEmpty == false { return nil }
            var marker = vehicle.marker
            marker.role = chosen.contains(index) ? .next : selected == nil ? .other : .normal
            marker.arrival = arrivals[index]
            return marker
        }
    }

    private enum Schedule {
        case predictions([String: Date]), run(TrainRun), none

        func arrival(at stop: Stop, after date: Date) -> Date? {
            switch self {
            case .predictions(let times):
                PathStop(stop: stop, meters: 0).arrival(in: times).flatMap { $0 > date ? $0 : nil }
            case .run(let run):
                run.calls.first { $0.station == stop.station && $0.departure > date }.map { max(date, $0.arrival) }
            case .none: nil
            }
        }
    }

    private struct Placed {
        let marker: Marker
        let route: Int
        let forward: Bool
        /// Along the direction's real path.
        let meters: Double?
        let schedule: Schedule
    }

    private func placements(at date: Date, demo: Bool) -> [Placed] {
        func place(_ id: String, route: Int, distance: Double, forward: Bool, destination: String,
                   meters: Double?, schedule: Schedule = .none) -> Placed {
            Placed(marker: Self.marker(id, on: routes[route], at: distance, forward: forward, destination: destination),
                   route: route, forward: forward, meters: meters, schedule: schedule)
        }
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
                let distance = fraction * route.artwork.length
                let alignment = route.directions.first { $0.alignment.forward == forward }?.alignment
                return place(vehicle.id, route: vehicle.route, distance: distance,
                             forward: forward, destination: destination,
                             meters: alignment?.meters(atArtwork: distance))
            }
        }
        let running = trains.compactMap { train -> Placed? in
            guard let meters = position(of: train, at: date) else { return nil }
            let direction = routes[train.route].directions[train.direction]
            return place("\(train.run.line):\(train.run.id)", route: train.route,
                          distance: direction.alignment.artwork(at: meters), forward: direction.alignment.forward,
                          destination: train.run.destination.isEmpty ? direction.destination : train.run.destination,
                          meters: meters, schedule: .run(train.run))
        }
        return running + orderedIDs.compactMap { id in
            guard let fix = fixes[id],
                  (-Self.futureTolerance...Self.freshness).contains(date.timeIntervalSince(fix.timestamp))
            else { return nil }
            let alignment = routes[fix.route].directions[fix.direction].alignment
            return place(id, route: fix.route, distance: alignment.artwork(at: fix.position(at: date)),
                         forward: alignment.forward, destination: fix.destination,
                         meters: fix.position(at: date), schedule: .predictions(fix.predictions))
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
        // The feed's direction settles what GPS and compass noise cannot.
        let reported = observation.directionIndex.flatMap { pattern in
            route.directions.firstIndex { $0.pattern == pattern }
        }
        var best: (direction: Int, meters: Double, score: Double)?
        for (index, direction) in route.directions.enumerated() where reported == nil || reported == index {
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

    /// Projects stops in travel order, so loops and out-and-back streets keep
    /// each stop on the correct pass.
    private static func pathStops(_ stops: [Stop], on path: MotionPath, region: Region) -> [PathStop] {
        var result: [PathStop] = []
        var previous: (point: CGPoint, meters: Double)?
        for stop in stops {
            let point = region.point(lat: stop.lat, lon: stop.lon)
            let expected = previous.map { $0.meters + hypot(point.x - $0.point.x, point.y - $0.point.y) }
            let lower = min(path.length, previous?.meters ?? 0)
            guard let projection = path.project(point, near: expected, reach: 250,
                                                within: lower...path.length, tolerance: 225) else { continue }
            result.append(PathStop(stop: stop, meters: projection.distance))
            previous = (point, projection.distance)
        }
        return result
    }

    private static func anchors(for stops: [PathStop], borrowing patterns: [Pattern], path: MotionPath, region: Region,
                                mapStops: [(String, Double)]) -> [MotionAlignment.Anchor] {
        let own = stops.map { (anchorName($0.stop.name), $0.meters) }
        let borrowed = patterns.map { pattern in
            pattern.stops.compactMap { stop -> (String, Double)? in
                path.project(region.point(lat: stop.lat, lon: stop.lon), tolerance: 225)
                    .map { (anchorName(stop.name), $0.distance) }
            }
        }
        return mapStops.compactMap { label, artwork in
            let name = anchorName(label)
            for candidates in [own] + borrowed {
                var matches = candidates.filter { $0.0 == name }
                if matches.isEmpty { matches = candidates.filter { nameMatches($0.0, name) } }
                if matches.count == 1 { return MotionAlignment.Anchor(meters: matches[0].1, artwork: artwork) }
            }
            return nil
        }
    }

    /// Estimates travel from upcoming stop times, or from recent progress when
    /// there are none. `limit` keeps a vehicle from passing the stop it is due at.
    private static func forecast(_ observation: VehicleObservation, meters: Double, direction: Direction,
                                 previous: Fix?, speedLimit: Double) -> (speed: Double, horizon: TimeInterval, limit: Double) {
        let end = max(meters, direction.alignment.range.upperBound)
        let ahead = direction.stops.filter { $0.meters > meters + 20 && $0.meters <= end + 1 }
        let due = ahead.compactMap { stop -> (meters: Double, seconds: Double)? in
            guard let arrival = stop.arrival(in: observation.predictions) else { return nil }
            let seconds = arrival.timeIntervalSince(observation.timestamp)
            return seconds > 5 ? (stop.meters, seconds) : nil
        }
        if let target = due.first(where: { $0.seconds >= predictionHorizon }) ?? due.last {
            let horizon = min(predictionHorizon, target.seconds)
            // position(at:) brakes at the end of the horizon; allow for it when
            // the vehicle should reach the stop by then.
            let braking = target.seconds <= predictionHorizon ? min(12, horizon) / 2 : 0
            let speed = (target.meters - meters) / (target.seconds - braking)
            // Creeping means a layover, where standing still looks right.
            return (speed < 1 ? 0 : min(speed, speedLimit), horizon, target.meters)
        }
        guard let previous else { return (0, coastHorizon, end) }
        let elapsed = observation.timestamp.timeIntervalSince(previous.timestamp)
        guard (5...180).contains(elapsed) else { return (0, coastHorizon, end) }
        let speed = min(speedLimit, max(0, (meters - previous.meters) / elapsed))
        let limit = ahead.count > 1 ? ahead[1].meters : end
        return (speed < 1 ? 0 : speed, coastHorizon, limit)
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
