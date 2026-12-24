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

    enum State {
        case idle, locating, denied, unavailable
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func locate() {
        requested = true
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
        requested = false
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
    let demo: Bool

    private struct NearbyStop: Identifiable {
        let stop: Stop
        let line: Line
        let destination: String
        let distance: CLLocationDistance
        let arrivals: [Date]
        var id: String { "\(line.id):\(destination)" }
    }

    var body: some View {
        NavigationStack {
            Group {
                if locator.point != nil {
                    stopList()
                } else {
                    locationPrompt
                }
            }
            .navigationTitle("Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if locator.point != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear location", systemImage: "location.slash") { locator.clear() }
                    }
                }
            }
        }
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

    @ViewBuilder
    private func stopList() -> some View {
        let rows = nearbyStops()
        if rows.isEmpty {
            ContentUnavailableView("No nearby stops", systemImage: "tram",
                                   description: Text("There are no mapped stops close to you."))
        } else {
            List {
                Section {
                    ForEach(rows) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(item.line.badge).font(.caption.bold()).foregroundStyle(.white)
                                    .padding(6).background(item.line.color, in: Circle())
                                Text(item.stop.name).font(.headline)
                                Spacer()
                                Text(distanceText(item.distance)).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(item.destination).font(.subheadline).foregroundStyle(.secondary)
                            if item.arrivals.isEmpty {
                                if !demo {
                                    Text("No arrival times available").font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text(item.arrivals.map(arrivalText).joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Label("Your location", systemImage: "circle.fill")
                        .foregroundStyle(.blue)
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func nearbyStops() -> [NearbyStop] {
        guard let coordinate = locator.coordinate else { return [] }
        let candidates = lines.flatMap { line in
            line.patterns.flatMap { pattern in
                pattern.stops.map { stop in
                    (line, pattern.destination, stop, CLLocation(latitude: stop.lat, longitude: stop.lon)
                        .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)))
                }
            }
        }
        var unique: [String: NearbyStop] = [:]
        for (line, destination, stop, distance) in candidates where distance <= 800 {
            let arrivals: [Date]
            if demo {
                arrivals = []
            } else {
                let stopIDs = [stop.id, Int(stop.id).map { String(10_000 + $0) }].compactMap { $0 }
                arrivals = observations
                    .filter { $0.line == line.id && (0...180).contains(Date.now.timeIntervalSince($0.timestamp)) }
                    .flatMap { observation in stopIDs.compactMap { observation.predictions[$0] } }
                    .filter { $0 > .now }
                    .sorted()
                    .prefix(3)
                    .map { $0 }
            }
            let item = NearbyStop(stop: stop, line: line, destination: destination,
                                  distance: distance, arrivals: arrivals)
            if unique[item.id] == nil || distance < unique[item.id]!.distance {
                unique[item.id] = item
            }
        }
        return unique.values.sorted { $0.distance < $1.distance }
    }

    private func distanceText(_ distance: CLLocationDistance) -> String {
        distance < 160 ? "\(Int((distance / 10).rounded() * 10)) m" : String(format: "%.1f km", distance / 1000)
    }

    private func arrivalText(_ date: Date) -> String {
        let minutes = max(0, Int(date.timeIntervalSinceNow / 60))
        return minutes == 0 ? "Due" : "\(minutes) min"
    }
}
