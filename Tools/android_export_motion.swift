
extension Motion {
    static func androidAlignment(for track: Track) -> [String: Any] {
        guard let route = Route(track) else { return [:] }
        let region = route.region
        return [
            "region": [region.lat, region.lon, region.eastScale],
            "directions": route.directions.map { direction -> [String: Any] in
                let patterns = route.line.patterns
                let shape = patterns.indices.contains(direction.pattern)
                    ? region.shape(patterns[direction.pattern].shape)
                    : Array(region.shape(patterns[0].shape).reversed())
                return [
                    "pattern": direction.pattern,
                    "destination": direction.destination,
                    "short": direction.name,
                    "path": shape.map { [round($0.x * 100) / 100, round($0.y * 100) / 100] },
                    "anchors": direction.alignment.anchors.map { [$0.meters, $0.artwork] },
                    "stops": direction.stops.map { stop -> [String: Any] in
                        [
                            "id": stop.stop.id, "name": stop.stop.name, "lat": stop.stop.lat, "lon": stop.stop.lon,
                            "meters": stop.meters, "artwork": direction.alignment.artwork(at: stop.meters),
                        ]
                    },
                ]
            },
        ]
    }
}
