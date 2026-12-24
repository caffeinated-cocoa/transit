import CoreGraphics

extension Schematic {
    /// Through the Sunset.
    static let sunset: [String: Drawing] = [
        "6": hayesParnassus(),
        "7": haightLincoln(),
        "48": twentyFourth(),
        "66": lawtonSixteenth(),
    ]

    /// 16th Avenue and 30th Avenue, between 19th and Park Presidio.
    private static let sixteenthAve: CGFloat = 136
    private static let thirtiethAve: CGFloat = 111

    private static func hayesParnassus() -> Drawing {
        let hayes = Grid.hayes
        let end = point(sixteenthAve, Grid.quintara)
        return Drawing(vertices: [
            point(Grid.hyde, hayes), point(Grid.masonic, hayes), point(Grid.masonic, 353),
            point(Grid.eighthAve, 416), point(Grid.eighthAve, Grid.quintara), end,
        ], stops: [
            stop("Hyde & Grove", Grid.hyde, hayes, .terminal),
            stop("Van Ness & Hayes", Grid.vanNess, hayes),
            stop("Fillmore & Hayes", Grid.fillmore, hayes),
            stop("Divisadero & Hayes", Grid.divisadero, hayes),
            stop("Haight & Masonic", Grid.masonic, Grid.haight, .transfer),
            stop("9th & Lawton", Grid.eighthAve, Grid.lawton),
            stop("Noriega & 9th", Grid.eighthAve, Grid.noriega),
            stop("10th & Quintara", Grid.eighthAve, Grid.quintara),
            stop("14th & Quintara", end, .terminal),
        ])
    }

    private static func haightLincoln() -> Drawing {
        let transit = Grid.along(Grid.marketBuses, x: 484)
        let corner = Grid.along(Grid.marketBuses, y: Grid.haight)
        let end = point(Grid.fortySixth, Grid.noriega)
        return Drawing(vertices: [
            transit, corner, point(Grid.stanyan, Grid.haight), point(Grid.stanyan, 338),
            point(169, Grid.lincoln), point(Grid.nineteenthAve, Grid.lincoln),
            point(Grid.nineteenthAve, Grid.noriega), end,
        ], stops: [
            stop("Transit Center", transit, .terminal),
            stop("Market & 6th", Grid.along(Grid.marketBuses, x: 440)),
            stop("Market & Van Ness", corner, .transfer),
            stop("Haight & Fillmore", Grid.fillmore, Grid.haight),
            stop("Divisadero & Haight", Grid.divisadero, Grid.haight, .transfer),
            stop("Haight & Masonic", Grid.masonic, Grid.haight, .transfer),
            stop("Frederick & Stanyan", Grid.stanyan, 338),
            stop("19th & Lincoln", Grid.nineteenthAve, Grid.lincoln),
            stop("Judah & 19th", Grid.nineteenthAve, Grid.judah, .transfer),
            stop("Noriega & Sunset", Grid.sunset, Grid.noriega),
            stop("Noriega & 48th", end, .terminal),
        ])
    }

    private static func twentyFourth() -> Drawing {
        let east = point(505, Grid.twentyFourth)
        let bend = point(170, Grid.twentyFourth)
        let turn = point(158, Grid.quintara)
        let end = point(Grid.fortySixth, Grid.quintara)
        return Drawing(vertices: [east, bend, turn, end], stops: [
            stop("22nd Street", east, .terminal),
            stop("24th & Potrero", 460, Grid.twentyFourth),
            stop("24th & Mission", 400, Grid.twentyFourth, .transfer),
            stop("24th & Noe", 307, Grid.twentyFourth),
            stop("West Portal", 190, Grid.twentyFourth, .transfer),
            stop("19th & Quintara", Grid.nineteenthAve, Grid.quintara),
            stop("Quintara & Sunset", Grid.sunset, Grid.quintara),
            stop("Rivera & 48th", end, .terminal),
        ])
    }

    private static func lawtonSixteenth() -> Drawing {
        let start = point(Grid.eighthAve, Grid.judah)
        return Drawing(vertices: [
            start, point(Grid.eighthAve, Grid.lawton), point(sixteenthAve, Grid.lawton),
            point(sixteenthAve, Grid.quintara), point(thirtiethAve, Grid.quintara),
            point(thirtiethAve, Grid.vicente),
        ], stops: [
            stop("Inner Sunset", start, .terminal),
            stop("9th & Lawton", Grid.eighthAve, Grid.lawton),
            stop("16th & Lawton", sixteenthAve, Grid.lawton),
            stop("16th & Noriega", sixteenthAve, Grid.noriega),
            stop("19th & Quintara", Grid.nineteenthAve, Grid.quintara),
            stop("Parkside", thirtiethAve, Grid.vicente, .terminal),
        ])
    }
}
