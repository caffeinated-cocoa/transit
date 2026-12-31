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

        init(_ line: Line) {
            self = line.mode == "bart" ? .bart : line.mode == "train" ? .caltrain : .muni
        }

        /// How long an answer's times are good for.
        var lasts: TimeInterval { self == .muni ? 180 : 420 }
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
    @ObservationIgnored private var tripTimes: TripTimes?
    /// Whether there are requests to spare, or they have to last.
    @ObservationIgnored private var isSaving = false
    /// Vehicles leave the map two minutes after their last position.
    nonisolated private static let savingInterval: TimeInterval = 100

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
            updates[service].map { date.timeIntervalSince($0) < service.lasts } == true ? runs : []
        }
    }

    static func services(for lines: [Line]) -> [Service] {
        Service.allCases.filter { service in lines.contains { Service($0) == service } }
    }

    /// Whether times may still be on their way: nothing recent has arrived, and nothing has failed.
    func isLoading(_ service: Service, at date: Date) -> Bool {
        !demo && failures[service] == nil && updates[service].map { date.timeIntervalSince($0) > service.lasts } ?? true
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
                group.addTask { await self.poll(service, among: services) }
            }
        }
    }

    private func interval(_ service: Service) -> TimeInterval {
        switch service {
        case .muni: isSaving ? Self.savingInterval : 61
        case .bart: 30
        case .caltrain: 301
        }
    }

    /// Muni's two feeds and Caltrain share 511's limit of 60 requests an hour. Both feeds every minute would use that
    /// up in half an hour, so near the end positions come less often and times not at all.
    nonisolated static func shouldSave(left: Int, wait: TimeInterval, caltrain: Bool) -> Bool {
        // Nobody watches for an hour, so 20 more minutes are enough.
        let wait = min(wait, 1_200)
        return Double(left - 2) < wait / savingInterval + (caltrain ? wait / 301 : 0)
    }

    private func poll(_ service: Service, among services: [Service]) async {
        while !Task.isCancelled {
            let interval = interval(service)
            let delay = attempts[service]?.addingTimeInterval(interval).timeIntervalSinceNow ?? 0
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            attempts[service] = .now
            do {
                try await refresh(service, among: services)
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

    private func refresh(_ service: Service, among services: [Service]) async throws {
        switch service {
        case .muni:
            let allowance = await feed.allowance()
            isSaving = Self.shouldSave(left: allowance.left, wait: allowance.wait, caltrain: services.contains(.caltrain))
            // Without new times, the last ones and then estimates fill in.
            async let times = isSaving ? nil : try? feed.fetchTimes(key: key)
            var vehicles = try await feed.fetch(key: key)
            if let times = await times { tripTimes = times }
            if let tripTimes { vehicles = tripTimes.fill(vehicles, at: .now) }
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
