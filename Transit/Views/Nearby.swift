import SwiftUI
import CoreLocation
import Observation

@MainActor
@Observable
final class Locator: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var point: CGPoint?
    private(set) var coordinate: CLLocationCoordinate2D?
    private(set) var state: State = .idle
    private let manager = CLLocationManager()
    private var requested = false
    private static let optInKey = "transit.useLocation"

    enum State {
        case idle, locating, denied, unavailable
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    /// Finds the rider again on later launches, only after they opted in.
    func resume() {
        guard UserDefaults.standard.bool(forKey: Self.optInKey),
              [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) else { return }
        locate()
    }

    func locate() {
        requested = true
        UserDefaults.standard.set(true, forKey: Self.optInKey)
        switch manager.authorizationStatus {
        case .notDetermined:
            state = .locating
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            state = .locating
            manager.requestLocation()
        case .denied, .restricted:
            state = .denied
        @unknown default:
            state = .unavailable
        }
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: Self.optInKey)
        point = nil
        coordinate = nil
        state = .idle
        requested = false
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard requested else { return }
        locate()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requested else { return }
        guard let location = locations.last,
              (-90...90).contains(location.coordinate.latitude),
              (-180...180).contains(location.coordinate.longitude) else {
            point = nil
            coordinate = nil
            state = .unavailable
            return
        }
        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        guard (37.69...37.815).contains(lat), (-122.525 ... -122.35).contains(lon) else {
            point = nil
            coordinate = nil
            state = .unavailable
            return
        }
        point = Schematic.project(lat: lat, lon: lon)
        coordinate = location.coordinate
        state = .idle
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard requested else { return }
        point = nil
        coordinate = nil
        state = manager.authorizationStatus == .denied ? .denied : .unavailable
    }
}

struct Nearby: View {
    let locator: Locator
    let lines: [Line]
    let observations: [VehicleObservation]
    let runs: (Date) -> [TrainRun]
    let demo: Bool
    var places: [Place] = []

    @State private var placeID: UUID?
    @State private var choseOrigin = false
    @State private var downtown = true

    /// Nil means the device location. A saved home is used until the rider chooses.
    private var place: Place? {
        if choseOrigin { return places.first { $0.id == placeID } }
        return locator.point == nil ? places.first { $0.icon == "house.fill" } : nil
    }

    private var origin: (lat: Double, lon: Double)? {
        if let place { return (place.lat, place.lon) }
        return locator.coordinate.map { ($0.latitude, $0.longitude) }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                content(now: .now)
            }
            .navigationTitle("Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !places.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { originMenu }
                }
                if place == nil && locator.point != nil {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Refresh location", systemImage: "arrow.clockwise") { locator.locate() }
                            .disabled(locator.state == .locating)
                        Button("Clear location", systemImage: "location.slash") {
                            choose(nil)
                            locator.clear()
                        }
                    }
                }
            }
        }
    }

    private var originMenu: some View {
        Menu {
            Button("My location", systemImage: "location") { choose(nil) }
            ForEach(places) { saved in
                Button(saved.name, systemImage: saved.icon) { choose(saved.id) }
            }
        } label: {
            Label(place?.name ?? "My location", systemImage: place?.icon ?? "location.fill")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
    }

    private func choose(_ id: UUID?) {
        placeID = id
        choseOrigin = true
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if let origin {
            let all = Departures.boards(lat: origin.lat, lon: origin.lon, lines: lines,
                                        observations: demo ? [] : observations,
                                        runs: demo ? [] : runs(now), now: now)
            let boards = all.filter { $0.downtown == downtown }
            List {
                Section {
                    Picker("Direction", selection: $downtown) {
                        Text("Downtown").tag(true)
                        Text("Other ways").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if demo { Text("Demo · no live times") }
                        if place == nil && locator.state != .idle { Text(promptText) }
                        Text("Walk times are rough straight-line estimates.")
                    }
                }
                ForEach(boards) { board in
                    Section {
                        ForEach(board.options) { row($0, now: now) }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(board.name).font(.headline).foregroundStyle(.primary)
                            Spacer()
                            Label("~\(board.walkMinutes) min", systemImage: "figure.walk")
                                .accessibilityLabel("About \(board.walkMinutes) minute walk")
                        }
                        .textCase(nil)
                    }
                }
                if boards.isEmpty {
                    ContentUnavailableView("No nearby stops", systemImage: "tram",
                                           description: Text("None of your lines stop nearby this way."))
                }
            }
            .listStyle(.insetGrouped)
        } else {
            locationPrompt
        }
    }

    private func row(_ option: Departures.Option, now: Date) -> some View {
        let next = option.catchable(at: now)
        return HStack(spacing: 12) {
            Text(option.line.serviceBadge)
                .font(.subheadline.bold()).foregroundStyle(.white)
                .frame(minWidth: 30, minHeight: 30)
                .padding(.horizontal, option.line.mode == "bart" ? 7 : 2)
                .background(option.line.serviceColor, in: Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text(Departures.displayName(option.destination)).font(.subheadline).lineLimit(2)
                if !option.times.isEmpty {
                    Text("Departs in \(countdown(option.times, now)) min")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if let next {
                let wait = max(0, minutes(next, now) - option.walkMinutes)
                Text(wait == 0 ? "Leave now" : "Leave in \(wait) min")
                    .font(.headline).monospacedDigit()
            } else {
                Text(option.times.isEmpty ? "No live times" : "Tight to catch")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func minutes(_ date: Date, _ now: Date) -> Int {
        max(0, Int(date.timeIntervalSince(now) / 60))
    }

    private func countdown(_ times: [Date], _ now: Date) -> String {
        times.map { minutes($0, now) == 0 ? "<1" : String(minutes($0, now)) }.joined(separator: ", ")
    }

    private var locationPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: locator.state == .denied ? "location.slash" : "location")
                .font(.largeTitle).foregroundStyle(.tint)
            Text(promptText).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button {
                locator.locate()
            } label: {
                Label(locator.state == .locating ? "Finding you…" : "Use my location", systemImage: "location.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(locator.state == .locating)
        }
        .padding(28)
    }

    private var promptText: String {
        switch locator.state {
        case .idle: "Show where you are on the map and find nearby stops."
        case .locating: "Getting your location…"
        case .denied: "Location access is off. Allow it in Settings, then try again."
        case .unavailable: "Couldn’t get a San Francisco location. Try again."
        }
    }
}
