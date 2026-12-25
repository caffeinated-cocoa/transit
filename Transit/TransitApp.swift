import SwiftUI
import CoreLocation

@main
struct TransitApp: App {
    @State private var model: TransitModel
    @State private var locator: Locator
    @Environment(\.scenePhase) private var phase

    init() {
        let model = TransitModel()
        _model = State(initialValue: model)
        // An offline map preview can opt into Core Location for simulator lifecycle tests.
        let testsLocation = ProcessInfo.processInfo.arguments.contains("-test-location")
        _locator = State(initialValue: Locator(enabled: !model.preview || testsLocation))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if model.lines.isEmpty {
                    ContentUnavailableView("Map Not Available", systemImage: "map")
                } else if model.needsWelcome {
                    Welcome(model: model, locator: locator)
                } else if model.selection.isEmpty {
                    LineChooser(model: model) { model.save($0, model.places) }
                } else {
                    Dashboard(model: model, locator: locator)
                }
            }
            .preferredColorScheme(model.previewScheme)
            .onChange(of: phase, initial: true) {
                if phase == .active { locator.resume() }
                if phase == .background { locator.pause() }
            }
        }
    }
}

@Observable
final class TransitModel {
    let lines: [Line]
    private(set) var selection: Set<String> = []
    private(set) var places: [Place] = []
    private(set) var selectedLines: [Line] = []
    private(set) var tracks: [Track] = []
    private(set) var needsWelcome = false
    let preview: Bool
    let previewScheme: ColorScheme?
    /// `-focus lat,lon` stands in for a rider in gallery launches.
    let previewFocus: CLLocationCoordinate2D?

    private let defaults = UserDefaults.standard
    private let selectionKey = "transit.selection"
    private let placesKey = "transit.places"
    private let welcomedKey = "transit.welcomed"

    init() {
        let url = Bundle.main.url(forResource: "network", withExtension: "json")
        lines = (try? url.map { try JSONDecoder().decode([Line].self, from: Data(contentsOf: $0)) }) ?? []
        let args = ProcessInfo.processInfo.arguments
        // Gallery launches must never read personal places or spend the live data quota.
        let welcome = args.contains("-welcome")
        preview = welcome || args.contains("-map") || args.contains("-picker")
        previewScheme = args.contains("-preview-dark") ? .dark : args.contains("-preview-light") ? .light : nil
        let focus = args.firstIndex(of: "-focus").map { args.dropFirst($0 + 1).prefix(1).flatMap { $0.split(separator: ",").compactMap { Double($0) } } } ?? []
        previewFocus = preview && focus.count == 2 ? CLLocationCoordinate2D(latitude: focus[0], longitude: focus[1]) : nil
        needsWelcome = welcome || (!preview && !defaults.bool(forKey: welcomedKey))
        if let i = args.firstIndex(of: "-map"), i + 1 < args.count {
            select(Set(args[i + 1].split(separator: ",").map(String.init)))
        } else if !preview {
            places = defaults.data(forKey: placesKey).flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
            select(Set(defaults.stringArray(forKey: selectionKey) ?? []))
        }
    }

    private func select(_ ids: Set<String>) {
        guard ids != selection else { return }
        selectedLines = lines.filter { ids.contains($0.id) }
        selection = Set(selectedLines.map(\.id))
        tracks = Schematic(lines: selectedLines).tracks
    }

    func save(_ newSelection: Set<String>, _ newPlaces: [Place]) {
        select(newSelection)
        if !preview { defaults.set(Array(selection), forKey: selectionKey) }
        savePlaces(newPlaces)
    }

    func savePlaces(_ newPlaces: [Place]) {
        places = newPlaces
        guard !preview else { return }
        if let data = try? JSONEncoder().encode(newPlaces) {
            defaults.set(data, forKey: placesKey)
        }
    }

    #if DEBUG
    /// Forgets everything and goes back to setup.
    func reset() {
        if !preview { [selectionKey, placesKey, welcomedKey, FocusTip.seenKey, MapView.nearKey].forEach(defaults.removeObject) }
        places = []
        needsWelcome = true
        select([])
    }
    #endif

    func finishWelcome() {
        needsWelcome = false
        if !preview { defaults.set(true, forKey: welcomedKey) }
    }
}
