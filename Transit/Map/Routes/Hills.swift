import CoreGraphics

extension Schematic {
    /// Over Twin Peaks and its neighbours.
    static let hills: [String: Drawing] = [
        "35": castro(),
        "36": forestHill(),
        "37": haight(),
        "52": excelsior(),
    ]

    /// 14th Street, meeting the N at Cole Valley.
    private static let fourteenth: CGFloat = 369

    private static func castro() -> Drawing {
        Drawing(vertices: points([(280, 430), (280, 520), (325, 565), (325, Grid.silver)]), stops: [
            stop("Castro", 280, 430, .terminal),
            stop("Eureka Valley", 280, 472),
            stop("Diamond & 24th", 288, 528),
            stop("Diamond & Duncan", 310, 550),
            stop("Glen Park", 325, Grid.silver, .terminal),
        ])
    }

    private static func forestHill() -> Drawing {
        Drawing(vertices: points([(229, 481), (229, Grid.silver), (334, Grid.silver), (380, 554)]), stops: [
            stop("Forest Hill", 229, 481, .terminal),
            stop("Teresita", 229, 530),
            stop("Miraloma Park", 229, 565),
            stop("Monterey", 250, Grid.silver),
            stop("Glen Park", 325, Grid.silver, .transfer),
            stop("30th & Mission", 354, 580),
            stop("Mission & Valencia", 380, 554, .terminal),
        ])
    }

    private static func haight() -> Drawing {
        Drawing(vertices: points([
            (Grid.masonic, Grid.haight), (Grid.masonic, fourteenth), (280, fourteenth), (280, 414), (250, 444), (250, 488),
        ]), stops: [
            stop("Haight & Masonic", Grid.masonic, Grid.haight, .terminal),
            stop("Cole Valley", Grid.masonic, fourteenth, .transfer),
            stop("14th & Castro", 280, fourteenth),
            stop("Corbett", 256, 438),
            stop("Twin Peaks", 250, 488, .terminal),
        ])
    }

    private static func excelsior() -> Drawing {
        Drawing(vertices: points([(229, 481), (248, 500), (300, 500), (300, 575), (374, 649)]), stops: [
            stop("Forest Hill", 229, 481, .terminal),
            stop("Portola", 255, 500),
            stop("Diamond Heights", 300, 530),
            stop("Glen Park", 325, Grid.silver, .transfer),
            stop("Mission & Excelsior", 356.5, 631.5),
            stop("Excelsior", 374, 649, .terminal),
        ])
    }
}
