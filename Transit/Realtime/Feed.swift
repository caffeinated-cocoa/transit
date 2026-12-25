import Foundation

struct VehicleObservation: Sendable {
    let id: String
    let line: String
    let lat: Double
    let lon: Double
    let destination: String
    let bearing: Double?
    let timestamp: Date
    var predictions: [String: Date]
    var directionIndex: Int? = nil
    /// Matches the trips in `TripTimes`.
    var trip: String? = nil
    /// By stop ID, for a vehicle without predictions. See `Estimates`.
    var estimates: [String: Date] = [:]
}

actor VehicleFeed {
    enum Failure: Error {
        case missingKey
        case rateLimited(retryAt: Date)
        case budgetStorage
        case transport(URLError.Code)
        case invalidResponse
        case httpStatus(Int)
        case serviceRejected
        case invalidPayload
    }

    private static let budget = RequestBudget()
    private static let session = URLSession(configuration: .ephemeral)

    init() {}

    /// `agency` is a 511 operator code: "SF" for Muni or "CT" for Caltrain.
    func fetch(key: String, agency: String = "SF") async throws -> [VehicleObservation] {
        try Self.decode(try await load("VehicleMonitoring", key: key, agency: agency, format: "json"))
    }

    /// Muni's times for every trip.
    func fetchTimes(key: String) async throws -> TripTimes {
        try TripTimes(try await load("tripupdates", key: key, agency: "SF"))
    }

    /// How many requests are left this hour, and how long until the next one is given back.
    func allowance() async -> (left: Int, wait: TimeInterval) { await Self.budget.allowance() }

    private func load(_ path: String, key: String, agency: String, format: String? = nil) async throws -> Data {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw Failure.missingKey }

        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.511.org"
        endpoint.path = "/transit/\(path)"
        endpoint.queryItems = [
            URLQueryItem(name: "api_key", value: key),
            URLQueryItem(name: "agency", value: agency),
        ] + (format.map { [URLQueryItem(name: "format", value: $0)] } ?? [])
        endpoint.percentEncodedQuery = endpoint.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        guard let url = endpoint.url else { throw Failure.invalidResponse }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)

        try Task.checkCancellation()
        try await Self.budget.reserve()

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request, delegate: NoRedirects())
        } catch {
            try Task.checkCancellation()
            // A URLSession error can include the request URL and its API key.
            throw Failure.transport((error as? URLError)?.code ?? .unknown)
        }
        guard let http = response as? HTTPURLResponse else {
            throw Failure.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure.httpStatus(http.statusCode)
        }
        return data
    }

    static func decode(_ data: Data) throws -> [VehicleObservation] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? JSONObject,
              let siri = root["Siri"] as? JSONObject,
              let service = siri["ServiceDelivery"] as? JSONObject else {
            throw Failure.invalidPayload
        }
        if reportsFailure(service) { throw Failure.serviceRejected }
        guard let delivery = service["VehicleMonitoringDelivery"],
              delivery is JSONObject || delivery is [Any] else {
            throw Failure.invalidPayload
        }

        let responseTime = date(service["ResponseTimestamp"])
        var observations: [VehicleObservation] = []
        for delivery in objects(delivery) {
            if reportsFailure(delivery) { throw Failure.serviceRejected }
            let deliveryTime = date(delivery["ResponseTimestamp"]) ?? responseTime
            observations += objects(delivery["VehicleActivity"]).compactMap {
                observation($0, deliveryTime: deliveryTime)
            }
        }
        return observations
    }

    private typealias JSONObject = [String: Any]

    private static func observation(_ activity: JSONObject, deliveryTime: Date?) -> VehicleObservation? {
        guard let journey = activity["MonitoredVehicleJourney"] as? JSONObject,
              let id = text(journey["VehicleRef"]) ?? text(activity["VehicleMonitoringRef"]),
              let line = text(journey["LineRef"]) ?? text(journey["PublishedLineName"]),
              let location = journey["VehicleLocation"] as? JSONObject,
              let lat = number(location["Latitude"]), (-90...90).contains(lat),
              let lon = number(location["Longitude"]), (-180...180).contains(lon),
              let timestamp = date(activity["RecordedAtTime"]) ?? deliveryTime else {
            return nil
        }

        let bearing = number(journey["Bearing"]).flatMap { (0...360).contains($0) ? $0 : nil }
        let destination = text(journey["DestinationName"]) ?? ""
        // Muni uses inbound/outbound, except on the north/south T. These
        // indices match the ordering of the bundled Muni GTFS patterns.
        let direction: Int?
        switch text(journey["DirectionRef"])?.uppercased() {
        case "IB": direction = 1
        case "OB": direction = 0
        case "N" where line == "T": direction = 0
        case "S" where line == "T": direction = 1
        default: direction = nil
        }
        let onwardCalls = objects(journey["OnwardCalls"]).flatMap { container in
            if let calls = container["OnwardCall"] { return objects(calls) }
            return [container]
        }
        var predictions: [String: Date] = [:]
        for call in objects(journey["MonitoredCall"]) + onwardCalls {
            guard let stop = text(call["StopPointRef"]),
                  let arrival = date(call["ExpectedDepartureTime"]) ?? date(call["ExpectedArrivalTime"]) else {
                continue
            }
            predictions[stop] = min(predictions[stop] ?? arrival, arrival)
        }

        return VehicleObservation(id: id, line: line, lat: lat, lon: lon, destination: destination,
                           bearing: bearing, timestamp: timestamp, predictions: predictions, directionIndex: direction,
                           trip: text((journey["FramedVehicleJourneyRef"] as? JSONObject)?["DatedVehicleJourneyRef"]))
    }

    private static func reportsFailure(_ object: JSONObject) -> Bool {
        let status = object["Status"]
        return (status as? NSNumber) === NSNumber(value: false)
            || text(status)?.lowercased() == "false"
            || (object["ErrorCondition"].map { !($0 is NSNull) } ?? false)
    }

    // 511 uses both singleton objects and arrays for repeated SIRI elements.
    private static func objects(_ value: Any?) -> [JSONObject] {
        if let object = value as? JSONObject { return [object] }
        return (value as? [Any] ?? []).compactMap { $0 as? JSONObject }
    }

    private static func text(_ value: Any?) -> String? {
        if let object = value as? JSONObject {
            return text(object["value"] ?? object["#text"])
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        // JSONSerialization bridges Booleans and numbers to NSNumber.
        guard let number = value as? NSNumber,
              number !== NSNumber(value: true), number !== NSNumber(value: false) else {
            return nil
        }
        return number.stringValue
    }

    private static func number(_ value: Any?) -> Double? {
        guard let string = text(value), let number = Double(string), number.isFinite else {
            return nil
        }
        return number
    }

    private static func date(_ value: Any?) -> Date? {
        guard let string = text(value) else { return nil }
        return try? Date.ISO8601FormatStyle().parse(string)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            // One reservation covers one request, and the API key stays on api.511.org.
            nil
        }
    }

    actor RequestBudget {
        private static let window: TimeInterval = 3_600
        private static let limit = 60
        private let fileURL: URL?

        init(fileURL: URL? = nil) {
            self.fileURL = fileURL
        }

        func reserve(at time: Date? = nil) throws {
            let now = time ?? .now
            do {
                let file = try fileURL ?? Self.defaultFileURL()
                var requests: [Date]
                do {
                    let data = try Data(contentsOf: file)
                    requests = try JSONDecoder().decode([Date].self, from: data)
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                    requests = []
                }

                let cutoff = now.addingTimeInterval(-Self.window)
                requests.removeAll { $0 <= cutoff }
                if requests.count >= Self.limit, let oldest = requests.min() {
                    throw Failure.rateLimited(retryAt: oldest.addingTimeInterval(Self.window))
                }
                requests.append(now)
                // Save before the network request, including attempts that may fail or be cancelled.
                try JSONEncoder().encode(requests).write(to: file, options: .atomic)
            } catch let failure as Failure {
                throw failure
            } catch {
                throw Failure.budgetStorage
            }
        }

        func allowance(at time: Date? = nil) -> (left: Int, wait: TimeInterval) {
            let now = time ?? .now
            let requests = (try? JSONDecoder().decode([Date].self, from: Data(contentsOf: fileURL ?? Self.defaultFileURL()))) ?? []
            let recent = requests.filter { $0 > now.addingTimeInterval(-Self.window) }
            return (max(0, Self.limit - recent.count), recent.min().map { $0.addingTimeInterval(Self.window).timeIntervalSince(now) } ?? 0)
        }

        private static func defaultFileURL() throws -> URL {
            let manager = FileManager.default
            let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true)
            let directory = support.appending(path: Bundle.main.bundleIdentifier ?? "Transit",
                                              directoryHint: .isDirectory)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appending(path: "511-vehicle-requests.json")
        }
    }
}
