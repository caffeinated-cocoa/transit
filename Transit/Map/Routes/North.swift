import CoreGraphics

extension Schematic {
    /// Downtown and the northern waterfront.
    static let north: [String: Drawing] = [
        "19": Drawing(
            vertices: [
                point(Grid.polk, 112),
                Grid.across(Grid.seventhSt, x: Grid.polk),
                Grid.across(Grid.seventhSt, x: Grid.rhodeIsland),
                point(Grid.rhodeIsland, Grid.cesarChavez),
                point(552, Grid.cesarChavez),
                point(580, 568),
            ],
            stops: [
                stop("Beach & Polk", Grid.polk, 112, .terminal),
                stop("Polk & Union", Grid.polk, Grid.union, .transfer),
                stop("8th & Market", Grid.corner(710, Grid.seventhSt), .transfer),
                stop("8th & Mission", Grid.corner(Grid.mission, Grid.seventhSt)),
                stop("16th & Rhode Island", Grid.rhodeIsland, Grid.sixteenth),
                stop("20th & Rhode Island", Grid.rhodeIsland, Grid.twentieth),
                stop("Cesar Chavez", Grid.rhodeIsland, Grid.cesarChavez),
                stop("Evans & Phelps", 540, Grid.cesarChavez),
                stop("Hunters Point", 580, 568, .terminal),
            ]
        ),
        "25": Drawing(
            vertices: [
                point(484, 210), point(506, 232), point(574, 232),
                point(606, 200), point(606, 152),
            ],
            stops: [
                stop("Transit Center", 484, 210, .terminal),
                stop("Rincon Hill", 574, 232),
                stop("Treasure Island", 606, 152, .terminal),
            ]
        ),
        "30": Drawing(
            vertices: [
                caltrainPoint, fourthAndStockton,
                Grid.across(Grid.columbus, x: Grid.stockton),
                Grid.across(Grid.columbus, y: Grid.northPoint),
                point(338, Grid.chestnut),
                point(Grid.divisadero, Grid.chestnut),
                point(Grid.divisadero, Grid.bay),
                point(212, Grid.bay),
            ],
            stops: caltrainStops + [
                stop("North Beach", Grid.across(Grid.columbus, y: 134)),
                stop("Chestnut & Fillmore", Grid.fillmore, Grid.chestnut),
                stop("Crissy Field", 212, Grid.bay, .terminal),
            ]
        ),
        "45": Drawing(
            vertices: [
                caltrainPoint, fourthAndStockton,
                point(Grid.stockton, Grid.union),
                point(lyon, Grid.union),
            ],
            stops: caltrainStops + [
                stop("Polk & Union", Grid.polk, Grid.union, .transfer),
                stop("Cow Hollow", Grid.fillmore, Grid.union),
                stop("Presidio", lyon, Grid.union, .terminal),
            ]
        ),
    ]

    /// Lyon Street; not in Grid. Between Masonic and Divisadero.
    private static let lyon: CGFloat = 259

    /// The 30 and 45 leave the Caltrain together, on 4th Street and then Stockton.
    private static let caltrainPoint = Grid.corner(Grid.townsend, Grid.fourthSt)
    private static let fourthAndStockton = Grid.across(Grid.fourthSt, x: Grid.stockton)
    private static let caltrainStops: [MapStop] = [
        stop("4th & King", caltrainPoint, .terminal),
        stop("Yerba Buena", 490, 285),
        stop("Powell", 470.6, 265.6, .transfer),
        stop("Chinatown", 432, 182, .transfer),
    ]
}
