import Foundation

/// Pure, on-device departure lookup.
enum Departures {
    struct Departure: Equatable {
        let line: String
        let time: Date
    }

    /// One line at its closest stop, or the Metro lines that share a platform.
    struct Row: Identifiable {
        let lines: [Line]
        let stop: String
        let metres: Double
        let inbound: [Departure]
        /// For a shared platform, the next train of each line, since they part ways.
        let outbound: [Departure]
        var id: String { lines.map(\.id).joined(separator: "+") }
        /// The line of the next departure either way.
        var next: Line {
            let first = (inbound + outbound).min { $0.time < $1.time }
            return lines.first { $0.id == first?.line } ?? lines[0]
        }
    }

    static let radius = 1_200.0 // straight-line metres, a little farther than the map keeps lines bright

    /// Ordered by place, not time, so that rows stay put as times change.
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
                    .map({ ($0, metres(lat, lon, $0)) }).min(by: { $0.1 < $1.1 }), distance <= radius else { return nil }
                let times = rail ? times(line: line, direction: direction, stop: stop, runs: runs, now: now)
                    : times(line: line, direction: direction, stop: stop, observations: observations, now: now)
                return Side(stop: stop, metres: distance, times: times.map { Departure(line: line.id, time: $0) })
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
            let outbound = group.flatMap { ($0.outbound?.times ?? []).prefix(group.count > 1 ? 1 : 3) }
            return Row(lines: group.map(\.line), stop: displayName(closest.stop.name), metres: closest.metres,
                       inbound: Array(inbound.sorted { $0.time < $1.time }.prefix(3)),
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
