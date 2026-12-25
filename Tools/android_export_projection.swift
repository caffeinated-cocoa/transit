
extension Schematic {
    static var androidProjection: [String: Any] {
        [
            "longitude": longitudeGrid.map { [$0.0, $0.1] },
            "latitude": latitudeGrid.map { [$0.0, $0.1] },
            "references": referenceCorrections.map { [$0.lat, $0.lon, $0.dx, $0.dy] },
        ]
    }
}
