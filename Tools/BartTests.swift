import Foundation

@main
struct BartTests {
    static func main() throws {
        try directionFromOrder()
        try directionFromSuffix()
        try partialTimesAndDrops()
        try nonSFTripsAndDestinations()
        try unknownFieldsAreSkipped()
        try malformedInputThrows()
        try freshness()
        if let path = CommandLine.arguments.dropFirst().first {
            try summarize(path)
        }
        print("BART tests passed")
    }

    static func directionFromOrder() throws {
        // The suffix -1 says Daly City, but the stations run M90 to M16, so the trip heads to Embarcadero.
        let down = try BartFeed.decode(feed([entity("e1", trip: "t1", stops: [
            stop("M90-1", departure: 100),
            stop("M80-1", arrival: 200, departure: 210),
            stop("M70-1", arrival: 300, departure: 310),
        ])]))
        precondition(down.count == 1 && down[0].directionIndex == 0, "M90 to M16 should be direction 0")

        // The suffix -2 says Embarcadero, but the stations run M16 to M30, so the trip heads to Daly City.
        let up = try BartFeed.decode(feed([entity("e2", trip: "t2", stops: [
            stop("M16-2", departure: 100),
            stop("M20-2", arrival: 200, departure: 210),
            stop("M30-2", arrival: 300, departure: 310),
        ])]))
        precondition(up.count == 1 && up[0].directionIndex == 1, "M16 to M30 should be direction 1")
    }

    static func directionFromSuffix() throws {
        let toward = try BartFeed.decode(feed([entity("e3", trip: "t3", stops: [stop("M50-2", departure: 100)])]))
        precondition(toward.count == 1 && toward[0].directionIndex == 0, "M50-2 should be direction 0")

        let away = try BartFeed.decode(feed([entity("e4", trip: "t4", stops: [stop("M50-1", departure: 100)])]))
        precondition(away.count == 1 && away[0].directionIndex == 1, "M50-1 should be direction 1")

        let airport = try BartFeed.decode(feed([
            entity("e6", trip: "in", stops: [stop("Y10-2", departure: 100), stop("W30-2", departure: 400), stop("M90-2", departure: 900)]),
            entity("e7", trip: "out", stops: [stop("W20-1", departure: 100), stop("W30-1", departure: 300)]),
            entity("e8", trip: "end", stops: [stop("Y10-2", departure: 100)]),
            entity("e9", trip: "east", stops: [stop("M10-2", departure: 100), stop("K10-3", departure: 400)]),
        ]))
        precondition(airport.map(\.directionIndex) == [0, 1, 1, 0], "Trains beyond the city are on the map too")

        // Platform B has no direction, so a single call on it cannot be placed.
        let unknown = try BartFeed.decode(feed([entity("e5", trip: "t5", stops: [stop("M50-B", departure: 100)])]))
        precondition(unknown.isEmpty, "A single call on platform B should be dropped")
    }

    static func partialTimesAndDrops() throws {
        let runs = try BartFeed.decode(feed([entity("e6", trip: "t6", stops: [
            stop("M60-2", departure: 500),
            stop("M50-2", arrival: 600),
            stop("M40-2"),
        ])]))
        precondition(runs.count == 1, "The trip should survive a call with no times")
        let calls = runs[0].calls
        precondition(calls.map(\.station) == ["M60", "M50"], "A call with neither time should be dropped")
        precondition(calls[0].arrival == Date(timeIntervalSince1970: 500), "A missing arrival should use the departure")
        precondition(calls[0].departure == Date(timeIntervalSince1970: 500))
        precondition(calls[1].arrival == Date(timeIntervalSince1970: 600), "A missing departure should use the arrival")
        precondition(calls[1].departure == Date(timeIntervalSince1970: 600))
    }

