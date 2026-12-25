import CoreGraphics

extension Schematic {
    /// Bernal Heights, the Excelsior and Bayview.
    static let southeast: [String: Drawing] = [
        "15": thirdStreetExpress(),
        "54": geneva(),
        "56": visitacion(),
        "67": bernal(),
    ]

    /// Leland Avenue, south of the Sunnydale and Caltrain termini.
    private static let leland: CGFloat = 690

    private static func thirdStreetExpress() -> Drawing {
        // Up 4th Street's diagonal and 3rd Street, sharing the T's track.
        Drawing(vertices: [
            point(Grid.sansome, Grid.sutter),
            Grid.across(Grid.fourthSt, x: Grid.sansome),
            Grid.across(Grid.fourthSt, y: 340),
            point(Grid.third, 500),
            point(520, 525),
            point(520, 588),
        ], stops: [
            stop("Sutter & Sansome", Grid.sansome, Grid.sutter, .terminal),
            stop("Powell", 470.6, 265.6, .transfer),
            stop("Yerba Buena", 490, 285),
            stop("4th & King", 530.5, 325.5, .transfer),
            stop("Mission Rock", Grid.third, 372),
            stop("Chase Center", Grid.third, 393, .transfer),
            stop("Dogpatch", Grid.third, 458),
            stop("Marin", Grid.third, 488, .local),
            stop("Palou", 520, 560, .local),
            stop("Williams", 520, 588, .terminal),
        ])
    }

    private static func geneva() -> Drawing {
        let y = Grid.holloway
        return Drawing(vertices: [
            point(266, 694),
            // Beside BART, then along the 29 to the T.
            point(266 + 694 - y, y),
            point(520 + 590 - y, y),
            point(520, 590),
            point(520, 560),
            point(547, 533),
        ], stops: [
            stop("Daly City", 266, 694, .terminal),
            stop("Balboa Park", 321.5, 638.5, .transfer),
            stop("Geneva & Mission", 368, y),
            stop("Excelsior", 394, y),
            stop("University & Bacon", 424, y),
            stop("Phelps & Williams", 500, 610),
            stop("Williams", 520, 588, .local),
            stop("Hunters Point", 547, 533, .terminal),
        ])
    }

    private static func visitacion() -> Drawing {
        Drawing(vertices: [
            point(424, 652),
            point(424, leland),
            point(505, leland),
        ], stops: [
            stop("Visitacion Valley", 424, 652, .terminal),
            stop("Bayshore & Arleta", 464, leland),
            stop("Executive Park", 505, leland, .terminal),
        ])
    }

    private static func bernal() -> Drawing {
        Drawing(vertices: [
            point(Grid.folsomSouth, Grid.twentyFourth),
            point(Grid.folsomSouth, 578),
            point(410, Grid.silver),
        ], stops: [
            stop("24th & Mission", Grid.folsomSouth, Grid.twentyFourth, .terminal),
            stop("Folsom & Cesar Chavez", Grid.folsomSouth, Grid.cesarChavez),
            stop("Bernal Heights", Grid.folsomSouth, 562),
            stop("Crescent & Ellsworth", 410, Grid.silver, .terminal),
        ])
    }
}
