import SwiftUI
import MapKit

struct PlaceEditor: View {
    @Binding var places: [Place]
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: PlaceSheet?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PlaceRows(places: $places, sheet: $sheet)
                } footer: {
                    Text(PlaceRows.privacy)
                }
            }
            .navigationTitle("Edit Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", role: .confirm) { dismiss() }
                }
            }
            .placeSheet($sheet, places: $places)
        }
    }
}

/// What a tap on a place's row opens.
enum PlaceSheet: Identifiable {
    /// The name is nil for a place that has yet to be named.
    case find(name: String?, icon: String, isNew: Bool = true)
    /// Home and Work have only an address, so they go to `find` instead.
    case edit(Place)

    var id: String {
        switch self {
        case let .find(name, _, _): "find \(name ?? "")"
        case let .edit(place): place.id.uuidString
        }
    }
}

extension View {
    /// Goes on the list and never on its rows: every row would present a sheet of its own.
    func placeSheet(_ sheet: Binding<PlaceSheet?>, places: Binding<[Place]>) -> some View {
        self.sheet(item: sheet) { item in
            NavigationStack {
                switch item {
                case let .find(name, icon, isNew):
                    NewPlace(name: name, icon: icon, isNew: isNew) { place in
                        if name == nil { places.wrappedValue.append(place) } else { places.wrappedValue.replaceByIcon([place]) }
                    }
                case let .edit(place):
                    EditPlace(place: place) { changed in
                        guard let index = places.wrappedValue.firstIndex(where: { $0.id == changed.id }) else { return }
                        places.wrappedValue[index] = changed
                    } onDelete: {
                        places.wrappedValue.removeAll { $0.id == place.id }
                    }
                }
            }
        }
        // Places saved before addresses were kept.
        .task {
            for place in places.wrappedValue where place.address == nil {
                let item = try? await MKReverseGeocodingRequest(location: CLLocation(latitude: place.lat, longitude: place.lon))?.mapItems.first
                guard let address = item?.address?.shortAddress, let index = places.wrappedValue.firstIndex(where: { $0.id == place.id }) else { continue }
                places.wrappedValue[index].address = address
            }
        }
    }
}

private extension Place {
    /// Home and Work keep their names and symbols.
    var isUsual: Bool { ["house.fill", "briefcase.fill"].contains(icon) }
}

/// Home, Work and anywhere else, as rows of a list. Setup and Edit Places share them.
struct PlaceRows: View {
    static let privacy = "Addresses are found using Apple Maps. Your places are saved on your iPhone and in its backups."

    @Binding var places: [Place]
    @Binding var sheet: PlaceSheet?

    var body: some View {
        usual("Home", "house.fill")
        usual("Work", "briefcase.fill")
        ForEach(places.filter { !$0.isUsual }, content: row)
        Button("Add Place", systemImage: "plus") { sheet = .find(name: nil, icon: "mappin") }
        ContactCardButton { found, _ in places.replaceByIcon(found) }
    }

    @ViewBuilder private func usual(_ name: String, _ icon: String) -> some View {
        if let place = places.first(where: { $0.icon == icon }) {
            row(place)
        } else {
            Button { sheet = .find(name: name, icon: icon) } label: {
                LabeledContent { Text("Add").foregroundStyle(.tint) } label: { label(name, icon, nil) }
            }
        }
    }

    private func row(_ place: Place) -> some View {
        Button { sheet = place.isUsual ? .find(name: place.name, icon: place.icon, isNew: false) : .edit(place) } label: {
            LabeledContent { Text("Edit") } label: { label(place.name, place.icon, place.address) }
        }
        .swipeActions {
            Button("Delete", role: .destructive) { places.removeAll { $0.id == place.id } }
        }
    }

    private func label(_ name: String, _ icon: String, _ address: String?) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(name).foregroundStyle(Color.primary)
                if let address, address != name { Text(address).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1) }
            }
        } icon: {
            Image(systemName: icon)
        }
    }
}

/// Finds somewhere, then asks for a name unless it's Home or Work.
private struct NewPlace: View {
    let name: String?
    let icon: String
    let isNew: Bool
    let onAdd: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var found: Place?

    var body: some View {
        PlaceFinder(prompt: name.map { "\($0) Address" } ?? "Place or Address") { title, coordinate in
            let place = Place(name: name ?? title, icon: icon, lat: coordinate.latitude, lon: coordinate.longitude, address: title)
            guard name != nil else { return found = place }
            onAdd(place)
            dismiss()
        }
        .navigationTitle(name.map { isNew ? "Add \($0)" : "Change \($0)" } ?? "Add Place")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
            }
        }
        .navigationDestination(item: $found) { place in
            NamePlace(place: place) { onAdd($0); dismiss() }
        }
    }
}

private struct NamePlace: View {
    @State var place: Place
    let onAdd: (Place) -> Void

