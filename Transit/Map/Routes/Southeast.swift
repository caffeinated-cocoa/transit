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
            stop("Chase Center", Grid.third, 425, .transfer),
            stop("Dogpatch", Grid.third, 458),
            stop("Marin", Grid.third, 488, .local),
            stop("Palou", 520, 560, .local),
            stop("Williams", 520, 588, .terminal),
        ])
    }

    private static func geneva() -> Drawing {
        let y = Grid.geneva
        return Drawing(vertices: [
            point(266, 694),
            point(266, y),
            point(330, y),
            point(346, 628),
            point(420, 628),
            point(460, 588),
            point(520, 588),
            point(520, 560),
            point(538, 542),
        ], stops: [
            stop("Daly City", 266, 694, .terminal),
            stop("Balboa Park", 266, y, .transfer),
            stop("Geneva & Mission", 338, 636),
            stop("Excelsior", 365, 628),
            stop("University & Bacon", 420, 628),
            stop("Phelps & Williams", 490, 588),
            stop("Williams", 520, 588, .local),
            stop("Hunters Point", 538, 542, .terminal),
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
            point(420, 520),
            point(Grid.folsomSouth, Grid.twentyFourth),
            point(Grid.folsomSouth, 556),
            point(456, 580),
            point(436, Grid.silver),
            point(410, Grid.silver),
        ], stops: [
            stop("24th & Mission", 420, 520, .terminal),
            stop("Folsom & Cesar Chavez", Grid.folsomSouth, Grid.cesarChavez),
            stop("Bernal Heights", 456, 580),
            stop("Crescent & Ellsworth", 410, Grid.silver, .terminal),
        ])
    }
}