    static func nonSFTripsAndDestinations() throws {
        let runs = try BartFeed.decode(feed([
            entity("e7", trip: "t7", stops: [stop("A20-1", departure: 100), stop("A30-1", departure: 200)]),
            entity("e8", trip: "t8", stops: [
                stop("M10-1", departure: 100),
                stop("M20-2", arrival: 200, departure: 210),
                stop("M30-2", arrival: 300, departure: 310),
                stop("C80-1", arrival: 400, departure: 410),
            ]),
        ]))
        precondition(runs.count == 1, "A trip that never reaches the map should be excluded")
        let run = runs[0]
        precondition(run.id == "t8" && run.line == "BART")
        precondition(run.directionIndex == 1, "M20 to M30 should be direction 1")
        precondition(run.destination == "Antioch", "Name the final stop, which the feed omits")
        precondition(run.calls.map(\.station) == ["M10", "M20", "M30", "C80"], "Non-SF calls should stay in travel order")

        let unknown = try BartFeed.decode(feed([entity("e9", trip: "t9", stops: [
            stop("M30-2", departure: 100),
            stop("M20-2", departure: 200),
            stop("M16-2", departure: 300),
            stop("M10-1", departure: 400),
        ])]))
        precondition(unknown[0].destination == "", "A last call that is not a line end should have no destination")
    }

    static func unknownFieldsAreSkipped() throws {
        // Unknown fields with wire types 0, 1, 2 and 5 at every level should be skipped.
        let extra = varintField(9, 5) + key(10, 5) + [1, 2, 3, 4] + key(11, 1) + [UInt8](repeating: 0, count: 8)
        let stopBytes = bytesField(2, event(500) + extra) + stringField(4, "M50-2")
        let tripBytes = bytesField(1, stringField(1, "t10") + varintField(8, 1)) + bytesField(2, stopBytes) + extra
        let entityBytes = stringField(1, "e10") + bytesField(3, tripBytes) + stringField(7, "x")
        let runs = try BartFeed.decode(Data(header() + bytesField(2, entityBytes) + bytesField(12, [0])))
        precondition(runs.count == 1 && runs[0].id == "t10" && runs[0].directionIndex == 0)
        precondition(runs[0].calls.map(\.station) == ["M50"])
        precondition(runs[0].calls[0].arrival == Date(timeIntervalSince1970: 500))
    }

    static func malformedInputThrows() throws {
        let valid = feed([entity("e11", trip: "t11", stops: [stop("M50-2", departure: 100)])])
        let decoded = try BartFeed.decode(valid)
        precondition(decoded.count == 1, "The valid payload should decode")

        expectInvalid(Data(valid.dropLast(3)), "A truncated payload")
        expectInvalid(Data("<!DOCTYPE html><html><body>Error</body></html>".utf8), "An HTML page")
        expectInvalid(Data(), "An empty body")
        expectInvalid(Data(bytesField(2, entity("e12", trip: "t12", stops: []))), "A payload without a header")
        expectInvalid(Data(header() + [UInt8](repeating: 0x80, count: 10) + [0x01]), "An overlong varint")
        expectInvalid(Data(header() + key(2, 2) + varint(UInt64.max)), "A length past the end")
        expectInvalid(Data(header() + key(12, 0) + [UInt8](repeating: 0x80, count: 9) + [0x02]),
                      "A ten-byte varint exceeding UInt64")
        expectInvalid(Data(header() + key(2, 3)), "A group wire type")
        expectInvalid(Data(header() + [0x02]), "A zero field number")
    }

    /// Live headers are checked against a fixed clock, so these tests never depend on the real date.
    static func freshness() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let body = [entity("f1", trip: "tf", stops: [stop("M50-2", departure: 100)])]

        func live(_ stamp: UInt64?, version: String? = "2.0") -> Data {
            withHeader(headerBytes(version: version, timestamp: stamp), body)
        }

        // Within the window: 5 seconds old, exactly 120 seconds old, exactly 30 seconds ahead.
        try expectValid(live(999_995), "A current header", now: now)
        try expectValid(live(999_880), "A header exactly 120 seconds old", now: now)
        try expectValid(live(1_000_030), "A header exactly 30 seconds ahead", now: now)

        // Outside the window: one second past either limit, and a header from long ago.
        expectInvalid(live(999_879), "A header 121 seconds old", now: now)
        expectInvalid(live(1_000_031), "A header 31 seconds ahead", now: now)
        expectInvalid(live(100), "A header from long ago", now: now)

        // Missing or zero timestamps are unusable.
        expectInvalid(live(nil), "A header without a timestamp", now: now)
        expectInvalid(live(0), "A header with a zero timestamp", now: now)

        // Missing or blank version is unusable.
        expectInvalid(live(999_995, version: nil), "A header without a version", now: now)
        expectInvalid(live(999_995, version: " \n "), "A header with a blank version", now: now)

