import CoreGraphics

extension Schematic {
    /// West Portal, Monterey, Lake Merced and Stonestown.
    static let southwest: [String: Drawing] = [
        "23": Drawing(
            vertices: [
                point(50, 592), point(58, Grid.sloat), point(152, Grid.sloat), point(168, Grid.silver),
                point(440, Grid.silver), point(460, Grid.cortland), point(490, Grid.cortland),
                point(510, 560), point(520, 560),
            ],
            stops: [
                stop("SF Zoo", 50, 592, .terminal),
                stop("Sloat & Skyline", 80, Grid.sloat),
                stop("Monterey", 250, Grid.silver),
                stop("Glen Park", 325, Grid.silver, .transfer),
                stop("Crescent & Folsom", 424, Grid.silver),
                stop("Bayshore", 478, Grid.cortland),
                stop("Palou", 520, 560, .terminal),
            ]
        ),
        "43": Drawing(
            vertices: [
                point(310, 135), point(280, Grid.lombard), point(Grid.masonic, Grid.lombard),
                point(Grid.masonic, Grid.haight), point(Grid.stanyan, Grid.haight),
                point(Grid.stanyan, 399), point(184, 444), point(225, 485),
                point(225, Grid.silver), point(259, Grid.silver),
                point(303, Grid.geneva), point(330, Grid.geneva),
            ],
            stops: [
                stop("Marina", 310, 135, .terminal),
                stop("Lombard & Presidio", Grid.masonic, Grid.lombard),
                stop("Masonic & Geary", Grid.masonic, Grid.geary),
                stop("Masonic & Haight", Grid.masonic, Grid.haight),
                stop("Parnassus", Grid.stanyan, 370),
                stop("Forest Hill", 225, 485, .transfer),
                stop("Monterey", 250, Grid.silver),
                stop("City College", 271, Grid.ocean, .transfer),
                stop("Excelsior", 330, Grid.geneva, .terminal),
            ]
        ),
        "57": Drawing(
            vertices: [
                point(190, 520), point(120, 590), point(120, 606), point(208, 694), point(266, 694),
            ],
            stops: [
                stop("West Portal", 190, 520, .terminal),
                stop("St. Francis Circle", 158, 552, .local),
                stop("Stonestown", 120, 606, .transfer),
                stop("Parkmerced", 150, 636, .local),
                stop("Brotherhood Way", 170, 656, .local),
                stop("Daly City", 266, 694, .terminal),
            ]
        ),
        "58": Drawing(
            vertices: [
                point(120, 606), point(98, 584), point(67, 584), point(67, 632),
                point(117, 682), point(196, 682), point(208, 694), point(266, 694),
            ],
            stops: [
                stop("Stonestown", 120, 606, .terminal),
                stop("Sloat & Skyline", 80, Grid.sloat),
                stop("Skyline Blvd", 67, 620, .local),
                stop("Lake Merced", 92, 657, .local),
                stop("Alemany", 196, 682, .local),
                stop("Daly City", 266, 694, .terminal),
            ]
        ),
    ]
}
