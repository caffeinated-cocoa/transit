import Foundation

struct Motion {
    private static let freshness: TimeInterval = 120
    private static let futureTolerance: TimeInterval = 15
    private static let coastHorizon: TimeInterval = 90
    private static let predictionHorizon: TimeInterval = 120
    /// Station times stay useful longer than a single position does.
    private static let trainFreshness: TimeInterval = 420
    private static let trainSpeed = 15.0
    /// How near a line stops for it to stand out: a third of a mile, and a little more to stop flicker.
    static let nearby = 536.0, stillNearby = 640.0
    /// Typical speeds including stops, in meters per second.
    private static let paces = ["bus": 3.5, "metro": 6, "bart": 14, "train": 14]
    private static let demoDensity = 4

    /// A vehicle counts as approaching until it is this far past the stop.
    private static let passedMargin = 15.0
    /// How much closer another vehicle must be to take over as the next one.
    private static let switchMargin = 40.0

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

    /// What one report says about where its vehicle is over time.
    private struct Forecast {
        let meters: Double
        let speed: Double
        let horizon: TimeInterval
        /// How long before the horizon the estimate starts slowing.
        let braking: TimeInterval
        let limit: Double

        func position(age: TimeInterval) -> Double {
            let age = min(horizon, max(0, age))
            let brake = min(braking, horizon)
            let time = max(0, age - (horizon - brake))
            let travel = brake > 0 ? speed * (age - time * time / (2 * brake)) : 0
            return max(meters, min(limit, meters + travel))
        }
    }

    private struct Fix {
        let id: String
        let route: Int
        let direction: Int
        let timestamp: Date
        let meters: Double
        let path: MotionTrajectory
        let destination: String
        var predictions: [String: Date]
        var estimates: [String: Date]
    }

    private struct DemoVehicle {
        let id: String
        let route: Int
        let phase: Double
        let secondsPerLeg: Double
        var spare = false
    }

    private struct Train {
        let id: String
        let run: TrainRun
        let route: Int
        let direction: Int
        let received: Date
        /// Nil while the run never reaches the map.
        let path: MotionTrajectory?
    }

    /// The vehicles last picked as next, so two close ones don't trade places.
    private final class Memory: @unchecked Sendable {
        var held: [Int: String] = [:]
    }

