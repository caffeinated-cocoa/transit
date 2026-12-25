import CoreGraphics

extension Schematic {
    /// Overnight and early lines.
    static let owls: [String: Drawing] = [
        "90": owlBayshore(),
        "91": owlNineteenth(),
        "714": owlMission(),
        "LOWL": lowl(),
        "NOWL": nowl(),
    ]

    /// Along the Embarcadero, then Market by bus, Haight and Judah to Ocean Beach.
    private static func nowl() -> Drawing {
        let townsend = Grid.along(Grid.townsend, x: 508)
        let haight = Grid.along(Grid.marketBuses, y: Grid.haight)
        // Straight on past the Ferry Building, then onto the Market buses.
        let ferry = Grid.corner(Grid.marketBuses, 370)
        return Drawing(vertices: [townsend] + southWaterfront.reversed() + [
            ferry, haight,
            point(237, Grid.haight), point(237, 379), point(188, Grid.judah), point(48, Grid.judah),
        ], stops: [
            stop("4th & King", townsend, .terminal),
            stop("Oracle Park", 550, 306, .local),
            stop("Brannan", 561, 279, .local),
            stop("Folsom", 561, 245, .local),
            stop("Market & 7th", Grid.corner(Grid.marketBuses, Grid.seventhSt), .local),
            stop("Haight & Fillmore", Grid.fillmore, Grid.haight, .local),
            stop("Cole Valley", 247, 369, .local),
            stop("Judah & 19th", Grid.nineteenthAve, Grid.judah, .transfer),
            stop("Sunset Blvd", Grid.sunset, Grid.judah, .local),
            stop("Ocean Beach", 48, Grid.judah, .terminal),
        ])
    }

    /// Along the Wharf and Embarcadero, then beside the subway all the way to the L's Taraval.
    private static func lowl() -> Drawing {
        let market = Grid.along(Grid.marketBuses, x: 515)
        // Down from the F's waterfront, clear of its track, to the Market buses.
        let ferry = Grid.along(Grid.marketBuses, x: 526)
        return Drawing(vertices: northWaterfront + [
            ferry, Grid.along(Grid.marketBuses, y: Grid.taraval), point(66, Grid.taraval), point(50, 550), point(50, Grid.silver),
        ], stops: [
            stop("Fisherman’s Wharf", 370, 90, .terminal),
            stop("Pier 39", 428, 90, .local),
            stop("Pier 27", 502, 111, .local),
            stop("Ferry Building", market, .transfer),
            stop("Market & 7th", Grid.corner(Grid.marketBuses, Grid.seventhSt), .local),
            stop("Portola", 242, 452, .local),
            stop("West Portal", 182, 512, .transfer),
            stop("Taraval & 19th", Grid.nineteenthAve, 534, .local),
            stop("Taraval & Sunset", Grid.sunset, 534, .local),
            stop("Taraval & 46th", 50, 560, .local),
            stop("SF Zoo", 50, Grid.silver, .terminal),
        ])
    }

    /// Up 19th Avenue and Park Presidio, along Lombard, down the T's Fourth Street and 3rd, then west to West Portal.
    private static func owlNineteenth() -> Drawing {
        let lincoln = point(Grid.nineteenthAve, 372)
        return Drawing(vertices: [
            point(Grid.nineteenthAve, Grid.holloway), lincoln, point(Grid.parkPresidio, 340),
            point(Grid.parkPresidio, Grid.california), point(214, Grid.lombard),
            point(Grid.stockton, Grid.lombard), point(Grid.stockton, Grid.california),
            Grid.across(Grid.fourthSt, x: Grid.third), point(Grid.third, 500), point(520, 525),
            point(520, 590), point(466, Grid.geneva), point(268, Grid.geneva), point(224, Grid.silver),
            point(190, Grid.silver), point(190, 520),
        ], stops: [
            stop("SF State", Grid.nineteenthAve, Grid.holloway, .terminal),
            stop("Judah & 19th", Grid.nineteenthAve, Grid.judah, .transfer),
            stop("Park Presidio", Grid.parkPresidio, Grid.geary, .transfer),
            stop("Lombard", Grid.fillmore, Grid.lombard, .transfer),
            stop("Powell", 470.6, 265.6, .transfer),
            stop("Chase Center", Grid.third, 393, .transfer),
            stop("Dogpatch", Grid.third, 458, .local),
            stop("Cow Palace", 400, Grid.geneva, .local),
            stop("West Portal", 190, 520, .terminal),
        ])
    }

    /// Van Ness, then with the 9 down Potrero and Bayshore to Visitacion Valley.
    private static func owlBayshore() -> Drawing {
        return Drawing(vertices: [
            point(Grid.vanNess, 125), Grid.across(Grid.eleventhSt, x: Grid.vanNess), Grid.across(Grid.eleventhSt, x: Grid.potrero),
            point(Grid.potrero, 530), point(Grid.bayshore, Grid.cesarChavez), point(Grid.bayshore, 628),
        ], stops: [
            stop("Van Ness & North Point", Grid.vanNess, 125, .terminal),
            stop("Van Ness & Union", Grid.vanNess, Grid.union, .local),
            stop("Van Ness & Sutter", Grid.vanNess, 242, .local),
            stop("Potrero & 24th", Grid.potrero, Grid.twentyFourth, .local),
            stop("Cesar Chavez", Grid.bayshore, Grid.cesarChavez, .local),
            stop("Visitacion Valley", Grid.bayshore, 628, .terminal),
        ])
    }

    /// The Mission's course from downtown to Daly City, the same as the 14R.
    private static func owlMission() -> Drawing {
        let downtown = Grid.along(Grid.mission, x: 530)
        return Drawing(vertices: [
            downtown, Grid.along(Grid.mission, x: 420), point(420, 568), point(294, 694),
        ], stops: [
            stop("Steuart & Mission", downtown, .terminal),
            stop("Mission & 8th", Grid.corner(Grid.mission, Grid.eighthSt), .transfer),
            stop("16th & Mission", 420, Grid.sixteenth, .transfer),
            stop("24th & Mission", 420, 520, .local),
            stop("Mission & 30th", 410, 578, .local),
            stop("Mission & Geneva", 346, 642, .local),
            stop("Daly City", 294, 694, .terminal),
        ])
    }
}
