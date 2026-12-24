import CoreGraphics

extension Schematic {
    /// Over Twin Peaks and its neighbours.
    static let hills: [String: Drawing] = [
        "35": castro(),
        "36": forestHill(),
        "37": haight(),
        "52": excelsior(),
    ]

    /// Cole Street, Castro Street and 14th Street aren't in `Grid`.
    private static let cole: CGFloat = 237
    private static let fourteenth: CGFloat = 364
    private static let castroStreet: CGFloat = 281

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
        Drawing(vertices: points([(225, 485), (240, 500), (240, Grid.silver), (334, Grid.silver), (380, 554)]), stops: [
            stop("Forest Hill", 225, 485, .terminal),
            stop("Teresita", 240, 530),
            stop("Miraloma Park", 240, 565),
            stop("Monterey", 250, Grid.silver),
            stop("Glen Park", 325, Grid.silver, .transfer),
            stop("30th & Mission", 354, 580),
            stop("Mission & Valencia", 380, 554, .terminal),
        ])
    }

    private static func haight() -> Drawing {
        Drawing(vertices: points([(247, 300), (cole, 300), (cole, fourteenth), (castroStreet, fourteenth), (castroStreet, 379), (252, 408), (252, 486)]), stops: [
            stop("Haight & Masonic", 247, 300, .terminal),
            stop("Cole Valley", cole, fourteenth, .transfer),
            stop("14th & Castro", castroStreet, fourteenth),
            stop("Corbett", 252, 440),
            stop("Twin Peaks", 252, 486, .terminal),
        ])
    }

    private static func excelsior() -> Drawing {
        Drawing(vertices: points([(225, 485), (240, 500), (300, 500), (300, 575), (374, 649)]), stops: [
            stop("Forest Hill", 225, 485, .terminal),
            stop("Portola", 255, 500),
            stop("Diamond Heights", 300, 530),
            stop("Glen Park", 325, Grid.silver, .transfer),
            stop("Mission & Excelsior", 356.5, 631.5),
            stop("Excelsior", 374, 649, .terminal),
        ])
    }
}
