import Foundation

/// Pure, on-device departure lookup.
enum Departures {
    struct Departure: Equatable {
        let line: String
        let time: Date
        /// Where a BART train or Caltrain ends up, as each one differs.
        var destination = ""
    }

    /// The next departures to one place.
    struct Branch: Identifiable {
        /// Set where lines that share a platform part ways.
        var line: String?
        let destination: String
        let departures: [Departure]
        var id: String { "\(line ?? "") \(destination)" }
    }

    /// One line at its closest stop, or the Metro lines that share a platform.
    struct Row: Identifiable {
        let lines: [Line]
        let stop: String
        let metres: Double
        let inbound: [Departure]
        let outbound: [Departure]
        var id: String { lines.map(\.id).joined(separator: "+") }
        /// A row for each line, for a closer look at one of them.
        var split: [Row] {
            lines.map { line in
                Row(lines: [line], stop: stop, metres: metres,
                    inbound: inbound.filter { $0.line == line.id }, outbound: outbound.filter { $0.line == line.id })
            }
        }
    }

    /// Every line, at its closest stop. Ordered by place, not time, so that rows stay put as times change.
    static func rows(lat: Double, lon: Double, lines: [Line],
                     observations: [VehicleObservation], runs: [TrainRun] = [], now: Date) -> [Row] {
        struct Side {
            let stop: Stop
            let metres: Double
            let times: [Departure]
        }
        struct Service {
            let line: Line
            var inbound: Side?
            var outbound: Side?
            var closest: Side { [inbound, outbound].compactMap { $0 }.min { $0.metres < $1.metres }! }
        }
        let bart = lines.first { $0.mode == "bart" }?.id
        let services = lines.compactMap { line -> Service? in
            guard line.mode != "bart" || line.id == bart else { return nil }
            let rail = line.mode == "bart" || line.mode == "train"
            func side(_ direction: Int) -> Side? {
                guard line.patterns.indices.contains(direction) else { return nil }
                // Nobody boards at a final stop, but trains continue past the map.
                guard let (stop, distance) = line.patterns[direction].stops.dropLast(rail ? 0 : 1)
                    .map({ ($0, metres(lat, lon, $0)) }).min(by: { $0.1 < $1.1 }) else { return nil }
                let times = rail ? departures(line: line, direction: direction, stop: stop, runs: runs, now: now)
                    : times(line: line, direction: direction, stop: stop, observations: observations, now: now)
                        .map { Departure(line: line.id, time: $0) }
                return Side(stop: stop, metres: distance, times: times)
            }
            let inbound = line.inboundPattern
            let service = Service(line: line, inbound: side(inbound), outbound: side(1 - inbound))
            return service.inbound == nil && service.outbound == nil ? nil : service
        }
        // Inbound from one Metro platform, whichever train comes first will do.
        let groups = Dictionary(grouping: services) { service in
            ["J", "K", "L", "M", "N"].contains(service.line.id) && service.inbound != nil
                ? "stop:" + service.inbound!.stop.id : "line:" + service.line.id
        }
        let rows = groups.values.map { group in
            let group = group.sorted { $0.line.id < $1.line.id }
            let closest = group.map(\.closest).min { $0.metres < $1.metres }!
            let inbound = group.flatMap { $0.inbound?.times ?? [] }
            let outbound = group.flatMap { $0.outbound?.times ?? [] }
            return Row(lines: group.map(\.line), stop: displayName(closest.stop.name), metres: closest.metres,
                       inbound: inbound.sorted { $0.time < $1.time },
                       outbound: outbound.sorted { $0.time < $1.time })
        }
        return roughlyByDistance(rows)
    }

    /// Closest first, but stops within a quarter mile of each other count as equally close and go by name.
    static func roughlyByDistance(_ rows: [Row]) -> [Row] {
        var groups: [[Row]] = []
        for row in rows.sorted(by: { ($0.metres, $0.id) < ($1.metres, $1.id) }) {
            if let first = groups.last?.first, row.metres - first.metres <= 400 {
                groups[groups.count - 1].append(row)
            } else {
                groups.append([row])
            }
        }
        return groups.flatMap { $0.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending } }
    }

    static func times(line: Line, direction: Int, stop: Stop,
                      observations: [VehicleObservation], now: Date) -> [Date] {
        // Without a reported direction, only a one-way stop is unambiguous.
        let shared = line.patterns.enumerated().contains { index, pattern in
            index != direction && pattern.stops.contains { $0.id == stop.id }
        }
        var byVehicle: [String: Date] = [:]
        for vehicle in observations where vehicle.line == line.id {
            // Allow a little clock skew; older positions are stale.
            guard (-30...180).contains(now.timeIntervalSince(vehicle.timestamp)),
                  vehicle.directionIndex.map({ $0 == direction }) ?? !shared,
                  let time = stop.arrival(in: vehicle.predictions) ?? vehicle.estimates[stop.id], time > now
            else { continue }
            byVehicle[vehicle.id] = min(time, byVehicle[vehicle.id] ?? time)
        }
        return Array(byVehicle.values.sorted().prefix(4))
    }

    private static func departures(line: Line, direction: Int, stop: Stop, runs: [TrainRun], now: Date) -> [Departure] {
        let service = line.mode == "bart" ? "BART" : "CT"
        return runs.filter { $0.line == service && $0.directionIndex == direction }.compactMap { run in
            run.calls.first { $0.station == stop.station && $0.departure > now }
                .map { Departure(line: line.id, time: $0.departure, destination: run.destination) }
        }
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
        result = result.replacingOccurrences(of: "Right Of Way/", with: "").replacingOccurrences(of: " Street / ", with: " St ")
        // Corners go by their short names, as on the map.
        let corner = result.components(separatedBy: " & ")
        guard corner.count == 2 else { return result }
        return corner.map { name in
            [" St", " Ave", " Blvd"].first { name.hasSuffix($0) }.map { String(name.dropLast($0.count)) } ?? name
        }.joined(separator: " & ")
    }

    private static func metres(_ lat: Double, _ lon: Double, _ stop: Stop) -> Double {
        let x = (stop.lon - lon) * 111_320 * cos(lat * .pi / 180)
        return hypot(x, (stop.lat - lat) * 111_320)
    }
}
