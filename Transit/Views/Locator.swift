import CoreLocation
import Observation

/// The area the map covers.
func isInSanFrancisco(_ coordinate: CLLocationCoordinate2D) -> Bool {
    (37.69...37.815).contains(coordinate.latitude)
        && (-122.525 ... -122.35).contains(coordinate.longitude)
}

/// Follows the rider while the app is active, only after they opted in.
@MainActor
@Observable
final class Locator: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var point: CGPoint?
    private(set) var coordinate: CLLocationCoordinate2D?
    private(set) var state: State = .idle
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    /// False in preview launches, which never touch personal data.
    let enabled: Bool
    private let manager = CLLocationManager()
    private var requested = false
    private static let optInKey = "transit.useLocation"

    enum State {
        case idle, locating, denied, unavailable
    }

    var authorized: Bool { [.authorizedAlways, .authorizedWhenInUse].contains(authorization) }

    init(enabled: Bool) {
        self.enabled = enabled
        super.init()
        guard enabled else { return }
        authorization = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 50
        // Starts from where the phone last knew it was, so that the map needn't change once it opens.
        if optedIn, authorized, let last = manager.location, -last.timestamp.timeIntervalSinceNow < 900, isInSanFrancisco(last.coordinate) {
            point = Schematic.project(lat: last.coordinate.latitude, lon: last.coordinate.longitude)
            coordinate = last.coordinate
        }
    }

    private var optedIn: Bool { UserDefaults.standard.bool(forKey: Self.optInKey) }

    /// Whether the rider's position is on its way.
    var expectsFix: Bool { enabled && coordinate == nil && optedIn && authorized && state != .unavailable }

    /// Picks up where the rider left off, without ever prompting.
    func resume() {
        guard enabled, optedIn else { return }
        authorization = manager.authorizationStatus
        if authorized { locate() }
    }

    func pause() {
        manager.stopUpdatingLocation()
    }

    /// Asks for permission if needed, otherwise gets a fresh fix and keeps following.
    func locate() {
        guard enabled else { return }
        requested = true
        UserDefaults.standard.set(true, forKey: Self.optInKey)
        authorization = manager.authorizationStatus
        switch authorization {
        case .notDetermined:
            state = .locating
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            if coordinate == nil { state = .locating }
            // Restarting delivers a fix even if the rider hasn't moved.
            manager.stopUpdatingLocation()
            manager.startUpdatingLocation()
        case .denied, .restricted:
            lose(.denied)
        @unknown default:
            lose(.unavailable)
        }
    }

    func clear() {
        guard enabled else { return }
        manager.stopUpdatingLocation()
        UserDefaults.standard.removeObject(forKey: Self.optInKey)
        requested = false
        lose(.idle)
    }

    private func lose(_ newState: State) {
        point = nil
        coordinate = nil
        state = newState
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        guard requested, authorization != .notDetermined else { return }
        locate()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard requested, let location = locations.last else { return }
        guard isInSanFrancisco(location.coordinate) else {
            lose(.unavailable)
            return
        }
        point = Schematic.project(lat: location.coordinate.latitude, lon: location.coordinate.longitude)
        coordinate = location.coordinate
        state = .idle
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard requested else { return }
        let code = (error as? CLError)?.code
        if code == .denied {
            manager.stopUpdatingLocation()
            lose(.denied)
        } else if coordinate == nil {
            // Updates keep coming, so a later fix can still succeed.
            state = .unavailable
        }
    }
}
