import Foundation

extension Line {
    /// Where a pattern ends up, in the word or two a rider would use.
    func shortDestination(inbound: Bool) -> String {
        if let names = Self.shortDestinations[mode == "bart" ? "BART" : id] { return inbound ? names.inbound : names.outbound }
        let pattern = inbound ? inboundPattern : 1 - inboundPattern
        guard patterns.indices.contains(pattern) else { return inbound ? "Inbound" : "Outbound" }
        let name = patterns[pattern].destination
        for place in ["Daly City", "Caltrain", "Forest Hill", "West Portal", "City College", "Ocean Beach"] where name.contains(place) { return place }
        return name.contains("Transit Center") ? "Downtown" : Departures.displayName(name)
    }

    private static let shortDestinations: [String: (inbound: String, outbound: String)] = [
        "BART": ("East Bay", "Daly City"), "CT": ("San Francisco", "Peninsula"),
        "J": ("Downtown", "Balboa Park"), "K": ("Downtown", "Balboa Park"), "L": ("Downtown", "SF Zoo"),
        "M": ("Downtown", "Balboa Park"), "N": ("Caltrain", "Ocean Beach"), "T": ("Chinatown", "Sunnydale"),
        "F": ("Wharf", "Castro"), "PH": ("Market St", "Wharf"), "PM": ("Market St", "Wharf"), "CA": ("Downtown", "Van Ness"),
        "1": ("Downtown", "33rd Ave"), "2": ("Downtown", "Presidio Ave"), "5": ("Downtown", "Ocean Beach"),
        "5R": ("Downtown", "Ocean Beach"), "7": ("Downtown", "Ocean Beach"), "8": ("Wharf", "City College"),
        "9": ("Downtown", "Sunnydale"), "9R": ("Downtown", "Sunnydale"), "14": ("Downtown", "Daly City"),
        "14R": ("Downtown", "Daly City"), "19": ("Wharf", "Hunters Point"), "22": ("Marina", "Mission Bay"),
        "24": ("Pac Heights", "Bayview"), "28": ("Wharf", "Daly City"), "29": ("Presidio", "Bayview"),
        "30": ("Caltrain", "Crissy Field"), "31": ("Downtown", "Ocean Beach"), "33": ("Richmond", "Potrero"),
        "38": ("Downtown", "32nd Ave"), "38R": ("Downtown", "Ocean Beach"), "43": ("Marina", "Excelsior"),
        "44": ("Richmond", "Bayview"), "45": ("Caltrain", "Presidio"), "48": ("Dogpatch", "Ocean Beach"),
        "49": ("Wharf", "City College"),
        "1X": ("Downtown", "33rd Ave"), "6": ("Civic Center", "Sunset"), "8AX": ("Chinatown", "Vis Valley"),
        "8BX": ("Wharf", "City College"), "12": ("Van Ness", "Mission"), "15": ("Downtown", "Bayview"),
        "18": ("Legion of Honor", "Stonestown"), "23": ("Bayview", "SF Zoo"), "25": ("Downtown", "Treasure Island"),
        "27": ("Van Ness", "Mission"), "28R": ("Richmond", "Daly City"), "35": ("Castro", "Glen Park"),
        "36": ("Forest Hill", "Mission"), "37": ("Haight", "Twin Peaks"), "39": ("Wharf", "Coit Tower"),
        "52": ("Forest Hill", "Excelsior"), "54": ("Bayview", "Daly City"), "55": ("Mission", "Dogpatch"),
        "56": ("Vis Valley", "Executive Park"), "57": ("West Portal", "Daly City"), "58": ("Stonestown", "Daly City"),
        "66": ("Inner Sunset", "Parkside"), "67": ("Mission", "Bernal"), "90": ("Wharf", "Vis Valley"),
        "91": ("SF State", "West Portal"), "714": ("Downtown", "Daly City"),
        "LOWL": ("Wharf", "SF Zoo"), "NOWL": ("Caltrain", "Ocean Beach"),
    ]
}

extension Departures.Row {
    /// Lines sharing a platform get the last place they all go.
    func destination(inbound: Bool) -> String {
        guard lines.count > 1 else { return lines[0].shortDestination(inbound: inbound) }
        if inbound { return "Downtown" }
        return lines.allSatisfy { ["K", "L", "M"].contains($0.id) } ? "West Portal" : "Outbound"
    }
}
