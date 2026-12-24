import SwiftUI
import MapKit

struct PlaceEditor: View {
    @Binding var places: [Place]
    @Environment(\.dismiss) private var dismiss
    @StateObject private var search = PlaceSearch()
    @State private var editing: Place?
    @State private var draft: Place?
    @State private var name = ""
    @State private var icon = "mappin"
    @State private var showingForm = false

    private let icons = ["house.fill", "briefcase.fill", "heart.fill", "star.fill", "fork.knife", "mappin"]

    var body: some View {
        NavigationStack {
            List {
                if !search.query.isEmpty {
                    Section("Search San Francisco") {
                        if search.results.isEmpty && !search.isSearching {
                            Text("No matches yet")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(search.results, id: \.self) { result in
                            Button {
                                search.choose(result) { coordinate, suggestedName in
                                    guard isInSanFrancisco(coordinate) else {
                                        search.outsideSanFrancisco = true
                                        return
                                    }
                                    name = suggestedName
                                    icon = "mappin"
                                    let place = Place(name: suggestedName, icon: icon, lat: coordinate.latitude, lon: coordinate.longitude)
                                    draft = place
                                    editing = nil
                                    showingForm = true
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(result.title).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } else if !places.isEmpty {
                    Section("Your places") {
                        ForEach(places) { place in
                            Button {
                                editing = place
                                name = place.name
                                icon = place.icon
                                showingForm = true
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: place.icon)
                                        .foregroundStyle(.tint)
                                        .frame(width: 24)
                                    Text(place.name).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .swipeActions {
                                Button("Delete", role: .destructive) {
                                    places.removeAll { $0.id == place.id }
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "No saved places",
                        systemImage: "mappin.and.ellipse",
                        description: Text("Search for an address or place.")
                    )
                }
                if search.query.isEmpty {
                    Section {
                        ContactCardButton { found, _ in places.replaceByIcon(found) }
                            .frame(maxWidth: .infinity)
                    }
                }
                if search.outsideSanFrancisco {
                    Text("That result is outside San Francisco. Try a nearby address.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Text("Search San Francisco with Apple Maps.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Saved places")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search.query, prompt: "Address or place")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingForm) {
                placeForm
                    .presentationDetents([.medium])
            }
        }
    }

    private var placeForm: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 12) {
                        ForEach(icons, id: \.self) { symbol in
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.title3)
                                    .foregroundStyle(icon == symbol ? Color.accentColor : Color.secondary)
                                    .frame(width: 44, height: 44)
                                    .background(icon == symbol ? Color.accentColor.opacity(0.12) : Color.clear, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
                            .accessibilityAddTraits(icon == symbol ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Edit place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingForm = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let old = editing,
                           let index = places.firstIndex(where: { $0.id == old.id }) {
                            var updated = old
                            updated.name = cleanedName
                            updated.icon = icon
                            places[index] = updated
                        } else if var newPlace = draft {
                            newPlace.name = cleanedName
                            newPlace.icon = icon
                            places.append(newPlace)
                        }
                        showingForm = false
                        draft = nil
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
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
                self?.query = ""
                self?.results = []
            }
        }
    }
}
