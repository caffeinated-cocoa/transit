import CoreGraphics

extension Schematic {
    /// Down Bayshore and San Bruno, then west to City College.
    static let bayshore: [String: Drawing] = [
        "8": eight(),
        "8AX": eightAX(),
        "8BX": eightExpress(),
        "9": nine(rapid: false),
        "9R": nine(rapid: true),
    ]

    /// Visitacion Avenue below the freeway, through the Caltrain station and clear of Geneva (644) and the T's end (682).
    private static let visitacion: CGFloat = 668

    /// The 8's whole route: Stockton from North Point, the 4th Street diagonal,
    /// the freeway down Bayshore, then Visitacion and Geneva.
    private static let eightPath: [CGPoint] = [
        point(Grid.stockton, Grid.northPoint),
        Grid.across(Grid.fourthSt, y: Grid.california),
        Grid.across(Grid.fourthSt, x: Grid.bayshore),
        point(Grid.bayshore, visitacion),
        point(354, visitacion),
        point(330, Grid.geneva),
        point(280, Grid.geneva),
        point(280, Grid.ocean),
    ]

    private static func eight() -> Drawing {
        Drawing(vertices: eightPath, stops: [
            stop("North Point & Stockton", eightPath[0], .terminal),
            stop("Chinatown", Grid.stockton, 182, .transfer),
            stop("4th & Market", Grid.corner(Grid.marketBuses, Grid.fourthSt), .transfer),
            stop("Harrison & 6th", Grid.bayshore, 312),
            stop("Cesar Chavez", Grid.bayshore, Grid.cesarChavez),
            stop("Bayshore & Cortland", Grid.bayshore, Grid.cortland),
            stop("San Bruno & Silver", Grid.bayshore, Grid.silver),
            stop("Bayshore & Arleta", Grid.bayshore, visitacion),
            stop("Bayshore Caltrain", 440, visitacion, .transfer),
            stop("Visitacion Valley", 420, visitacion),
            stop("Geneva & Howth", 288, Grid.geneva),
            stop("City College", eightPath[7], .terminal),
        ])
    }

    /// The 8AX leaves the 8 at Chinatown and turns back at Visitacion Valley.
    private static func eightAX() -> Drawing {
        Drawing(vertices: [
            point(Grid.stockton, 182),
            eightPath[1],
            eightPath[2],
            eightPath[3],
            point(420, visitacion),
        ], stops: [
            stop("Chinatown", Grid.stockton, 182, .terminal),
            stop("4th & Market", Grid.corner(Grid.marketBuses, Grid.fourthSt), .transfer),
            stop("Harrison & 6th", Grid.bayshore, 312),
            stop("Cesar Chavez", Grid.bayshore, Grid.cesarChavez),
            stop("Bayshore & Cortland", Grid.bayshore, Grid.cortland),
            stop("San Bruno & Silver", Grid.bayshore, Grid.silver),
            stop("Bayshore & Arleta", Grid.bayshore, visitacion),
            stop("Bayshore Caltrain", 440, visitacion, .transfer),
            stop("Visitacion Valley", 420, visitacion, .terminal),
        ])
    }

    /// The 8BX runs the whole 8 route with fewer stops.
    private static func eightExpress() -> Drawing {
        Drawing(vertices: eightPath, stops: [
            stop("North Point & Stockton", eightPath[0], .terminal),
            stop("4th & Market", Grid.corner(Grid.marketBuses, Grid.fourthSt), .transfer),
            stop("Harrison & 6th", Grid.bayshore, 312),
            stop("Bayshore & Arleta", Grid.bayshore, visitacion, .transfer),
            stop("Bayshore Caltrain", 440, visitacion, .transfer),
            stop("Visitacion Valley", 420, visitacion),
            stop("Geneva & Howth", 288, Grid.geneva),
            stop("City College", eightPath[7], .terminal),
        ])
    }

    /// The 9 and 9R share one path: Market buses, 11th Street, Potrero, then Bayshore to Sunnydale.
    private static func nine(rapid: Bool) -> Drawing {
        let steuart = Grid.along(Grid.marketBuses, x: 511)
        let eleventh = Grid.corner(Grid.marketBuses, Grid.eleventhSt)
        let potrero = Grid.across(Grid.eleventhSt, x: Grid.potrero)
        let cesar = point(Grid.bayshore, Grid.cesarChavez)
        let corner = point(Grid.bayshore, visitacion)
        let mcLaren = point(396, visitacion)
        let vertices = [steuart, eleventh, potrero, point(Grid.potrero, 530), cesar, corner, mcLaren]

        let start = stop("Steuart & Market", steuart, .terminal)
        let market4th = stop("4th & Market", Grid.corner(Grid.marketBuses, Grid.fourthSt), .transfer)
        let twentyFourth = stop("Potrero & 24th", Grid.potrero, Grid.twentyFourth)
        let cesarStop = stop("Cesar Chavez", cesar)
        let arleta = stop("Bayshore & Arleta", Grid.bayshore, visitacion)
        let end = stop("McLaren School", mcLaren, .terminal)

        if rapid {
            return Drawing(vertices: vertices, stops: [start, market4th, twentyFourth, cesarStop, arleta, end])
        }
        return Drawing(vertices: vertices, stops: [
            start,
            market4th,
            stop("Hyde & Market", Grid.along(Grid.marketBuses, x: Grid.hyde)),
            stop("11th & Market", eleventh),
            stop("11th & Howard", Grid.across(Grid.eleventhSt, y: 340)),
            twentyFourth,
            cesarStop,
            stop("Bayshore & Cortland", Grid.bayshore, Grid.cortland),
            stop("San Bruno & Silver", Grid.bayshore, Grid.silver),
            arleta,
            end,
        ])
    }
}
