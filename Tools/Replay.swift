import Foundation

@main
struct Replay {
    static let wanted = ["22", "24", "F", "J", "K", "L", "M", "N"]

    static func main() async {
        let files = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
        guard !files.isEmpty else {
            print("usage: Replay snapshot.json [snapshot.json ...]")
            return
        }
        do {
            let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: "Transit/Resources/network.json")))
            let tracks = Schematic(lines: lines).tracks
            let motion = Motion(tracks: tracks)
            let snapshots = try files.map { url -> (URL, [VehicleObservation]) in
                (url, try VehicleFeed.decode(Data(contentsOf: url)))
            }
            let observations = snapshots.flatMap(\.1)
            guard let sample = observations.map(\.timestamp).max() else {
                print("No valid vehicle observations.")
                return
            }
            var engine = motion
            for (index, snapshot) in snapshots.enumerated() {
                let time = snapshot.1.map(\.timestamp).max() ?? sample
                engine.update(snapshot.1, at: time)
                if index == snapshots.count - 1 { break }
            }
            // The latest sample alone cannot infer velocity; replay snapshots in order,
            // then inspect dead-reckoning motion at +20 seconds.
            engine = motion
            for snapshot in snapshots { engine.update(snapshot.1, at: snapshot.1.map(\.timestamp).max() ?? sample) }
            let atSample = engine.markers(at: sample, demo: false)
            let later = engine.markers(at: sample.addingTimeInterval(20), demo: false)
            let movedIDs = Set(later.filter { marker in
                guard let old = atSample.first(where: { $0.id == marker.id }) else { return false }
                return hypot(old.point.x - marker.point.x, old.point.y - marker.point.y) > 0.1
            }.map(\.id))
            for name in wanted {
                let assigned = observations.filter { canonical($0.line) == name }
                let route = lines.first { canonical($0.id) == name }
                let stopIDs = Set((route?.patterns ?? []).flatMap(\.stops).flatMap { stop -> [String] in
                    guard let number = Int(stop.id) else { return [stop.id] }
                    return [stop.id, String(number + 10000)]
                })
                let predictionCount = assigned.reduce(0) { total, vehicle in
                    total + vehicle.predictions.keys.filter { key in
                        stopIDs.contains(key) || (Int(key).map { stopIDs.contains(String($0 - 10000)) } ?? false)
                    }.count
                }
                let mapped = atSample.filter { canonical($0.line.id) == name }
                let mismatches = assigned.filter { vehicle in
                    guard !vehicle.destination.isEmpty, let patterns = route?.patterns, patterns.count > 1 else { return false }
                    return !patterns.contains { $0.destination.localizedCaseInsensitiveContains(vehicle.destination) || vehicle.destination.localizedCaseInsensitiveContains($0.destination) }
                }.count
                let invalid = mapped.filter { !$0.point.x.isFinite || !$0.point.y.isFinite || $0.point.x < 0 || $0.point.x > 420 || $0.point.y < 0 || $0.point.y > 750 }.count
                print("\(name): assigned \(assigned.count), mapped \(mapped.count), matching stop predictions \(predictionCount), direction mismatches \(mismatches), moving +20s \(mapped.filter { movedIDs.contains($0.id) }.count), invalid markers \(invalid)")
            }
        } catch {
            print("Replay failed: \(error)")
        }
    }

    static func canonical(_ value: String) -> String {
        value.uppercased().hasSuffix("R") && value.dropLast().allSatisfy(\.isNumber) ? String(value.dropLast()).uppercased() : value.uppercased()
    }
}
