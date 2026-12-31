import SwiftUI

@main
enum AndroidExport {
    static func main() throws {
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: URL(fileURLWithPath: "Transit/Resources/network.json")))
        let tracks = Schematic(lines: lines).tracks
        let variants = Schematic(lines: lines.filter { $0.id == "14R" }).tracks
        let expected = lines.filter { $0.mode != "bart" }.count + 1
        precondition(tracks.count == expected, "The schematic must represent every line")
        precondition(Schematic.parks.count > 2, "Bundle must include surveyed parks")
        precondition(tracks.allSatisfy { $0.points.count > 1 && $0.stops.count > 1 }, "Empty route")
        func xy(_ point: CGPoint) -> [Double] { [rounded(point.x), rounded(point.y)] }
        func rounded(_ number: CGFloat) -> Double { Double((number * 10000).rounded() / 10000) }
        func label(_ label: MapLabel) -> [String: Any] {
            ["name": label.name, "point": xy(label.point), "icon": label.icon ?? "", "beside": label.beside]
        }
        func track(_ track: Track) -> [String: Any] {
            let c = track.line.serviceColor.resolve(in: EnvironmentValues())
            let color = UInt32((c.red * 255).rounded()) << 16 |
                UInt32((c.green * 255).rounded()) << 8 | UInt32((c.blue * 255).rounded())
            return [
                "id": track.line.id, "color": color, "points": track.points.map(xy),
                "stops": track.stops.map { ["name": $0.name, "point": xy($0.point), "kind": String(describing: $0.kind)] },
                "motion": Motion.androidAlignment(for: track),
            ]
        }
        let shared = SharedCorridor.layout(on: tracks).corridors
        let document: [String: Any] = [
            "version": 1,
            // The artwork is derived from transit data, so its terms travel with it.
            "notice": try String(contentsOfFile: "Transit/Resources/Notices.txt", encoding: .utf8),
            "tracks": tracks.map(track),
            "solo14R": variants.map(track),
            "projection": Schematic.androidProjection,
            "shores": ([Schematic.coast, Schematic.marin, Schematic.eastBay] + Schematic.islands).map { $0.map(xy) },
            "parks": Schematic.parks.map { $0.points.map(xy) },
            "regionalParks": Schematic.regionalParks.map { $0.points.map(xy) },
            "seam": Schematic.landSeam.map(xy),
            "lakes": ([Schematic.lakeMerced] + Schematic.regionalLakes).map { $0.map(xy) },
            "ridges": Schematic.ridges.map { $0.map(xy) },
            "streets": Schematic.streets.map { ["name": $0.name, "points": $0.points.map(xy), "major": $0.major] },
            "neighborhoods": Schematic.neighborhoods.map { area in
                var icon = String(describing: area.emblem)
                var color: UInt32 = 0
                if case let .symbol(symbol, ink) = area.emblem { icon = symbol; color = ink }
                return ["name": area.name, "spots": area.spots.map(xy), "icon": icon, "color": color]
            },
            "landmarks": Schematic.landmarks.map(label),
            "regionalLandmarks": Schematic.regionalLandmarks.map(label),
            "regionalNames": Schematic.regionalNames.map(label),
            "subway": shared.map { ["points": $0.points.map(xy), "routes": $0.routeIDs] },
            "subwayStart": xy(SharedCorridor.start),
            "subwayDepartures": SharedCorridor.departures.map { ["id": $0.line, "point": xy($0.point)] },
            "marketBuses": Grid.marketBuses,
        ]
        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes])
            .write(to: output, options: .atomic)
        print("Exported \(tracks.count) schematic tracks for \(lines.count) lines (\(Schematic.parks.count) park outlines)")
    }
}
