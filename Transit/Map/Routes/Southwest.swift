import CoreGraphics

extension Schematic {
    /// West Portal, Monterey, Lake Merced and Stonestown.
    static let southwest: [String: Drawing] = [
        "23": Drawing(
            vertices: [
                point(50, Grid.silver), point(480, Grid.silver), point(520, 560),
            ],
            stops: [
                stop("SF Zoo", 50, Grid.silver, .terminal),
                stop("Sloat & Skyline", 80, Grid.silver),
                stop("Monterey", 250, Grid.silver),
                stop("Glen Park", 325, Grid.silver, .transfer),
                stop("Crescent & Folsom", 424, Grid.silver),
                stop("Silver & Bayshore", 474, Grid.silver, .transfer),
                stop("Palou", 520, 560, .terminal),
            ]
        ),
        "43": Drawing(
            vertices: [
                point(310, 135), point(280, Grid.lombard), point(Grid.masonic, Grid.lombard),
                point(Grid.masonic, 306), point(Grid.stanyan, 324),
                point(Grid.stanyan, 575), point(298, Grid.geneva), point(330, Grid.geneva),
            ],
            stops: [
                stop("Marina", 310, 135, .terminal),
                stop("Lombard & Presidio", Grid.masonic, Grid.lombard),
                stop("Masonic & Geary", Grid.masonic, Grid.geary),
                stop("Masonic & Haight", Grid.masonic, Grid.haight),
                stop("Parnassus", Grid.stanyan, 370),
                stop("Forest Hill", Grid.stanyan, 481, .transfer),
                stop("Monterey", 250, Grid.silver),
                stop("City College", 266, Grid.ocean, .transfer),
                stop("Excelsior", 330, Grid.geneva, .terminal),
            ]
        ),
        "57": Drawing(
            vertices: [
                // Beside the K, L and M, as far as 19th Avenue.
                Grid.along(Grid.marketBuses, y: 512), Grid.along(Grid.marketBuses, x: 120), point(120, 650), point(138, 668), point(240, 668), point(266, 694),
            ],
            stops: [
                stop("West Portal", 182, 512, .terminal),
                stop("St. Francis Circle", 150, 544, .local),
                stop("Stonestown", 120, Grid.silver, .transfer),
                stop("Parkmerced", 129, 659, .local),
                stop("Brotherhood Way", 170, 668, .local),
                stop("Daly City", 266, 694, .terminal),
            ]
        ),
        "58": Drawing(
            vertices: [
                point(120, Grid.silver), point(50, Grid.silver), point(50, 650),
                point(68, 668), point(240, 668), point(266, 694),
            ],
            stops: [
                stop("Stonestown", 120, Grid.silver, .terminal),
                stop("Sloat & Skyline", 80, Grid.silver),
                stop("Skyline Blvd", 50, 632, .local),
                stop("Lake Merced", 90, 668, .local),
                stop("Alemany", 196, 668, .local),
                stop("Daly City", 266, 694, .terminal),
            ]
        ),
    ]
}
