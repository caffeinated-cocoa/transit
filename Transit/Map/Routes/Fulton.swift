import CoreGraphics

extension Schematic {
    /// Fulton, Balboa and California: the rest of the Richmond.
    static let fulton: [String: Drawing] = [
        "1": california([
            stop("California & 14th", Grid.parkPresidio, Grid.california, .local),
            stop("California & Arguello", Grid.arguello, Grid.california, .local),
            stop("Presidio & California", 250, Grid.california, .transfer),
            stop("Fillmore & California", Grid.fillmore, Grid.california, .transfer),
            stop("Van Ness & Clay", Grid.vanNess, Grid.clay, .transfer),
            stop("Clay & Powell", Grid.powell, Grid.clay, .transfer),
        ]),
        "1X": california([
            stop("California & 14th", Grid.parkPresidio, Grid.california, .local),
            stop("California & Arguello", Grid.arguello, Grid.california, .local),
            stop("Presidio & California", 250, Grid.california, .transfer),
        ]),
        "2": Drawing(
            vertices: [
                point(250, Grid.california), point(261, Grid.sutter),
                Grid.along(Grid.marketBuses, y: Grid.sutter), Grid.along(Grid.marketBuses, x: 511),
            ],
            stops: [
                stop("Presidio & California", 250, Grid.california, .terminal),
                stop("Fillmore & Sutter", Grid.fillmore, Grid.sutter, .transfer),
                stop("Van Ness & Sutter", Grid.vanNess, Grid.sutter, .transfer),
                stop("Union Square", 424, Grid.sutter, .local),
                stop("Market & Sansome", Grid.along(Grid.marketBuses, y: Grid.sutter), .local),
                stop("Steuart & Market", Grid.along(Grid.marketBuses, x: 511), .terminal),
            ]
        ),
        "5": fultonLine([
            stop("Fulton & La Playa", Grid.fortySixth, Grid.fulton, .terminal),
            stop("Fulton & 14th", Grid.parkPresidio, Grid.fulton, .local),
            stop("Fulton & Stanyan", Grid.along(525, y: 304), .local),
            stop("Masonic & Fulton", Grid.along(525, x: Grid.masonic)),
            stop("Divis & McAllister", Grid.divisadero, Grid.mcAllister, .transfer),
            stop("Civic Center", Grid.along(Grid.marketBuses, y: Grid.mcAllister), .transfer),
            stop("Market & Kearny", Grid.along(Grid.marketBuses, y: Grid.geary), .local),
            stop("Transit Center", Grid.along(Grid.marketBuses, x: 484), .terminal),
        ]),
        "5R": fultonLine([
            stop("Fulton & La Playa", Grid.fortySixth, Grid.fulton, .terminal),
            stop("Fulton & 14th", Grid.parkPresidio, Grid.fulton, .local),
            stop("Masonic & Fulton", Grid.along(525, x: Grid.masonic)),
            stop("Divis & McAllister", Grid.divisadero, Grid.mcAllister, .transfer),
            stop("Civic Center", Grid.along(Grid.marketBuses, y: Grid.mcAllister), .transfer),
            stop("Market & Kearny", Grid.along(Grid.marketBuses, y: Grid.geary), .local),
            stop("Transit Center", Grid.along(Grid.marketBuses, x: 484), .terminal),
        ]),
        "31": Drawing(
            vertices: [
                point(Grid.fortySixth, Grid.balboa),
                Grid.along(505, y: Grid.balboa),
                Grid.along(505, y: Grid.mcAllister),
                Grid.along(Grid.marketBuses, y: Grid.mcAllister),
                Grid.corner(Grid.marketBuses, Grid.fourthSt),
            ],
            stops: [
                stop("Balboa & La Playa", Grid.fortySixth, Grid.balboa, .terminal),
                stop("Balboa & 25th", Grid.twentyFifthAve, Grid.balboa, .local),
                stop("Balboa & 14th", Grid.parkPresidio, Grid.balboa, .local),
                stop("Balboa & Arguello", Grid.arguello, Grid.balboa),
                stop("Turk & Masonic", Grid.masonic, Grid.mcAllister, .local),
                stop("Divis & McAllister", Grid.divisadero, Grid.mcAllister, .transfer),
                stop("Civic Center", Grid.along(Grid.marketBuses, y: Grid.mcAllister), .transfer),
                stop("Powell", Grid.corner(Grid.marketBuses, Grid.fourthSt), .terminal),
            ]
        ),
    ]

    /// California, then Clay and Sacramento as far as Drumm, just short of the F.
    private static func california(_ stops: [MapStop]) -> Drawing {
        let west = stop("Geary & 33rd Ave", 78, Grid.geary, .terminal)
        let east = stop("Clay & Drumm", 452, Grid.clay, .terminal)
        return Drawing(vertices: [
            west.point, point(101, Grid.california), point(324, Grid.california), point(335, Grid.clay), east.point,
        ], stops: [west] + stops + [east])
    }

    /// The 5 and 5R share Fulton, a diagonal through Masonic (x + y = 525),
    /// McAllister and the bus lane on Market, which runs along x + y = 694.
    private static func fultonLine(_ stops: [MapStop]) -> Drawing {
        Drawing(vertices: [
            point(Grid.fortySixth, Grid.fulton),
            Grid.along(525, y: Grid.fulton),
            Grid.along(525, y: Grid.mcAllister),
            Grid.along(Grid.marketBuses, y: Grid.mcAllister),
            Grid.along(Grid.marketBuses, x: 484),
        ], stops: stops)
    }
}
