import Foundation

/// Some vehicles report a position but no arrival times. They get estimates, once,
/// so that the map and the departures always say the same.
enum Estimates {
    static func fill(_ observations: [VehicleObservation], lines: [Line]) -> [VehicleObservation] {
        let lines = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var paces: [String: Double] = [:]
        return observations.map { vehicle in
            guard vehicle.predictions.isEmpty, let direction = vehicle.directionIndex, let line = lines[vehicle.line],
                  line.patterns.indices.contains(direction), line.patterns[direction].stops.count > 1 else { return vehicle }
            let stops = line.patterns[direction].stops
            let key = "\(line.id):\(direction)"
            let pace = paces[key] ?? pace(of: line, direction: direction, observations: observations)
            paces[key] = pace

            func distance(_ index: Int) -> Double { metres(vehicle.lat, vehicle.lon, stops[index].lat, stops[index].lon) }
            var next = stops.indices.min { distance($0) < distance($1) }!
            // Already past its closest stop, and so on the way to the one after.
            if next + 1 < stops.count, distance(next + 1) < length(stops[next...(next + 1)]) { next += 1 }
            var filled = vehicle
            var travelled = distance(next)
            for index in next..<stops.count {
                if index > next { travelled += length(stops[(index - 1)...index]) }
                filled.estimates[stops[index].id] = vehicle.timestamp.addingTimeInterval(travelled / pace)
            }
            return filled
        }
    }

    /// Metres per second, stops included, from what the line's other vehicles expect.
    private static func pace(of line: Line, direction: Int, observations: [VehicleObservation]) -> Double {
        let stops = line.patterns[direction].stops
        let paces = observations.filter { $0.line == line.id && $0.directionIndex == direction }.compactMap { vehicle -> Double? in
            let expected = stops.indices.compactMap { index in stops[index].arrival(in: vehicle.predictions).map { (index: index, time: $0) } }
            guard let first = expected.first, let last = expected.last, first.index < last.index else { return nil }
            let seconds = last.time.timeIntervalSince(first.time)
            return seconds >= 120 ? length(stops[first.index...last.index]) / seconds : nil
        }.sorted()
        guard !paces.isEmpty else { return line.mode == "metro" ? 6 : 3.5 }
        return min(max(paces[paces.count / 2], 1.5), 15)
    }

    private static func length(_ stops: ArraySlice<Stop>) -> Double {
        zip(stops, stops.dropFirst()).reduce(0) { $0 + metres($1.0.lat, $1.0.lon, $1.1.lat, $1.1.lon) }
    }

    private static func metres(_ lat: Double, _ lon: Double, _ otherLat: Double, _ otherLon: Double) -> Double {
        hypot((otherLon - lon) * 111_320 * cos(lat * .pi / 180), (otherLat - lat) * 111_320)
    }
}

extension Stop {
    /// Feeds list a Muni stop by its ID, or by its code, which is 10,000 more.
    func arrival(in times: [String: Date]) -> Date? {
        if let id = Int(id), (0..<10_000).contains(id), let time = times[String(id + 10_000)] { return time }
        return times[id]
    }
}
