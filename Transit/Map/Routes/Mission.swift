import CoreGraphics

extension Schematic {
    /// Across the Mission and Potrero Hill.
    static let mission: [String: Drawing] = [
        "12": Drawing(vertices: [
            point(Grid.vanNess, Grid.jackson), point(Grid.vanNess, Grid.pacific),
            point(Grid.sansome, Grid.pacific), point(Grid.sansome, Grid.clay),
            point(spear, Grid.clay), Grid.along(Grid.folsom, x: spear),
            Grid.along(Grid.folsom, x: Grid.folsomSouth), point(Grid.folsomSouth, Grid.cesarChavez),
            point(valencia, Grid.cesarChavez),
        ], stops: [
            stop("Van Ness & Jackson", Grid.vanNess, Grid.jackson, .terminal),
            stop("Pacific & Polk", Grid.polk, Grid.pacific),
            stop("Pacific & Powell", Grid.powell, Grid.pacific),
            stop("Clay & Sansome", Grid.sansome, Grid.clay),
            stop("Folsom & 11th", Grid.along(Grid.folsom, x: Grid.folsomSouth)),
            stop("24th & Folsom", Grid.folsomSouth, Grid.twentyFourth),
            stop("Cesar Chavez & Folsom", Grid.folsomSouth, Grid.cesarChavez),
            stop("Valencia", valencia, Grid.cesarChavez, .terminal),
        ]),
        "27": Drawing(vertices: [
            point(Grid.vanNess, Grid.jackson), point(Grid.leavenworth, Grid.jackson),
            Grid.across(Grid.seventhSt, x: Grid.leavenworth), Grid.across(Grid.seventhSt, x: Grid.bryantSouth),
            point(Grid.bryantSouth, Grid.twentyFourth), point(missionSouth, Grid.twentyFourth),
        ], stops: [
            stop("Van Ness & Jackson", Grid.vanNess, Grid.jackson, .terminal),
            stop("Leavenworth & Jackson", Grid.leavenworth, Grid.jackson),
            stop("7th & Market", Grid.corner(Grid.marketBuses, Grid.seventhSt), .transfer),
            stop("Bryant & 11th", Grid.along(Grid.harrison, x: Grid.bryantSouth)),
            stop("16th & Bryant", Grid.bryantSouth, Grid.sixteenth),
            stop("20th & Bryant", Grid.bryantSouth, Grid.twentieth),
            stop("24th & Mission", missionSouth, Grid.twentyFourth, .terminal),
        ]),
        "33": Drawing(vertices: [
            point(Grid.arguello, Grid.california), point(Grid.arguello, 286), point(Grid.stanyan, Grid.haight),
            point(clayton, Grid.haight), point(clayton, Grid.eighteenth),
            point(missionNorth, Grid.eighteenth), point(missionNorth, Grid.sixteenth),
            point(Grid.potrero, Grid.sixteenth), point(Grid.potrero, twentyFifth),
        ], stops: [
            stop("Arguello & California", Grid.arguello, Grid.california, .terminal),
            stop("Geary & Arguello", Grid.arguello, Grid.geary),
            stop("Arguello & Fulton", Grid.arguello, 280),
            stop("Haight & Clayton", clayton, Grid.haight),
            stop("Clayton & Twin Peaks", clayton, 436),
            stop("18th & Castro", Grid.divisadero, Grid.eighteenth, .transfer),
            stop("16th & Mission", missionNorth, Grid.sixteenth, .transfer),
            stop("16th & Bryant", Grid.bryantSouth, Grid.sixteenth),
            stop("SF General", Grid.potrero, 506),
            stop("25th & Potrero", Grid.potrero, twentyFifth, .terminal),
        ]),
        "55": Drawing(vertices: [
            point(missionNorth, Grid.sixteenth), point(connecticut, Grid.sixteenth),
            point(connecticut, Grid.twentieth), point(pennsylvania, Grid.twentieth),
        ], stops: [
            stop("16th & Mission", missionNorth, Grid.sixteenth, .terminal),
            stop("16th & Shotwell", 418, Grid.sixteenth),
            stop("16th & Bryant", Grid.bryantSouth, Grid.sixteenth),
            stop("Potrero", 462, Grid.sixteenth),
            stop("18th & Connecticut", connecticut, Grid.eighteenth),
            stop("20th & Pennsylvania", pennsylvania, Grid.twentieth, .terminal),
        ]),
    ]

    /// Mission south of 13th, as the 14 draws it.
    private static let missionSouth: CGFloat = 420
    /// Mission at 16th and 18th, where the 22 stops.
    private static let missionNorth: CGFloat = 400
    /// Valencia, a little east of Van Ness, at its terminal only.
    private static let valencia: CGFloat = 390
    /// Spear, at the Embarcadero end of Folsom.
    private static let spear: CGFloat = 520
    /// Clayton, between Masonic and Divisadero.
    private static let clayton: CGFloat = 260
    /// 25th Street, at the 33's terminal only.
    private static let twentyFifth: CGFloat = 530
    /// Connecticut, between Rhode Island and Third.
    private static let connecticut: CGFloat = 495
    /// Pennsylvania, at the 55's terminal only.
    private static let pennsylvania: CGFloat = 522
}
