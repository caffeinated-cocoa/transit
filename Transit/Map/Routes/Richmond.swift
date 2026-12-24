import CoreGraphics

extension Schematic {
    /// Lines through the Richmond.
    static let richmond: [String: Drawing] = [
        "38": geary(west: stop("Geary & 33rd Ave", 78, Grid.geary, .terminal)),
        "38R": geary(west: stop("Point Lobos", Grid.fortySixth, Grid.geary, .terminal)),
    ]

    private static func geary(west: MapStop) -> Drawing {
        let market = Grid.along(Grid.marketBuses, y: Grid.geary)
        let end = Grid.along(Grid.marketBuses, x: 484)
        return Drawing(vertices: [west.point, market, end], stops: [
            west,
            stop("Geary & 25th Ave", Grid.twentyFifthAve, Grid.geary),
            stop("Park Presidio", Grid.parkPresidio, Grid.geary),
            stop("Geary & Arguello", Grid.arguello, Grid.geary),
            stop("Divisadero & Geary", Grid.divisadero, Grid.geary, .transfer),
            stop("Japantown", Grid.fillmore, Grid.geary, .transfer),
            stop("Van Ness & Geary", Grid.vanNess, Grid.geary),
            stop("Market & Kearny", market),
            stop("Transit Center", end, .terminal),
        ])
    }
}
