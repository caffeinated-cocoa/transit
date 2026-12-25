import Foundation

/// Reads BART's GTFS-Realtime trip updates. BART needs no key and publishes no positions.
struct BartFeed: Sendable {
    enum Failure: Error {
        case transport(URLError.Code)
        case invalidResponse
        case httpStatus(Int)
        case invalidPayload
    }

    private static let endpoint = URL(string: "https://api.bart.gov/gtfsrt/tripupdate.aspx")!
    private static let session = URLSession(configuration: .ephemeral)
    /// A live header may be this many seconds older than the device clock.
    private static let maxHeaderAge: TimeInterval = 120
    /// A live header may be this many seconds ahead of the device clock.
    private static let maxHeaderLead: TimeInterval = 30
    /// Millbrae to West Oakland, the only part the map draws, in that order.
    private static let drawnStations = ["W40", "Y10", "W30", "W20", "W10", "M90", "M80", "M70", "M60", "M50", "M40", "M30", "M20", "M16", "M10"]
    /// The feed leaves out each train's final stop, so its last listed station
    /// is the one before. San Bruno leads to either airport-area terminal.
    private static let destinations: [String: String] = [
        "C80": "Antioch", "E20": "Antioch", "C70": "Pittsburg/Bay Point", "R50": "Richmond",
        "L20": "Dublin/Pleasanton", "S40": "Berryessa", "M80": "Daly City",
        "W30": "SFO/Millbrae", "Y10": "Millbrae",
    ]