    private let routes: [Route]
    private let routeByLine: [String: Int]
    private let demoVehicles: [DemoVehicle]
    private var fixes: [String: Fix] = [:]
    /// `fixes` in a stable order, so frames neither sort nor hash.
    private var ordered: [Fix] = []
    private let memory = Memory()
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
            // About as many as really run, evenly apart, and staggered where lines share a street.
            let count = route.artwork.length > 300 ? 4 : 3
            let stagger = (Double(index) * 0.618).truncatingRemainder(dividingBy: 1)
            let seed = route.line.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
            // Demo vehicles should read as buses and trains, not race across the city.
            // Only the simulation uses this rate; live feed motion is unchanged.
            let speed = 0.75 + Double(seed % 11) * 0.04
            let secondsPerLeg = route.artwork.length / speed
            // With a rider, only the next one shows, so spares between these keep one on its way.
            for slot in 0..<(count * Self.demoDensity) {
                let phase = 2 * (Double(slot) + stagger) / Double(count * Self.demoDensity)
                demoVehicles.append(DemoVehicle(id: "demo:\(route.line.id):\(slot)", route: index,
                                                phase: phase, secondsPerLeg: secondsPerLeg,
                                                spare: slot % Self.demoDensity != 0))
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
            if let old, old.timestamp >= observation.timestamp {
                // Times can change while a vehicle's report of where it is doesn't.
                if old.timestamp == observation.timestamp {
                    fixes[id]?.predictions = observation.predictions
                    fixes[id]?.estimates = observation.estimates
                }
                continue
            }
            let route = routes[routeIndex]
            guard let match = Self.match(observation, route: route, previous: old) else { continue }
            let direction = route.directions[match.direction]
            let prior = old.flatMap { $0.direction == match.direction ? $0 : nil }
            let motion = Self.forecast(observation, meters: match.meters,
                                       direction: direction, previous: prior, pace: Self.pace(of: route.line), speedLimit: route.speedLimit)
            let horizonEnd = observation.timestamp.addingTimeInterval(Self.freshness)
            let age0 = date.timeIntervalSince(observation.timestamp)
            let limit = motion.limit
            let path = MotionTrajectory(
                from: date, duration: horizonEnd.timeIntervalSince(date),
                previous: prior.flatMap { $0.path.state(at: date) },
                forward: 900, backward: 300, speedLimit: route.speedLimit,
                deadband: motion.speed == 0 ? 25 : 0
            ) { time in
                (motion.position(age: age0 + time), limit)
            }
            guard let path else { continue }
            fixes[id] = Fix(id: id, route: routeIndex, direction: match.direction, timestamp: observation.timestamp,
                            meters: match.meters, path: path,
                            destination: observation.destination.isEmpty ? direction.destination : observation.destination,
                            predictions: observation.predictions, estimates: observation.estimates)
        }
        ordered = fixes.keys.sorted().compactMap { fixes[$0] }
    }

    /// Replaces every train on one service, "BART" or "CT".
    mutating func update(_ runs: [TrainRun], line: String, at date: Date) {
        let mode = line == "BART" ? "bart" : "train"
        guard let route = routes.firstIndex(where: { $0.line.mode == mode }) else { return }
        let old = Dictionary(trains.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
            let id = "\(line):\(run.id)"
            let before = old[id].flatMap { $0.direction == direction ? $0 : nil }
            let path = trajectory(for: run, route: route, direction: direction, at: date,
                                  previous: before.flatMap { train in train.path.flatMap { $0.state(at: date) } })
            trains.append(Train(id: id, run: run, route: route, direction: direction, received: date, path: path))
        }
        trains.sort { $0.run.id < $1.run.id }
    }

    /// Meters along the train's direction, or nil while it is off the map.
    private func position(of train: Train, at date: Date) -> Double? {
        guard date.timeIntervalSince(train.received) <= Self.trainFreshness else { return nil }
        return train.path?.position(at: date)
    }

    private func trajectory(for run: TrainRun, route: Int, direction: Int, at date: Date,
                            previous: (meters: Double, speed: Double)?) -> MotionTrajectory? {
        let stops = routes[route].directions[direction].stops
        guard let origin = stops.first?.meters, let end = stops.last?.meters else { return nil }
        let calls = run.calls.map { call in
            (call: call, meters: stops.first { $0.stop.station == call.station }?.meters)
        }
        /// Where the station times alone put the train.
        func estimate(_ date: Date) -> Double? {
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
                // Feeds leave out where a train ends, which is the next station, or beyond the map.
                let last = stops.first { $0.meters > from + 1 }?.meters ?? end
                let travelled = from + date.timeIntervalSince(previous.call.departure) * Self.trainSpeed
                guard travelled <= last + 15 * Self.trainSpeed else { return nil }
                meters = min(last, travelled)
            } else {
                return nil
            }
            return min(end, max(origin, meters))
        }
        return MotionTrajectory(
            from: date, duration: Self.trainFreshness, previous: previous,
            forward: 1_500, backward: 900, speedLimit: routes[route].speedLimit, deadband: 0
        ) { time in
            estimate(date.addingTimeInterval(time)).map { meters in
                (meters, stops.first { $0.meters >= meters - 1 }?.meters ?? end)
            }
        }
    }

    /// The rider's nearest stop on each route, by direction.
    struct Focus {
        fileprivate struct Pass {
            let stop: Stop
            let meters: Double
            /// Where J, K, L, M and N compete: inbound at the same stop.
            let shared: Int?
            /// How far the rider is from it, in meters.
            let away: Double
        }
        fileprivate struct Passes {
            var forward: Pass?
            var backward: Pass?
            subscript(isForward: Bool) -> Pass? { isForward ? forward : backward }
        }
        /// Within walking distance.
        fileprivate let passes: [Passes]
        /// However far away, for a selected line.
        fileprivate let anywhere: [Passes]
        fileprivate let sharedCount: Int
        /// Lines within walking distance. Empty when there are none.
        let near: Set<String>
    }

    /// Only routes with a stop within a short walk have a next vehicle.
    /// Lines in `keeping` stay near a little longer, so they don't flicker at the edge.
    func focus(lat: Double, lon: Double, keeping: Set<String> = []) -> Focus {
        var sharedStops: [String: Int] = [:]
        var passes: [Focus.Passes] = []
        var anywhere: [Focus.Passes] = []
        var near: Set<String> = []
        for route in routes {
            let reach: Double = keeping.contains(route.line.id) ? Self.stillNearby : Self.nearby
            let point = route.region.point(lat: lat, lon: lon)
            var walkable = Focus.Passes(), all = Focus.Passes()
            for forward in [true, false] {
                guard let direction = route.directions.first(where: { $0.alignment.forward == forward }) else { continue }
                let distances = direction.stops.map { stop -> Double in
                    let place = route.region.point(lat: stop.stop.lat, lon: stop.stop.lon)
                    return hypot(point.x - place.x, point.y - place.y)
                }
                guard let index = distances.indices.min(by: { distances[$0] < distances[$1] }) else { continue }
                let stop = direction.stops[index]
                // Inbound means downtown is still ahead. From there on, the
                // lines no longer go to the same place.
                let inbound = direction.stops[(index + 1)...].contains { Self.isEmbarcadero($0.stop.name) }
                var shared: Int?
                if inbound, ["J", "K", "L", "M", "N"].contains(route.line.id) {
                    shared = sharedStops[stop.stop.id] ?? sharedStops.count
                    sharedStops[stop.stop.id] = shared
                }
                let pass = Focus.Pass(stop: stop.stop, meters: stop.meters, shared: shared, away: distances[index])
                if forward { all.forward = pass } else { all.backward = pass }
                if distances[index] <= reach {
                    if forward { walkable.forward = pass } else { walkable.backward = pass }
                    near.insert(route.line.id)
                }
            }
            passes.append(walkable)
            anywhere.append(all)
        }
        return Focus(passes: passes, anywhere: anywhere, sharedCount: sharedStops.count, near: near)
    }

    /// The stop that a line's times are for, and where it is along the drawn line.
    func stop(on line: String, focus: Focus) -> (stop: Stop, point: CGPoint)? {
        guard let index = routes.firstIndex(where: { $0.line.id == line }) else { return nil }
        let route = routes[index], passes = focus.anywhere[index]
        let options = [true, false].compactMap { forward in passes[forward].map { (forward: forward, pass: $0) } }
        guard let closest = options.min(by: { $0.pass.away < $1.pass.away }),
              let direction = route.directions.first(where: { $0.alignment.forward == closest.forward }) else { return nil }
        let distance = direction.alignment.artwork(at: closest.pass.meters)
        return (closest.pass.stop, route.artwork.pose(at: distance, forward: closest.forward).0)
    }

    private static func isEmbarcadero(_ name: String) -> Bool {
        // The waterfront street shares the name; only the station counts.
        name == "Embarcadero" || name.hasSuffix("Embarcadero Station")
    }

    /// A selected line shows its next vehicle each way for a rider anywhere, or
    /// all of them without a rider. Otherwise only lines within walking distance
    /// show their next vehicles. A known rider with no nearby lines sees none.
    func markers(at date: Date, demo: Bool, focus: Focus? = nil, selected: String? = nil) -> [Marker] {
        if let focus, selected == nil, focus.near.isEmpty { return [] }
        guard let focus else {
            var markers: [Marker] = []
            markers.reserveCapacity(demo ? demoVehicles.count : trains.count + ordered.count)
            forEachVehicle(at: date, demo: demo, line: selected) { vehicle in
                if case .demo(let index) = vehicle.source, demoVehicles[index].spare { return }
                markers.append(marker(for: vehicle))
            }
            return markers
        }
        struct Choice {
            var best: (vehicle: Vehicle, score: Double, pass: Focus.Pass?)?
            var held: (vehicle: Vehicle, score: Double, pass: Focus.Pass?)?
        }
        let passes = selected == nil ? focus.passes : focus.anywhere
        let routeSlots = routes.count * 2
        var choices = [Choice](repeating: Choice(), count: routeSlots + focus.sharedCount)
        // Selection keeps its own memory, apart from the overview's.
        let memoryBase = selected == nil ? 0 : 1_000_000
        forEachVehicle(at: date, demo: demo, line: selected) { vehicle in
            let pass = passes[vehicle.route][vehicle.forward]
            var slot = vehicle.route * 2 + (vehicle.forward ? 0 : 1)
            var score = 2e7
            if let pass {
                let gap = pass.meters - vehicle.meters
                if gap >= -Self.passedMargin {
                    score = gap
                } else if selected != nil {
                    // Nothing approaching: the nearest one will do.
                    score = 1e7 - gap
                } else {
                    return
                }
                if selected == nil, let shared = pass.shared { slot = routeSlots + shared }
            } else if selected == nil {
                return
            }
            if score < choices[slot].best?.score ?? .infinity { choices[slot].best = (vehicle, score, pass) }
            if memory.held[memoryBase + slot] == vehicle.id { choices[slot].held = (vehicle, score, pass) }
        }
        var markers: [Marker] = []
        for (slot, choice) in choices.enumerated() {
            guard var pick = choice.best else { continue }
            if let held = choice.held, held.score < pick.score + Self.switchMargin,
               (held.score < 1e7) == (pick.score < 1e7) {
                pick = held
            }
            memory.held[memoryBase + slot] = pick.vehicle.id
            var marker = marker(for: pick.vehicle)
            marker.isNext = true
            if pick.score < 1e7, let pass = pick.pass {
                marker.minutes = minutes(for: pick.vehicle, to: pass, after: date)
            }
            markers.append(marker)
        }
        return markers
    }

    private func minutes(for vehicle: Vehicle, to pass: Focus.Pass, after date: Date) -> Int {
        let time: Date? = switch vehicle.source {
        case .fix(let index):
            (pass.stop.arrival(in: ordered[index].predictions) ?? ordered[index].estimates[pass.stop.id]).flatMap { $0 > date ? $0 : nil }
        case .train(let index):
            trains[index].run.calls.first { $0.station == pass.stop.station && $0.departure > date }
                .map { max(date, $0.arrival) }
        case .demo: nil
        }
        if let time { return Int(time.timeIntervalSince(date) / 60) }
        return Int(max(0, pass.meters - vehicle.meters) / Self.pace(of: routes[vehicle.route].line) / 60)
    }

    private static func pace(of line: Line) -> Double { paces[line.mode] ?? 3 }

    private enum Source { case demo(Int), train(Int), fix(Int) }

    private struct Vehicle {
        let id: String
        let source: Source
        let route: Int
        let forward: Bool
        /// Along the direction's real path.
        let meters: Double
        /// Along the drawn track, for demo vehicles that move there directly.
        var artwork: Double? = nil
    }

    private func forEachVehicle(at date: Date, demo: Bool, line: String?, _ body: (Vehicle) -> Void) {
        if demo {
            for (index, vehicle) in demoVehicles.enumerated() {
                let route = routes[vehicle.route]
                if let line, route.line.id != line { continue }
                let period = 2 * vehicle.secondsPerLeg
                let time = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
                var phase = (time / vehicle.secondsPerLeg + vehicle.phase).truncatingRemainder(dividingBy: 2)
                if phase < 0 { phase += 2 }
                let forward = phase < 1
                let distance = (forward ? phase : 2 - phase) * route.artwork.length
                let alignment = route.directions.first { $0.alignment.forward == forward }?.alignment
                body(Vehicle(id: vehicle.id, source: .demo(index), route: vehicle.route, forward: forward,
                             meters: alignment?.meters(atArtwork: distance) ?? 0, artwork: distance))
            }
            return
        }
        for (index, train) in trains.enumerated() {
            if let line, routes[train.route].line.id != line { continue }
            guard let meters = position(of: train, at: date) else { continue }
            body(Vehicle(id: train.id, source: .train(index), route: train.route,
                         forward: routes[train.route].directions[train.direction].alignment.forward, meters: meters))
        }
        for (index, fix) in ordered.enumerated() {
            if let line, routes[fix.route].line.id != line { continue }
            guard (-Self.futureTolerance...Self.freshness).contains(date.timeIntervalSince(fix.timestamp))
            else { continue }
            body(Vehicle(id: fix.id, source: .fix(index), route: fix.route,
                         forward: routes[fix.route].directions[fix.direction].alignment.forward,
                         meters: fix.path.position(at: date) ?? fix.meters))
        }
    }

    private func marker(for vehicle: Vehicle) -> Marker {
        let route = routes[vehicle.route]
        let distance: Double
        let destination: String
        switch vehicle.source {
        case .demo:
            distance = vehicle.artwork ?? 0
            destination = vehicle.forward ? route.line.patterns.first?.destination ?? "" : route.reverseDestination
        case .train(let index):
            let direction = route.directions[trains[index].direction]
            distance = direction.alignment.artwork(at: vehicle.meters)
            destination = trains[index].run.destination.isEmpty ? direction.destination : trains[index].run.destination
        case .fix(let index):
            distance = route.directions[ordered[index].direction].alignment.artwork(at: vehicle.meters)
            destination = ordered[index].destination
        }
        let (point, angle) = route.artwork.pose(at: distance, forward: vehicle.forward)
        return Marker(id: vehicle.id, line: route.line, point: point, angle: angle, destination: destination,
                      inbound: vehicle.forward == (route.line.inboundPattern == 0))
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
    /// there are none. A vehicle that isn't laying over keeps up its line's usual pace, so that
    /// it's seen to move. `limit` keeps it from passing the stop it is due at.
    private static func forecast(_ observation: VehicleObservation, meters: Double, direction: Direction,
                                 previous: Fix?, pace: Double, speedLimit: Double) -> Forecast {
        let end = max(meters, direction.alignment.range.upperBound)
        let ahead = direction.stops.filter { $0.meters > meters + 20 && $0.meters <= end + 1 }
        // Waiting to leave its first stop.
        let starting = meters < (direction.stops.first?.meters ?? 0) + 60
        let due = ahead.compactMap { stop -> (meters: Double, seconds: Double)? in
            guard let arrival = stop.stop.arrival(in: observation.predictions) else { return nil }
            let seconds = arrival.timeIntervalSince(observation.timestamp)
            return seconds > 5 ? (stop.meters, seconds) : nil
        }
        if let target = due.first(where: { $0.seconds >= predictionHorizon }) ?? due.last {
            let horizon = min(predictionHorizon, target.seconds)
            // The estimate brakes at the end of the horizon; allow for it when
            // the vehicle should reach the stop by then.
            let arriving = target.seconds <= predictionHorizon
            let braking: TimeInterval = 12
            let speed = (target.meters - meters) / (target.seconds - (arriving ? min(12, horizon) / 2 : 0))
            // Creeping means a layover, where standing still looks right.
            let waiting = speed < (starting ? 1 : 0.3)
            return Forecast(meters: meters, speed: waiting ? 0 : min(max(speed, pace), speedLimit),
                            horizon: horizon, braking: braking, limit: target.meters)
        }
        // Without times, it goes no farther than the next stop, or the one after when known to be moving.
        let elapsed = previous.map { observation.timestamp.timeIntervalSince($0.timestamp) } ?? 0
        guard let previous, (5...180).contains(elapsed) else {
            return Forecast(meters: meters, speed: starting ? 0 : pace, horizon: coastHorizon, braking: 12, limit: ahead.first?.meters ?? end)
        }
        let speed = min(speedLimit, max(0, (meters - previous.meters) / elapsed))
        let moving = speed >= 1
        return Forecast(meters: meters, speed: starting && !moving ? 0 : max(speed, pace), horizon: coastHorizon, braking: 12,
                        limit: (moving && ahead.count > 1 ? ahead[1] : ahead.first)?.meters ?? end)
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
            // BART writes "16th Street / Mission".
            .replacingOccurrences(of: " / ", with: " and ")
            .split { !$0.isLetter && !$0.isNumber }
        return words.map { abbreviations[String($0)] ?? String($0) }.joined(separator: " ")
    }

    private static func anchorName(_ name: String) -> String {
        let normalized = stopName(name)
        // The T's station joins Powell underground.
        if normalized.hasPrefix("union square market") { return "powell" }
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
