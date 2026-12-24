import SwiftUI
import MapKit

struct PlaceEditor: View {
    @Binding var places: [Place]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PlaceRows(places: $places)
                } footer: {
                    Text(PlaceRows.privacy)
                }
            }
            .navigationTitle("Saved Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Home, Work and anywhere else, as rows of a list. Setup and Saved Places share them.
struct PlaceRows: View {
    static let privacy = "Addresses are found using Apple Maps. Your places are stored only on your iPhone."

    @Binding var places: [Place]

    private enum Sheet: Identifiable {
        case find(name: String?, icon: String)
        case edit(Place)
        var id: String {
            switch self {
            case let .find(name, _): "find \(name ?? "")"
            case let .edit(place): place.id.uuidString
            }
        }
    }
    @State private var sheet: Sheet?

    var body: some View {
        Group {
            usual("Home", "house.fill")
            usual("Work", "briefcase.fill")
            ForEach(places.filter { !["house.fill", "briefcase.fill"].contains($0.icon) }, content: row)
            Button { sheet = .find(name: nil, icon: "mappin") } label: { Label("Add Place", systemImage: "plus") }
            ContactCardButton { found, _ in places.replaceByIcon(found) }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .find(name, icon):
                PlaceFinder(name: name, icon: icon) { place in
                    if name == nil { places.append(place) } else { places.replaceByIcon([place]) }
                }
            case let .edit(place):
                NavigationStack { PlaceForm(place: place, onSave: update) { places.removeAll { $0.id == place.id } } }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    @ViewBuilder private func usual(_ name: String, _ icon: String) -> some View {
        if let place = places.first(where: { $0.icon == icon }) {
            row(place)
        } else {
            Button { sheet = .find(name: name, icon: icon) } label: {
                LabeledContent { Text("Add").foregroundStyle(.tint) } label: { label(name, icon) }
            }
        }
    }

    private func row(_ place: Place) -> some View {
        Button { sheet = .edit(place) } label: {
            LabeledContent {
                Image(systemName: "checkmark").foregroundStyle(.secondary).accessibilityLabel("Added")
            } label: { label(place.name, place.icon) }
        }
        .swipeActions {
            Button("Delete", role: .destructive) { places.removeAll { $0.id == place.id } }
        }
    }

    private func label(_ name: String, _ icon: String) -> some View {
        Label { Text(name).foregroundStyle(Color.primary) } icon: { Image(systemName: icon) }
    }

    private func update(_ place: Place) {
        guard let index = places.firstIndex(where: { $0.id == place.id }) else { return }
        places[index] = place
    }
}

/// Finds an address. The keyboard offers the rider's own, as the field says what it's for.
private struct PlaceFinder: View {
    /// Nil for a place that has yet to be named.
    let name: String?
    let icon: String
    let onAdd: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = PlaceSearch()
    @FocusState private var focused: Bool
    @State private var found: Place?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(name == nil ? "Place or Address" : "Address", text: $search.query)
                        .textContentType(.fullStreetAddress)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($focused)
                } footer: {
                    if search.outsideSanFrancisco { Text("This place is outside San Francisco.") }
                }
                Section {
                    ForEach(search.results, id: \.self) { result in
                        Button { choose(result) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.title).foregroundStyle(Color.primary)
                                if !result.subtitle.isEmpty {
                                    Text(result.subtitle).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(name ?? "Add Place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .navigationDestination(item: $found) { place in
                PlaceForm(place: place) { onAdd($0); dismiss() }
            }
            .onAppear { focused = true }
        }
    }

    private func choose(_ result: MKLocalSearchCompletion) {
        search.choose(result) { coordinate, title in
            guard isInSanFrancisco(coordinate) else {
                search.outsideSanFrancisco = true
                return
            }
            let place = Place(name: name ?? title, icon: icon, lat: coordinate.latitude, lon: coordinate.longitude)
            guard name != nil else { return found = place }
            onAdd(place)
            dismiss()
        }
    }
}

/// A place's name and symbol.
private struct PlaceForm: View {
    @State var place: Place
    let onSave: (Place) -> Void
    var onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private static let icons = [
        ("mappin", "Pin"), ("heart.fill", "Heart"), ("star.fill", "Star"), ("fork.knife", "Food"), ("cup.and.saucer.fill", "Coffee"),
        ("dumbbell.fill", "Gym"), ("graduationcap.fill", "School"), ("figure.2", "Friends"), ("house.fill", "Home"), ("briefcase.fill", "Work"),
    ]
    private var name: String { place.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Name", text: $place.name)
            Section("Icon") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                    ForEach(Self.icons, id: \.0) { symbol, title in
                        let selected = place.icon == symbol
                        Button { place.icon = symbol } label: {
                            Image(systemName: symbol)
                                .font(.title3)
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                .frame(width: 44, height: 44)
                                .background(selected ? Color.accentColor.opacity(0.12) : Color.clear, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            if let onDelete {
                Button("Delete Place", role: .destructive) { onDelete(); dismiss() }
            }
        }
        .navigationTitle(onDelete == nil ? "Name" : "Edit Place")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onDelete != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    place.name = name
                    onSave(place)
                    dismiss()
                }
                .disabled(name.isEmpty)
            }
        }
    }
}

@MainActor
private final class PlaceSearch: NSObject, ObservableObject, @preconcurrency MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet { completer.queryFragment = query }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    @Published private(set) var isSearching = false
    @Published var outsideSanFrancisco = false

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194),
            span: MKCoordinateSpan(latitudeDelta: 0.35, longitudeDelta: 0.35)
        )
        completer.region = region
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
        isSearching = false
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
        isSearching = false
    }

    func choose(_ completion: MKLocalSearchCompletion, onSelect: @escaping (CLLocationCoordinate2D, String) -> Void) {
        outsideSanFrancisco = false
        let request = MKLocalSearch.Request(completion: completion)
        request.region = completer.region
        isSearching = true
        MKLocalSearch(request: request).start { [weak self] response, _ in
            Task { @MainActor in
                self?.isSearching = false
                guard let item = response?.mapItems.first else { return }
                onSelect(item.location.coordinate, completion.title)
            }
        }
    }
}
