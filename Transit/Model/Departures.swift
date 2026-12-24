import Foundation

/// Pure, on-device departure lookup. Walking figures are deliberately rough.
enum Departures {
    struct Option: Identifiable {
        let line: Line
        let destination: String
        let times: [Date]
        let walkMinutes: Int
        var id: String { "\(line.id):\(destination)" }

        /// The first departure that the walking estimate says can be reached.
        func catchable(at now: Date) -> Date? {
            times.first { $0.timeIntervalSince(now) >= Double(walkMinutes * 60) }
        }
    }

    /// One boarding point, with only the lines that travel the same way from it.
    struct Board: Identifiable {
        let id: String
        let name: String
        let downtown: Bool
        let walkMinutes: Int
        let options: [Option]
    }

    static let radius = 900.0 // straight-line metres

    static func boards(lat: Double, lon: Double, lines: [Line],
                       observations: [VehicleObservation], runs: [TrainRun] = [], now: Date) -> [Board] {
        var groups: [String: (stop: Stop, downtown: Bool, walk: Int, options: [Option])] = [:]
        let bart = lines.first { $0.mode == "bart" }?.id
        for line in lines where line.mode != "bart" || line.id == bart {
            let rail = line.mode == "bart" || line.mode == "train"
            for (direction, pattern) in line.patterns.enumerated() {
                // Nobody boards at a final stop, but trains continue past the map.
                let nearest = pattern.stops.indices.dropLast(rail ? 0 : 1)
                    .map { ($0, metres(lat, lon, pattern.stops[$0])) }
                    .min { $0.1 < $1.1 }
                guard let (index, distance) = nearest, distance <= radius else { continue }
                let stop = pattern.stops[index]
                let downtown = !isDowntown(stop) && pattern.stops[(index + 1)...].contains(where: isDowntown)
                // A shared next stop prevents lines that split here from being mixed.
                let following = index + 1 < pattern.stops.count ? pattern.stops[index + 1].id : "\(line.id):\(direction)"
                let key = downtown ? "\(stop.id):downtown" : "\(stop.id):\(following)"
                let walk = walkMinutes(distance)
                let option = Option(line: line,
                                    destination: line.mode == "train" && direction == 1 ? "Southbound" : pattern.destination,
                                    times: rail
                                        ? times(line: line, direction: direction, stop: stop, runs: runs, now: now)
                                        : times(line: line, direction: direction, stop: stop,
                                                observations: observations, now: now),
                                    walkMinutes: walk)
                groups[key, default: (stop, downtown, walk, [])].options.append(option)
            }
        }
        func rank(_ option: Option) -> Date { option.catchable(at: now) ?? .distantFuture }
        return groups.map { key, group in
            Board(id: key, name: displayName(group.stop.name), downtown: group.downtown,
                  walkMinutes: group.walk,
                  options: group.options.sorted { (rank($0), $0.line.id) < (rank($1), $1.line.id) })
        }
        .sorted {
            (rank($0.options[0]), $0.walkMinutes, $0.id) < (rank($1.options[0]), $1.walkMinutes, $1.id)
        }
    }

    static func times(line: Line, direction: Int, stop: Stop,
                      observations: [VehicleObservation], now: Date) -> [Date] {
        let ids = [stop.id, Int(stop.id).map { String($0 + 10_000) }].compactMap { $0 }
        // Without a reported direction, only a one-way stop is unambiguous.
        let shared = line.patterns.enumerated().contains { index, pattern in
            index != direction && pattern.stops.contains { $0.id == stop.id }
        }
        var byVehicle: [String: Date] = [:]
        for vehicle in observations where vehicle.line == line.id {
            // Allow a little clock skew; older positions are stale.
            guard (-30...180).contains(now.timeIntervalSince(vehicle.timestamp)),
                  vehicle.directionIndex.map({ $0 == direction }) ?? !shared,
                  let time = ids.compactMap({ vehicle.predictions[$0] }).filter({ $0 > now }).min()
            else { continue }
            byVehicle[vehicle.id] = min(time, byVehicle[vehicle.id] ?? time)
        }
        return Array(byVehicle.values.sorted().prefix(4))
    }

    static func times(line: Line, direction: Int, stop: Stop, runs: [TrainRun], now: Date) -> [Date] {
        let service = line.mode == "bart" ? "BART" : "CT"
        return Array(runs.filter { $0.line == service && $0.directionIndex == direction }
            .compactMap { run in run.calls.first { $0.station == stop.station && $0.departure > now }?.departure }
            .sorted().prefix(4))
    }

    /// Adds 30% for street detours and assumes 1.2 m/s, rounding up.
    static func walkMinutes(_ metres: Double) -> Int {
        max(1, Int((metres * 1.3 / 1.2 / 60).rounded(.up)))
    }

    static func displayName(_ name: String) -> String {
        var result = name
        if result.hasPrefix("Metro ") { result.removeFirst(6) }
        for suffix in ["/Downtown", "/Inbound", "/Outbound", "/Mezzanine Level"] where result.hasSuffix(suffix) {
            result.removeLast(suffix.count)
        }
        for suffix in [" Northbound", " Southbound", " Caltrain", " Station"] where result.hasSuffix(suffix) {
            result.removeLast(suffix.count)
        }
        return result.replacingOccurrences(of: "Right Of Way/", with: "")
    }

    /// Union Square through the Ferry Building.
    private static func isDowntown(_ stop: Stop) -> Bool {
        (37.783...37.797).contains(stop.lat) && (-122.409 ... -122.390).contains(stop.lon)
    }

    private static func metres(_ lat: Double, _ lon: Double, _ stop: Stop) -> Double {
        let x = (stop.lon - lon) * 111_320 * cos(lat * .pi / 180)
        return hypot(x, (stop.lat - lat) * 111_320)
    }
}