        // Malformed header contents throw, even when the timestamp would be current.
        expectInvalid(withHeader(bytesField(1, [0x80]), body), "A header with a truncated varint", now: now)
        expectInvalid(withHeader(bytesField(1, key(3, 3)), body), "A header with a group wire type", now: now)
        expectInvalid(withHeader(bytesField(1, stringField(1, "2.0") + key(3, 0)
                                                 + [UInt8](repeating: 0x80, count: 10) + [0x01]), body),
                      "A header timestamp overflowing UInt64", now: now)

        // A payload with no header at all is rejected when validating.
        expectInvalid(withHeader([], body), "A payload without a header", now: now)

        // Offline snapshots skip the check, so historical fixtures still decode.
        try expectValid(live(100), "An old offline snapshot")
        try expectValid(live(nil), "An offline snapshot without a timestamp")
    }

    static func summarize(_ path: String) throws {
        let runs = try BartFeed.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        var directions: [Int: Int] = [:]
        var destinations: [String: Int] = [:]
        for run in runs {
            directions[run.directionIndex, default: 0] += 1
            destinations[run.destination.isEmpty ? "(none)" : run.destination, default: 0] += 1
        }
        print("runs: \(runs.count)")
        print("directions: \(directions.sorted { $0.key < $1.key })")
        print("destinations: \(destinations.sorted { $0.key < $1.key })")
    }

    // MARK: - Tiny protobuf encoder

    static func expectValid(_ data: Data, _ label: String, now: Date? = nil) throws {
        let runs = try BartFeed.decode(data, now: now)
        precondition(runs.count == 1, "\(label) should keep its trip")
    }

    static func expectInvalid(_ data: Data, _ label: String, now: Date? = nil) {
        do {
            _ = try BartFeed.decode(data, now: now)
            preconditionFailure("\(label) decoded without error")
        } catch BartFeed.Failure.invalidPayload {
        } catch Wire.Failure.malformed {
        } catch {
            preconditionFailure("\(label) threw \(error) instead of invalidPayload")
        }
    }

    static func header() -> [UInt8] {
        bytesField(1, stringField(1, "2.0") + varintField(3, 1_798_142_038))
    }

    /// A header with optional version and timestamp fields, and an incrementality field the decoder should skip.
    static func headerBytes(version: String?, timestamp: UInt64?) -> [UInt8] {
        var fields: [UInt8] = []
        if let version { fields += stringField(1, version) }
        fields += varintField(2, 0)
        if let timestamp { fields += key(3, 0) + varint(timestamp) }
        return bytesField(1, fields)
    }

    /// Joins a complete header field, as produced by `headerBytes`, with entity fields.
    static func withHeader(_ header: [UInt8], _ entities: [[UInt8]]) -> Data {
        var bytes = header
        for entity in entities { bytes += bytesField(2, entity) }
        return Data(bytes)
    }

    static func feed(_ entities: [[UInt8]]) -> Data {
        var bytes = header()
        for entity in entities { bytes += bytesField(2, entity) }
        return Data(bytes)
    }

    static func entity(_ id: String, trip: String, stops: [[UInt8]]) -> [UInt8] {
        var update = bytesField(1, stringField(1, trip))
        for stop in stops { update += bytesField(2, stop) }
        return stringField(1, id) + bytesField(3, update)
    }

    static func stop(_ id: String, arrival: Int64? = nil, departure: Int64? = nil) -> [UInt8] {
        var bytes: [UInt8] = []
        if let arrival { bytes += bytesField(2, event(arrival)) }
        if let departure { bytes += bytesField(3, event(departure)) }
        return bytes + stringField(4, id)
    }

    static func event(_ time: Int64) -> [UInt8] {
        varintField(2, time)
    }

    static func key(_ field: Int, _ wire: Int) -> [UInt8] {
        varint(UInt64(field << 3 | wire))
    }

    static func varintField(_ field: Int, _ value: Int64) -> [UInt8] {
        key(field, 0) + varint(UInt64(bitPattern: value))
    }

    static func stringField(_ field: Int, _ value: String) -> [UInt8] {
        bytesField(field, Array(value.utf8))
    }

    static func bytesField(_ field: Int, _ payload: [UInt8]) -> [UInt8] {
        key(field, 2) + varint(UInt64(payload.count)) + payload
    }

    static func varint(_ value: UInt64) -> [UInt8] {
        var remaining = value
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while remaining != 0
        return bytes
    }
}
