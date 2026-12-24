import CoreGraphics

extension Schematic {
    /// Across Golden Gate Park.
    static let park: [String: Drawing] = [
        "18": legionOfHonor(),
        "28": twentyEight(rapid: false),
        "28R": twentyEight(rapid: true),
        "29": presidio(),
        "44": richmondToBayview(),
    ]

    /// 33rd Avenue, between the Richmond and the Legion of Honor.
    private static let thirtyThird: CGFloat = 86
    /// Holloway Avenue, along the south edge of San Francisco State.
    private static let holloway: CGFloat = 636
    /// Ocean Avenue, past City College and east toward Bayview.
    private static let oceanAve: CGFloat = 620

    /// Shared by the 28 and 28R, from Daly City up 19th Avenue and across the park.
    /// Junipero Serra runs at y = 668, as on the M.
    private static let southern = [
        point(266, 694), point(240, 668), point(152, 668), point(Grid.nineteenthAve, holloway),
        point(Grid.nineteenthAve, 372), point(Grid.parkPresidio, 340),
    ]

    private static func twentyEight(rapid: Bool) -> Drawing {
        if rapid {
            return Drawing(vertices: southern + points([(152, 227), (184, 227)]), stops: [
                stop("Daly City", 266, 694, .terminal),
                stop("19th & Holloway", Grid.nineteenthAve, holloway, .transfer),
                stop("Taraval & 19th", Grid.nineteenthAve, 534),
                stop("Judah & 19th", Grid.nineteenthAve, 428),
                stop("Golden Gate Park", 136, 356),
                stop("California & 7th", 184, 227, .terminal),
            ])
        }
        let north = points([
            (Grid.powell, Grid.northPoint), (392, Grid.northPoint), (Grid.vanNess, 120), (Grid.vanNess, Grid.lombard),
            (220, Grid.lombard), (166, 111), (Grid.parkPresidio, 125), (Grid.parkPresidio, 340),
        ])
        return Drawing(vertices: north + southern.reversed().dropFirst(), stops: [
            stop("Powell & Beach", Grid.powell, Grid.northPoint, .terminal),
            stop("Van Ness & Chestnut", Grid.vanNess, Grid.chestnut),
            stop("Lombard", 310, Grid.lombard, .transfer),
            stop("Golden Gate Bridge", 166, 111),
            stop("Park Presidio", Grid.parkPresidio, Grid.geary),
            stop("Golden Gate Park", 136, 356),
            stop("19th & Lincoln", Grid.nineteenthAve, 398),
            stop("Judah & 19th", Grid.nineteenthAve, 428),
            stop("Taraval & 19th", Grid.nineteenthAve, 534),
            stop("19th & Holloway", Grid.nineteenthAve, holloway, .transfer),
            stop("Daly City", 266, 694, .terminal),
        ])
    }

    private static func presidio() -> Drawing {
        let north = points([(119, 186), (102, 203), (102, 398), (95, 405), (95, 594)])
        let south = points([
            (120, holloway), (252, holloway), (268, oceanAve), (310, oceanAve), (326, holloway),
            (440, holloway), (456, oceanAve), (512, oceanAve),
        ])
        return Drawing(vertices: north + [point(120, 619)] + south, stops: [
            stop("Presidio", 119, 186, .terminal),
            stop("Lincoln & 25th", 102, 398, .local),
            stop("Sunset Blvd", Grid.sunset, 428),
            stop("Taraval & Sunset", Grid.sunset, 534),
            stop("19th & Holloway", Grid.nineteenthAve, holloway, .transfer),
            stop("Balboa Park", 296, oceanAve, .transfer),
            stop("Mansell & Bayshore", 440, holloway),
            stop("Bayview", 512, oceanAve, .terminal),
        ])
    }

    private static func legionOfHonor() -> Drawing {
        let vertices = points([
            (75, 232), (thirtyThird, 232), (thirtyThird, Grid.balboa), (Grid.fortySixth, Grid.balboa),
            (Grid.fortySixth, Grid.sloat), (98, Grid.sloat), (120, 606),
        ])
        return Drawing(vertices: vertices, stops: [
            stop("Legion of Honor", 75, 232, .terminal),
            stop("Geary & 33rd", thirtyThird, Grid.geary),
            stop("33rd & Balboa", thirtyThird, Grid.balboa),
            stop("Balboa & 46th", Grid.fortySixth, Grid.balboa),
            stop("Lincoln & 46th", Grid.fortySixth, Grid.lincoln),
            stop("Judah & 46th", Grid.fortySixth, Grid.judah),
            stop("Taraval & 46th", Grid.fortySixth, 560),
            stop("Sloat & 46th", Grid.fortySixth, Grid.sloat),
            stop("Stonestown", 120, 606, .terminal),
        ])
    }

    private static func richmondToBayview() -> Drawing {
        let vertices = points([
            (Grid.eighthAve, Grid.california), (Grid.eighthAve, 455), (214, 485), (240, 485),
            (258, 503), (258, 550), (308, Grid.silver), (480, Grid.silver), (500, 580), (500, 560), (520, 560), (536, 544),
        ])
        return Drawing(vertices: vertices, stops: [
            stop("California & 6th", Grid.eighthAve, Grid.california, .terminal),
            stop("Academy of Sciences", Grid.eighthAve, 364),
            stop("Inner Sunset", Grid.eighthAve, Grid.judah, .transfer),
            stop("Forest Hill", 225, 485, .transfer),
            stop("Glen Park", 325, Grid.silver, .transfer),
            stop("Mission & Silver", 388, Grid.silver),
            stop("Silver & Bayshore", 474, Grid.silver, .transfer),
            stop("Palou & 3rd", 520, 560),
            stop("Hudson & 3rd", 536, 544, .terminal),
        ])
    }
}
