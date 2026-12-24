import Foundation

/// A train described only by its upcoming station times. BART publishes no
/// positions, so its trains are placed on the map from these times.
struct TrainRun: Sendable {
    struct Call: Sendable {
        /// Station code without its platform or direction, such as "M50" or "7001".
        let station: String
        let arrival: Date
        let departure: Date
    }

    let id: String
    /// "BART" or "CT".
    let line: String
    /// Index into the bundled patterns: 0 is northbound, 1 is southbound.
    let directionIndex: Int
    let destination: String
    /// Upcoming calls in travel order. Stations already served are omitted.
    let calls: [Call]
}

extension Stop {
    /// A rail stop's code without its platform or direction: "M50-2" and "70011".
    var station: String {
        id.firstIndex(of: "-").map { String(id[..<$0]) } ?? String(id.dropLast())
    }
}

extension TrainRun {
    /// Caltrain stop codes end in 1 northbound and 2 southbound.
    init?(caltrain observation: VehicleObservation) {
        let times = observation.predictions.sorted { $0.value < $1.value }
        guard let side = times.first?.key.last, side == "1" || side == "2" else { return nil }
        var name = observation.destination
        for suffix in [" Northbound", " Southbound", " Station", " Caltrain"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        self.init(id: observation.id, line: "CT", directionIndex: side == "1" ? 0 : 1, destination: name,
                  calls: times.map { Call(station: String($0.key.dropLast()), arrival: $0.value, departure: $0.value) })
    }
}
