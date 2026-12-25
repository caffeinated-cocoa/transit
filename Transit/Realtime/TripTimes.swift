import Foundation

/// When each Muni trip should reach its stops, from 511's GTFS-Realtime trip updates. These cover
/// the many vehicles whose positions come without any times.
struct TripTimes: Sendable {
    /// By trip, then stop.
    let trips: [String: [String: Date]]
    let timestamp: Date

    /// Times too old to go by.
    static let freshness: TimeInterval = 300

    init(_ data: Data) throws {
        var feed = Wire(Array(data))
        var trips: [String: [String: Date]] = [:]
        var stamp: UInt64?
        while let tag = try feed.tag() {
            switch (tag.field, tag.wire) {
            case (1, 2):
                var header = Wire(try feed.chunk())
                while let tag = try header.tag() {
                    if tag.field == 3, tag.wire == 0 { stamp = try header.varint() } else { try header.skip(tag.wire) }
                }
            case (2, 2):
                var entity = Wire(try feed.chunk())
                while let tag = try entity.tag() {
                    guard tag.field == 3, tag.wire == 2 else { try entity.skip(tag.wire); continue }
                    if let (trip, times) = try Self.trip(try entity.chunk()) { trips[trip] = times }
                }
            default: try feed.skip(tag.wire)
            }
        }
        guard let stamp, stamp > 0 else { throw Wire.Failure.malformed }
        self.trips = trips
        timestamp = Date(timeIntervalSince1970: TimeInterval(stamp))
    }

    /// Adds times to vehicles that came without. The others carry the same ones, and fresher.
    func fill(_ observations: [VehicleObservation], at date: Date) -> [VehicleObservation] {
        guard abs(date.timeIntervalSince(timestamp)) <= Self.freshness else { return observations }
        return observations.map { vehicle in
            guard vehicle.predictions.isEmpty, let trip = vehicle.trip, let times = trips[trip] else { return vehicle }
            var filled = vehicle
            filled.predictions = times
            return filled
        }
    }

    private static func trip(_ bytes: [UInt8]) throws -> (String, [String: Date])? {
        var update = Wire(bytes), id = "", times: [String: Date] = [:]
        while let tag = try update.tag() {
            switch (tag.field, tag.wire) {
            case (1, 2):
                var trip = Wire(try update.chunk())
                while let tag = try trip.tag() {
                    if tag.field == 1, tag.wire == 2 { id = String(decoding: try trip.chunk(), as: UTF8.self) } else { try trip.skip(tag.wire) }
                }
            case (2, 2):
                if let (stop, time) = try call(try update.chunk()) { times[stop] = min(times[stop] ?? time, time) }
            default: try update.skip(tag.wire)
            }
        }
        return id.isEmpty || times.isEmpty ? nil : (id, times)
    }

    private static func call(_ bytes: [UInt8]) throws -> (String, Date)? {
        var call = Wire(bytes), stop = "", arrival: Date?, departure: Date?, skipped = false
        while let tag = try call.tag() {
            switch (tag.field, tag.wire) {
            case (2, 2): arrival = try time(try call.chunk())
            case (3, 2): departure = try time(try call.chunk())
            case (4, 2): stop = String(decoding: try call.chunk(), as: UTF8.self)
            // 1 is a stop it passes by, and 2 one without a time.
            case (5, 0): skipped = try call.varint() != 0
            default: try call.skip(tag.wire)
            }
        }
        // Departures first, as for vehicles that bring their own times.
        guard !skipped, !stop.isEmpty, let time = departure ?? arrival else { return nil }
        return (stop, time)
    }

    private static func time(_ bytes: [UInt8]) throws -> Date? {
        var event = Wire(bytes), time: Date?
        while let tag = try event.tag() {
            if tag.field == 2, tag.wire == 0 {
                let seconds = Int64(bitPattern: try event.varint())
                time = seconds > 0 ? Date(timeIntervalSince1970: TimeInterval(seconds)) : nil
            } else { try event.skip(tag.wire) }
        }
        return time
    }
}
