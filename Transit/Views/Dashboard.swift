import SwiftUI
import CoreLocation

struct Dashboard: View {
    let model: TransitModel
    @Environment(\.scenePhase) private var phase
    @State private var locator = Locator()
    @State private var live: LiveTransit
    @State private var showingEditor = false
    @State private var showingNearby = ProcessInfo.processInfo.arguments.contains("-nearby")
    @State private var showingStatus = false
    @State private var selectedVehicles: VehicleLayout.Group?

    init(model: TransitModel) {
        self.model = model
        _live = State(initialValue: LiveTransit(tracks: model.tracks, preview: model.preview))
    }

    private var services: [LiveTransit.Service] { LiveTransit.services(for: model.selectedLines) }
    private var failed: [LiveTransit.Service] { services.filter { live.failures[$0] != nil } }
    private var lastUpdate: Date? { services.lazy.compactMap { live.updates[$0] }.first }
    private var focus: CLLocationCoordinate2D? {
        locator.coordinate ?? model.previewFocus ?? model.places.first { $0.icon == "house.fill" }
            .map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }
    private var status: String {
        if live.demo { return "Demo" }
        if services.contains(where: { live.updates[$0] == nil && live.failures[$0] == nil }) { return "Updating" }
        if failed.isEmpty { return "Live" }
        return failed.count == services.count ? "Offline" : "Partly live"
    }

    var body: some View {
        MapViewport(
            tracks: model.tracks,
            places: model.places,
            location: locator.point ?? model.previewFocus.map { Schematic.project(lat: $0.latitude, lon: $0.longitude) },
            focus: focus,
            motion: live.motion,
            demo: live.demo,
            onVehicles: { selectedVehicles = $0 }
        )
        .id(model.selection.sorted().joined(separator: ","))
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            HStack {
                Button { showingEditor = true } label: {
                    Label("Lines", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 13).padding(.vertical, 10)
                }
                .accessibilityLabel("Edit lines")
                .glassEffect()
                .sheet(isPresented: $showingEditor) {
                    NetworkEditor(lines: model.lines, selection: model.selection, places: model.places,
                                  onSave: { model.save($0, $1); showingEditor = false },
                                  onCancel: { showingEditor = false })
                }
                Spacer()
                Button { showingNearby = true } label: {
                    Image(systemName: "location.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 42, height: 40)
                }
                .accessibilityLabel("Nearby")
                .glassEffect(.regular, in: Circle())
                .sheet(isPresented: $showingNearby) {
                    Nearby(locator: locator, lines: model.selectedLines, observations: live.observations,
                           runs: { live.recentRuns(at: $0) }, demo: live.demo,
                           places: model.places)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            Button { showingStatus = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(status == "Live" ? Color.green : (!failed.isEmpty ? Color.orange : Color.secondary))
                        .frame(width: 7, height: 7)
                    Text(status).font(.caption.weight(.semibold))
                    if let lastUpdate { Text("· \(lastUpdate, style: .time)").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 13).padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            .glassEffect()
            .padding(.bottom, 12)
            .alert("Transit data", isPresented: $showingStatus) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(statusMessage)
            }
        }
        .sheet(item: $selectedVehicles) { group in
            let line = group.anchor.line
            let destinations = Dictionary(grouping: group.members, by: \.destination)
                .map { (name: $0.key, count: $0.value.count) }.sorted { $0.name < $1.name }
            HStack(alignment: .top, spacing: 12) {
                Text(line.serviceBadge)
                    .font(.caption.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).frame(minWidth: 34, minHeight: 34).background(line.serviceColor, in: Capsule())
                VStack(alignment: .leading, spacing: 3) {
                    Text(line.serviceName).font(.headline)
                    ForEach(destinations, id: \.name) { destination in
                        Text((destination.count > 1 ? "\(destination.count) × " : "")
                             + (destination.name.isEmpty ? "Direction unavailable" : "To \(destination.name)"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(20)
            .presentationDetents([.height(95 + 22 * CGFloat(destinations.count))])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: model.selection) { live.show(model.tracks) }
        .task(id: phase == .active ? services : []) {
            if phase == .active { await live.run(services) }
        }
        .onChange(of: phase, initial: true) {
            if phase == .active, !model.preview { locator.resume() }
        }
    }

    private var statusMessage: String {
        if live.demo { return "These vehicles are simulated. Add a 511 key in Xcode to see live service." }
        var parts = failed.map { "\($0.name): \(live.failures[$0] ?? "")" }
        if services.contains(.muni) { parts.append("Muni positions come from 511.") }
        if services.contains(where: { $0 != .muni }) { parts.append("BART and Caltrain positions are estimated from station times.") }
        return parts.joined(separator: "\n")
    }
}
