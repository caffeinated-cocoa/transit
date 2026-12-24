import CoreGraphics

extension Schematic {
    /// Cable cars, and the 39 to Coit Tower.
    static let cable: [String: Drawing] = [
        "CA": california,
        "PH": powellHyde,
        "PM": powellMason,
        "39": coit,
    ]

    /// Lombard east of Stockton, where the 39 runs. Grid.lombard is further west.
    private static let lombardEast: CGFloat = 134
    /// Coit Tower.
    private static let coitX: CGFloat = 450

    /// Powell from Market to Jackson, shared by the PH and PM. Its diagonal (x − y = 192)
    /// keeps 9 pt from the T's parallel diagonal.
    private static let powellTrunk = [
        Grid.corner(710, 192), Grid.across(192, x: Grid.powell), point(Grid.powell, Grid.jackson),
    ]
    private static let powellStops = [
        stop("Powell", Grid.corner(710, 192), .terminal),
        stop("Union Square", Grid.across(192, x: 438)),
        stop("Powell & California", Grid.powell, Grid.california, .transfer),
    ]

    /// Ends at Drumm, where California meets Market.
    private static let california = Drawing(
        vertices: points([(Grid.vanNess, Grid.california), (441, Grid.california)]),
        stops: [
            stop("Van Ness & California", Grid.vanNess, Grid.california, .terminal),
            stop("Hyde & California", Grid.hyde, Grid.california),
            stop("Powell & California", Grid.powell, Grid.california, .transfer),
            stop("California & Drumm", 441, Grid.california, .terminal),
        ]
    )

    private static let powellHyde = Drawing(
        vertices: powellTrunk + points([
            (Grid.hyde, Grid.jackson), (Grid.hyde, 142), (358, 99),
        ]),
        stops: powellStops + [
            stop("Jackson & Hyde", Grid.hyde, Grid.jackson),
            stop("Hyde & Lombard", Grid.hyde, Grid.lombard),
            stop("Hyde & Bay", Grid.across(259, y: Grid.bay)),
            stop("Hyde & Beach", 358, 99, .terminal),
        ]
    )

    private static let powellMason = Drawing(
        vertices: powellTrunk + points([
            (Grid.mason, Grid.jackson - 8), (Grid.mason, 144), (385, 113),
        ]),
        stops: powellStops + [
            stop("Mason & Broadway", Grid.mason, 179),
            stop("Mason & Union", Grid.mason, 161),
            stop("Columbus & Chestnut", Grid.across(Grid.columbus, y: 135)),
            stop("Taylor & Bay", Grid.across(Grid.columbus, y: 113), .terminal),
        ]
    )

    private static let coit = Drawing(
        vertices: points([(Grid.stockton, Grid.northPoint), (Grid.stockton, lombardEast), (coitX, lombardEast)]),
        stops: [
            stop("North Point", Grid.stockton, Grid.northPoint, .terminal),
            stop("Stockton & Lombard", Grid.stockton, lombardEast),
            stop("Coit Tower", coitX, lombardEast, .terminal),
        ]
    )
}