    var body: some View {
        Form { PlaceFields(place: $place) }
            .navigationTitle("Name and Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", role: .confirm) { onAdd(place.trimmed) }
                        .disabled(place.trimmed.name.isEmpty)
                }
            }
    }
}

private struct EditPlace: View {
    @State var place: Place
    let onSave: (Place) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var finding = false

    var body: some View {
        Form {
            PlaceFields(place: $place)
            Section {
                if let address = place.address { Text(address) }
                Button("Change Address") { finding = true }
            }
            Section {
                Button("Delete Place", role: .destructive) { onDelete(); dismiss() }
            }
        }
        .navigationTitle("Edit Place")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", role: .confirm) { onSave(place.trimmed); dismiss() }
                    .disabled(place.trimmed.name.isEmpty)
            }
        }
        .navigationDestination(isPresented: $finding) {
            PlaceFinder(prompt: "Address") { title, coordinate in
                place.lat = coordinate.latitude
                place.lon = coordinate.longitude
                place.address = title
                finding = false
            }
            .navigationTitle("Change Address")
        }
    }
}

private extension Place {
    var trimmed: Place {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }
}

/// A place's name and symbol.
private struct PlaceFields: View {
    @Binding var place: Place

    private static let icons = [
        ("mappin", "Pin"), ("heart.fill", "Heart"), ("star.fill", "Star"), ("fork.knife", "Food"), ("cup.and.saucer.fill", "Coffee"),
        ("dumbbell.fill", "Gym"), ("graduationcap.fill", "School"), ("figure.2", "Friends"), ("cart.fill", "Shopping"), ("cross.fill", "Health"),
    ]

    var body: some View {
        Section("Name") {
            TextField("Name", text: $place.name)
        }
        Section("Icon") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                ForEach(Self.icons, id: \.0) { symbol, title in
                    let selected = place.icon == symbol
                    Button { place.icon = symbol } label: {
                        Image(systemName: symbol)
                            .font(.title3)
                            .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .frame(width: 44, height: 44)
                            .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// The system's search field over a list of matches in San Francisco.
private struct PlaceFinder: View {
    var prompt = "Place or Address"
    let onChoose: (String, CLLocationCoordinate2D) -> Void

    @State private var search = PlaceSearch()
    @FocusState private var typing: Bool

    var body: some View {
        List(search.results, id: \.self) { result in
            Button { choose(result) } label: {
                VStack(alignment: .leading) {
                    Text(result.title)
                    if !result.subtitle.isEmpty {
                        Text(result.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(Color.primary)
            }
        }
        .listStyle(.plain)
        .overlay {
            switch search.state {
            case .idle, .searching, .found: EmptyView()
            case .empty: ContentUnavailableView.search(text: search.query)
            case .failed:
                ContentUnavailableView("Search Not Available", systemImage: "wifi.slash",
                                       description: Text("Check your internet connection and try again."))
            }
        }
        .searchable(text: $search.query,
                    placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        .searchFocused($typing)
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .task {
            // Brings up the keyboard. A page sliding in ignores this until it settles.
            for _ in 0..<8 where !typing {
                typing = true
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        .textContentType(.fullStreetAddress)
        .autocorrectionDisabled()
        .navigationBarTitleDisplayMode(.inline)
        .alert(search.problem ?? "", isPresented: Binding { search.problem != nil } set: { if !$0 { search.problem = nil } }) {
            Button("OK") {}
        }
    }

    private func choose(_ result: MKLocalSearchCompletion) {
        Task {
            guard let coordinate = await search.coordinate(of: result) else { return }
            onChoose(result.title, coordinate)
        }
    }
}

@MainActor @Observable
private final class PlaceSearch: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
    enum State { case idle, searching, found, empty, failed }

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                completer.cancel()
                results = []
                state = .idle
            } else {
                // Earlier matches stay until the next ones arrive.
                if results.isEmpty, state != .empty { state = .searching }
                completer.queryFragment = streetAddress(query)
            }
        }
    }
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var state = State.idle
    var problem: String?

    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 37.7649, longitude: -122.4394),
            span: MKCoordinateSpan(latitudeDelta: 0.13, longitudeDelta: 0.17)
        )
        completer.regionPriority = .required
        completer.resultTypes = [.address, .pointOfInterest]
        completer.delegate = self
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        guard state != .idle else { return }
        results = completer.results
        state = results.isEmpty ? .empty : .found
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        guard state != .idle else { return }
        results = []
        // Finding nothing also arrives as an error.
        state = (error as? MKError)?.code == .placemarkNotFound ? .empty : .failed
    }

    /// Where a match is, or nil with the problem to show.
    func coordinate(of completion: MKLocalSearchCompletion) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request(completion: completion)
        request.region = completer.region
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            problem = "This Place Couldn’t Be Found"
            return nil
        }
        guard isInSanFrancisco(item.location.coordinate) else {
            problem = "This Place Is Outside San Francisco"
            return nil
        }
        return item.location.coordinate
    }
}
