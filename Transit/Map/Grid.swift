import CoreGraphics

/// Where each street runs on the diagram. Lines on the same street use the same
/// coordinates, so they meet exactly instead of nearly.
enum Grid {
    // East–west streets, by y, north to south.
    static let beach: CGFloat = 95
    static let northPoint: CGFloat = 108
    static let bay: CGFloat = 122
    static let chestnut: CGFloat = 150
    static let lombard: CGFloat = 165
    static let union: CGFloat = 180
    static let pacific: CGFloat = 192
    static let jackson: CGFloat = 205
    /// Clay and Sacramento, a block apart, one for each direction.
    static let clay: CGFloat = 216
    static let california: CGFloat = 227
    /// Sutter and Post.
    static let sutter: CGFloat = 238
    /// Geary, and O'Farrell downtown.
    static let geary: CGFloat = 250
    /// McAllister, and Turk and Eddy.
    static let mcAllister: CGFloat = 264
    static let hayes: CGFloat = 275
    static let haight: CGFloat = 300
    /// Balboa and Turk in the Richmond.
    static let balboa: CGFloat = 290
    /// Along the north edge of Golden Gate Park.
    static let fulton: CGFloat = 330
    /// Along the south edge of Golden Gate Park.
    static let lincoln: CGFloat = 398
    /// Just above Castro Station, which is at 17th.
    static let sixteenth: CGFloat = 414
    static let judah: CGFloat = 428
    static let lawton: CGFloat = 454
    static let eighteenth: CGFloat = 456
    static let noriega: CGFloat = 480
    static let twentieth: CGFloat = 494
    static let quintara: CGFloat = 508
    static let twentyFourth: CGFloat = 520
    static let taraval: CGFloat = 534
    static let cesarChavez: CGFloat = 540
    static let vicente: CGFloat = 550
    static let monterey: CGFloat = 575
    /// 30th Street and Cortland Avenue.
    static let cortland: CGFloat = 580
    /// Sloat, Monterey and Silver, in one straight run from the zoo to Bayview.
    static let silver: CGFloat = 600
    /// Holloway, Ocean past City College, and Mansell.
    static let holloway: CGFloat = 621
    static let ocean: CGFloat = 612
    static let geneva: CGFloat = 644

    // North–south streets, by x, west to east.
    /// La Playa, 48th and 46th Avenues.
    static let fortySixth: CGFloat = 50
    static let sunset: CGFloat = 95
    static let twentyFifthAve: CGFloat = 102
    static let nineteenthAve: CGFloat = 120
    /// 14th Avenue and Park Presidio.
    static let parkPresidio: CGFloat = 152
    /// 6th to 9th Avenues.
    static let eighthAve: CGFloat = 184
    static let arguello: CGFloat = 215
    static let stanyan: CGFloat = 229
    static let masonic: CGFloat = 247
    static let divisadero: CGFloat = 269
    static let fillmore: CGFloat = 310
    static let church: CGFloat = 345
    static let vanNess: CGFloat = 380
    /// Polk and Larkin.
    static let polk: CGFloat = 391
    static let hyde: CGFloat = 401
    /// Leavenworth and Jones.
    static let leavenworth: CGFloat = 409
    /// Mason and Taylor.
    static let mason: CGFloat = 416
    static let powell: CGFloat = 424
    static let stockton: CGFloat = 432
    static let kearny: CGFloat = 448
    static let sansome: CGFloat = 466
    /// Folsom in the Mission.
    static let folsomSouth: CGFloat = 432
    /// Bryant and Harrison in the Mission.
    static let bryantSouth: CGFloat = 445
    static let potrero: CGFloat = 460
    /// San Bruno Avenue and Bayshore Boulevard.
    static let bayshore: CGFloat = 470
    /// Rhode Island and De Haro.
    static let rhodeIsland: CGFloat = 484
    static let third: CGFloat = 545

    // Streets parallel to Market, by x + y.
    /// Buses on Market, between the F and the subway.
    static let marketBuses: CGFloat = 694
    /// Mission downtown. South of 13th it runs down x = 420, then southwest along x + y = 988.
    static let mission: CGFloat = 768
    static let folsom: CGFloat = 790
    static let harrison: CGFloat = 812
    static let bryant: CGFloat = 834
    static let townsend: CGFloat = 856

    // Streets perpendicular to Market, by x − y.
    static let columbus: CGFloat = 272
    /// 3rd and 4th Streets, with the T.
    static let fourthSt: CGFloat = 205
    static let fifthSt: CGFloat = 183
    static let seventhSt: CGFloat = 139
    static let eighthSt: CGFloat = 117
    static let eleventhSt: CGFloat = 75

    /// On a street parallel to Market.
    static func along(_ sum: CGFloat, x: CGFloat) -> CGPoint { point(x, sum - x) }
    static func along(_ sum: CGFloat, y: CGFloat) -> CGPoint { point(sum - y, y) }
    /// On a street perpendicular to Market.
    static func across(_ difference: CGFloat, x: CGFloat) -> CGPoint { point(x, x - difference) }
    static func across(_ difference: CGFloat, y: CGFloat) -> CGPoint { point(difference + y, y) }
    /// Where a street parallel to Market meets a perpendicular one.
    static func corner(_ sum: CGFloat, _ difference: CGFloat) -> CGPoint {
        point((sum + difference) / 2, (sum - difference) / 2)
    }
}
