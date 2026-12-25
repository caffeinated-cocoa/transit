import Foundation

/// Refreshes each service on its own schedule and feeds the results to `motion`.
/// A failed service keeps its last positions until they expire.
@MainActor
@Observable
final class LiveTransit {
    enum Service: CaseIterable {
        case muni, bart, caltrain

        var name: String {
            switch self {
            case .muni: "Muni"
            case .bart: "BART"
            case .caltrain: "Caltrain"
            }
        }
    }

    private(set) var motion: Motion
    private(set) var observations: [VehicleObservation] = []
    private(set) var updates: [Service: Date] = [:]
    private(set) var failures: [Service: String] = [:]
    let demo: Bool

    @ObservationIgnored private let key: String
    @ObservationIgnored private var attempts: [Service: Date] = [:]
    private var runs: [Service: [TrainRun]] = [:]
    @ObservationIgnored private let feed = VehicleFeed()

    /// Every line, as vehicles on one tell how long the others take.
    @ObservationIgnored private let allLines: [Line]
    @ObservationIgnored private var travelTimes = TravelTimes()

    init(tracks: [Track], lines: [Line], preview: Bool) {
        allLines = lines
        key = (Bundle.main.object(forInfoDictionaryKey: "Transit511Key") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        demo = preview || key.isEmpty
        motion = Motion(tracks: tracks)
    }

    /// Station times from services that have refreshed recently.
    func recentRuns(at date: Date) -> [TrainRun] {
        runs.flatMap { service, runs in
            updates[service].map { date.timeIntervalSince($0) < 420 } == true ? runs : []
        }
    }

    static func services(for lines: [Line]) -> [Service] {
        Service.allCases.filter { service in
            lines.contains { line in
                switch service {
                case .muni: line.mode != "bart" && line.mode != "train"
                case .bart: line.mode == "bart"
                case .caltrain: line.mode == "train"
                }
            }
        }
    }

    func show(_ tracks: [Track]) {
        motion = Motion(tracks: tracks)
        // Expiry must follow the time of each response, not of this change.
        if let date = updates[.muni] { motion.update(observations, at: max(date, .now)) }
        for service in [Service.bart, .caltrain] {
            if let date = updates[service] { motion.update(runs[service] ?? [], line: service == .bart ? "BART" : "CT", at: date) }
        }
    }

    /// Runs until cancelled.
    func run(_ services: [Service]) async {
        guard !demo else { return }
        await withTaskGroup(of: Void.self) { group in
            for service in services {
                group.addTask { await self.poll(service, interval: Self.interval(service, among: services)) }
            }
        }
    }

    /// Muni and Caltrain share 511's limit of 60 requests an hour.
    private static func interval(_ service: Service, among services: [Service]) -> TimeInterval {
        switch service {
        case .muni: services.contains(.caltrain) ? 76 : 61
        case .bart: 30
        case .caltrain: 301
        }
    }

    private func poll(_ service: Service, interval: TimeInterval) async {
        while !Task.isCancelled {
            let delay = attempts[service]?.addingTimeInterval(interval).timeIntervalSinceNow ?? 0
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            attempts[service] = .now
            do {
                try await refresh(service)
                updates[service] = .now
                failures[service] = nil
            } catch {
                if Task.isCancelled {
                    // Leaving the app mid-request is not a failure; retry on return.
                    attempts[service] = nil
                    return
                }
                switch error {
                case VehicleFeed.Failure.rateLimited, VehicleFeed.Failure.httpStatus(429):
                    failures[service] = "The hourly 511 limit has been reached. Updates will resume automatically."
                default:
                    failures[service] = "Live information isn’t available right now."
                }
            }
        }
    }

    private func refresh(_ service: Service) async throws {
        switch service {
        case .muni:
            let vehicles = try await feed.fetch(key: key)
            let result = Estimates.fill(vehicles, lines: allLines, times: &travelTimes)
            try Task.checkCancellation()
            observations = result
            motion.update(result, at: .now)
        case .bart:
            let result = try await BartFeed().fetch()
            try Task.checkCancellation()
            runs[.bart] = result
            motion.update(result, line: "BART", at: .now)
        case .caltrain:
            let result = try await feed.fetch(key: key, agency: "CT").compactMap(TrainRun.init(caltrain:))
            try Task.checkCancellation()
            runs[.caltrain] = result
            motion.update(result, line: "CT", at: .now)
        }
    }
}