    func fetch() async throws -> [TrainRun] {
        // The server labels this protobuf as text/html, so the Content-Type is not checked.
        let request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 20)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw Failure.transport((error as? URLError)?.code ?? .unknown)
        }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.httpStatus(http.statusCode) }
        return try Self.decode(data, now: Date.now)
    }

    /// Pass `now` for a live response, which must then carry a recent header. Offline snapshots
    /// and fixtures omit it, so their timestamps are not checked.
    static func decode(_ data: Data, now: Date? = nil) throws -> [TrainRun] {
        var feed = Wire(Array(data))
        var rawHeader: [UInt8]?
        var runs: [TrainRun] = []
        while let tag = try feed.tag() {
            if tag.field == 1 && tag.wire == 2 {
                rawHeader = try feed.chunk()
            } else if tag.field == 2 && tag.wire == 2 {
                if let run = try parseEntity(try feed.chunk()) { runs.append(run) }
            } else {
                try feed.skip(tag.wire)
            }
        }
        // An HTML error page has no protobuf header, and its '<' byte reads as a group start.
        guard let header = rawHeader else { throw Failure.invalidPayload }
        if let now { try validateHeader(header, now: now) }
        return runs
    }

    /// Requires a GTFS-Realtime version and a nonzero timestamp. Any malformed header, missing
    /// field, or timestamp outside the allowed window throws `invalidPayload`.
    private static func validateHeader(_ bytes: [UInt8], now: Date) throws {
        var reader = Wire(bytes)
        var version = ""
        var stamp: UInt64?
        while let tag = try reader.tag() {
            if tag.field == 1 && tag.wire == 2 {
                version = text(try reader.chunk())
            } else if tag.field == 3 && tag.wire == 0 {
                stamp = try reader.varint()
            } else {
                try reader.skip(tag.wire)
            }
        }
        guard !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let timestamp = stamp, timestamp > 0 else { throw Failure.invalidPayload }
        let age = now.timeIntervalSince1970 - Double(timestamp)
        guard age <= maxHeaderAge, age >= -maxHeaderLead else { throw Failure.invalidPayload }
    }

    private static func parseEntity(_ bytes: [UInt8]) throws -> TrainRun? {
        var entity = Wire(bytes)
        var entityID = ""
        var trip: [UInt8]?
        while let tag = try entity.tag() {
            if tag.field == 1 && tag.wire == 2 {
                entityID = text(try entity.chunk())
            } else if tag.field == 3 && tag.wire == 2 {
                trip = try entity.chunk()
            } else {
                try entity.skip(tag.wire)
            }
        }
        guard let tripBytes = trip else { return nil }

        var reader = Wire(tripBytes)
        var tripID = ""
        var stops: [Stop] = []
        while let tag = try reader.tag() {
            if tag.field == 1 && tag.wire == 2 {
                var descriptor = Wire(try reader.chunk())
                while let inner = try descriptor.tag() {
                    if inner.field == 1 && inner.wire == 2 {
                        tripID = text(try descriptor.chunk())
                    } else {
                        try descriptor.skip(inner.wire)
                    }
                }
            } else if tag.field == 2 && tag.wire == 2 {
                if let stop = try parseStop(try reader.chunk()) { stops.append(stop) }
            } else {
                try reader.skip(tag.wire)
            }
        }

        let drawn = stops.filter { drawnStations.contains($0.station) }
        guard let direction = directionIndex(drawn), let last = stops.last else { return nil }
        return TrainRun(
            id: tripID.isEmpty ? entityID : tripID,
            line: "BART",
            directionIndex: direction,
            destination: destinations[last.station] ?? "",
            calls: stops.map { TrainRun.Call(station: $0.station, arrival: $0.arrival, departure: $0.departure) }
        )
    }

    private static func parseStop(_ bytes: [UInt8]) throws -> Stop? {
        var reader = Wire(bytes)
        var id = ""
        var arrival: Date?
        var departure: Date?
        while let tag = try reader.tag() {
            switch (tag.field, tag.wire) {
            case (2, 2): arrival = try parseEvent(try reader.chunk())
            case (3, 2): departure = try parseEvent(try reader.chunk())
            case (4, 2): id = text(try reader.chunk())
            default: try reader.skip(tag.wire)
            }
        }
        guard !id.isEmpty, let first = arrival ?? departure, let last = departure ?? arrival else { return nil }
        return Stop(id: id, arrival: first, departure: last)
    }

    private static func parseEvent(_ bytes: [UInt8]) throws -> Date? {
        var reader = Wire(bytes)
        var time: Date?
        while let tag = try reader.tag() {
            if tag.field == 2 && tag.wire == 0 {
                time = Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: try reader.varint())))
            } else {
                try reader.skip(tag.wire)
            }
        }
        return time
    }

    /// Travel order decides direction when a trip has two calls on the map. Otherwise the platform
    /// decides: -2 faces Oakland (0) and -1 faces Millbrae (1). Other platforms are unknown.
    private static func directionIndex(_ drawn: [Stop]) -> Int? {
        guard let first = drawn.first, let last = drawn.last else { return nil }
        if first.station != last.station, let a = drawnStations.firstIndex(of: first.station), let b = drawnStations.firstIndex(of: last.station) {
            return a < b ? 0 : 1
        }
        // A train toward the city would still have more of these ahead of it.
        if first.station == "Y10" || first.station == "W40" { return 1 }
        switch first.platform {
        case "2": return 0
        case "1": return 1
        default: return nil
        }
    }

    private static func text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    private struct Stop {
        let id: String
        let arrival: Date
        let departure: Date

        var station: String { String(id.prefix { $0 != "-" }) }
        var platform: String { String(id.drop { $0 != "-" }.dropFirst()) }
    }

    private struct Tag {
        let field: Int
        let wire: Int
    }

    /// A bounds-checked protobuf reader for the wire types GTFS-Realtime uses.
    private struct Wire {
        let bytes: [UInt8]
        var offset = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func tag() throws -> Tag? {
            guard offset < bytes.count else { return nil }
            let key = try varint()
            let field = key >> 3
            guard field > 0, field <= UInt64(Int32.max) else { throw Failure.invalidPayload }
            return Tag(field: Int(field), wire: Int(key & 7))
        }

        mutating func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 70, by: 7) {
                guard offset < bytes.count else { throw Failure.invalidPayload }
                let byte = bytes[offset]
                offset += 1
                guard shift != 63 || byte <= 1 else { throw Failure.invalidPayload }
                value |= UInt64(byte & 0x7F) << UInt64(shift)
                if byte & 0x80 == 0 { return value }
            }
            throw Failure.invalidPayload
        }

        mutating func chunk() throws -> [UInt8] {
            let length = try varint()
            guard length <= UInt64(bytes.count - offset) else { throw Failure.invalidPayload }
            let end = offset + Int(length)
            let chunk = Array(bytes[offset..<end])
            offset = end
            return chunk
        }

        mutating func skip(_ wire: Int) throws {
            switch wire {
            case 0: _ = try varint()
            case 1: try advance(8)
            case 2: _ = try chunk()
            case 5: try advance(4)
            default: throw Failure.invalidPayload
            }
        }

        private mutating func advance(_ count: Int) throws {
            guard count <= bytes.count - offset else { throw Failure.invalidPayload }
            offset += count
        }
    }
}
