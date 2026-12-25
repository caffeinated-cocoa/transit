import Foundation

/// The keyboard fills in a whole address: "123 Main St Apt 4, San Francisco, CA 94105". Maps finds
/// buildings, not apartments, so only the street address is searched for.
func streetAddress(_ query: String) -> String {
    let line = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    // A number, the street's name and its kind, with a direction as in "Buena Vista Ave E".
    let street = #/^\d+\w?(?:-\d+)? (?:\S+ )+?(?:street|st|avenue|ave|boulevard|blvd|drive|dr|road|rd|way|lane|ln|court|ct|place|pl|terrace|ter|circle|cir|alley|aly|plaza|plz|highway|hwy|parkway|pkwy)\b\.?(?: (?:north|south|east|west|[nsew])\b(?! *\d))?/#
        .ignoresCase()
    if let match = line.firstMatch(of: street) { return String(match.output) }
    guard line.first?.isNumber == true else { return line }
    // Streets without a kind, such as Broadway or Embarcadero.
    let extra = #/[, ]+(?:(?:apt|apartment|unit|suite|ste|floor|fl)\b\.? *#?\w+|# *\w+|san francisco\b).*$/#.ignoresCase()
    return line.replacing(extra, with: "")
}
