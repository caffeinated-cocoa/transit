import SwiftUI
import CoreLocation

@main
struct TransitApp: App {
    @State private var model = TransitModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if model.lines.isEmpty {
                    ContentUnavailableView("Couldn’t load the map", systemImage: "map")
                } else if model.selection.isEmpty {
                    NetworkEditor(
                        lines: model.lines,
                        selection: model.selection,
                        places: model.places,
                        onSave: model.save,
                        onCancel: nil
                    )
                } else {
                    Dashboard(model: model)
                }
            }
            .preferredColorScheme(model.previewScheme)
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
    let preview: Bool
    let previewScheme: ColorScheme?
    /// `-focus lat,lon` stands in for a rider in gallery launches.
    let previewFocus: CLLocationCoordinate2D?

    private let defaults = UserDefaults.standard
    private let selectionKey = "transit.selection"
    private let placesKey = "transit.places"

    init() {
        let url = Bundle.main.url(forResource: "network", withExtension: "json")
        lines = (try? url.map { try JSONDecoder().decode([Line].self, from: Data(contentsOf: $0)) }) ?? []
        let args = ProcessInfo.processInfo.arguments
        // Gallery launches must never read personal places or spend the live data quota.
        preview = args.contains("-map") || args.contains("-picker")
        previewScheme = args.contains("-preview-dark") ? .dark : args.contains("-preview-light") ? .light : nil
        let focus = args.firstIndex(of: "-focus").map { args.dropFirst($0 + 1).prefix(1).flatMap { $0.split(separator: ",").compactMap { Double($0) } } } ?? []
        previewFocus = preview && focus.count == 2 ? CLLocationCoordinate2D(latitude: focus[0], longitude: focus[1]) : nil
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
        places = newPlaces
        guard !preview else { return }
        defaults.set(Array(selection), forKey: selectionKey)
        if let data = try? JSONEncoder().encode(newPlaces) {
            defaults.set(data, forKey: placesKey)
        }
    }
}
