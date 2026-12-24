import SwiftUI
import CoreLocation
import Observation

/// Panel state lives outside the panel so rotating keeps it.
@MainActor
@Observable
final class PanelState {
    enum Level { case collapsed, medium, large }

    var level = ProcessInfo.processInfo.arguments.contains("-nearby") ? Level.medium : .collapsed
    var downtown = true
    private var placeID: UUID?
    private var choseOrigin = false
    var showingEditor = false
    var showingPlaces = false
    var showingNotices = false
    var showingStatus = false
    /// Set when the location button can't help.
    var locationProblem: Locator.State?

    var presentingSheet: Bool { showingEditor || showingPlaces || showingNotices }
    var expanded: Bool { level != .collapsed }

    /// Nil means the device location. A saved home is used until the rider chooses.
    func place(places: [Place], locator: Locator) -> Place? {
        if choseOrigin { return places.first { $0.id == placeID } }
        return locator.point == nil ? places.first { $0.icon == "house.fill" } : nil
    }

    func choose(_ id: UUID?) {
        placeID = id
        choseOrigin = true
    }
}

/// Everything that isn't the map: nearby departures, lines, status and settings.
struct HomePanel: View {
    let model: TransitModel
    let locator: Locator
    let live: LiveTransit
    @Bindable var state: PanelState
    @Binding var selectedLine: String?
    let rowHeight: CGFloat
    @Environment(\.openURL) private var openURL
    @State private var height: CGFloat = 0

    private var services: [LiveTransit.Service] { LiveTransit.services(for: model.selectedLines) }
    private var failed: [LiveTransit.Service] { services.filter { live.failures[$0] != nil } }
    private var lastUpdate: Date? { services.lazy.compactMap { live.updates[$0] }.first }
    private var status: String {
        if live.demo { return "Demo" }
        if services.contains(where: { live.updates[$0] == nil && live.failures[$0] == nil }) { return "Updating" }
        if failed.isEmpty { return "Live" }
        return failed.count == services.count ? "Offline" : "Partly live"
    }
    private var statusColor: Color {
        status == "Live" ? .green : (!failed.isEmpty ? .orange : .secondary)
    }

    var body: some View {
        // Fades the details in as the panel is dragged open.
        let reveal = min(max((height - rowHeight - 20) / 80, 0), 1)
        TimelineView(.periodic(from: .now, by: 10)) { _ in
            let now = Date.now
            let boards = boards(at: now)
            VStack(spacing: 0) {
                header(boards, now: now)
                List {
                    Nearby(locator: locator, places: model.places, state: state,
                           boards: boards, now: now)
                        .listRowInsets(EdgeInsets(top: 4, leading: 22, bottom: 4, trailing: 22))
                    .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    Group {
                        lineSection
                        settingsSection
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 22, bottom: 4, trailing: 22))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .listSectionSpacing(0)
                .contentMargins(.top, 0, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .opacity(reveal)
                .allowsHitTesting(reveal > 0)
                .accessibilityHidden(reveal == 0)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        .sheet(isPresented: $state.showingEditor) {
            NetworkEditor(lines: model.lines, selection: model.selection, places: model.places,
                          onSave: { model.save($0, $1); state.showingEditor = false },
                          onCancel: { state.showingEditor = false })
        }
        .sheet(isPresented: $state.showingPlaces) {
            PlaceEditor(places: Binding(get: { model.places }, set: { model.savePlaces($0) }))
        }
        .sheet(isPresented: $state.showingNotices) {
            NoticesView()
        }
        .alert("Transit data", isPresented: $state.showingStatus) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusMessage)
        }
        .alert("Location", isPresented: Binding(get: { state.locationProblem != nil },
                                                set: { if !$0 { state.locationProblem = nil } }),
               presenting: state.locationProblem) { problem in
            if problem == .denied {
                Button("Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { problem in
            Text(problem == .denied
                 ? "Location access is off. Allow it in Settings, then try again."
                 : "Couldn’t get a San Francisco location. Try again.")
        }
    }

    private func boards(at now: Date) -> [Departures.Board]? {
        let origin: (lat: Double, lon: Double)?
        if let place = state.place(places: model.places, locator: locator) {
            origin = (place.lat, place.lon)
        } else {
            origin = (locator.coordinate ?? model.previewFocus).map { ($0.latitude, $0.longitude) }
        }
        return origin.map {
            Departures.boards(lat: $0.lat, lon: $0.lon, lines: model.selectedLines,
                              observations: live.demo ? [] : live.observations,
                              runs: live.demo ? [] : live.recentRuns(at: now), now: now)
        }
    }

    private struct Glance: Identifiable {
        let line: Line
        let departure: Date?
        var id: String { line.id }
    }

    /// Up to three nearby lines: those you can catch soonest, then the closest.
    private func glances(_ boards: [Departures.Board]?, now: Date) -> [Glance] {
        let options = (boards ?? []).flatMap(\.options).map { Glance(line: $0.line, departure: $0.catchable(at: now)) }
        let timed = options.filter { $0.departure != nil }.sorted { $0.departure! < $1.departure! }
        var seen: Set<String> = []
        return Array((timed + options.filter { $0.departure == nil }).filter { seen.insert($0.id).inserted }.prefix(3))
    }

    private func header(_ boards: [Departures.Board]?, now: Date) -> some View {
        let glances = state.expanded ? [] : glances(boards, now: now)
        return Button {
            withAnimation(.snappy) { state.level = state.expanded ? .collapsed : .medium }
        } label: {
            HStack(spacing: 0) {
                if glances.isEmpty {
                    Text("Nearby").font(.headline)
                }
                ForEach(glances) { glance in
                    HStack(spacing: 7) {
                        LineBadge(line: glance.line, compact: true)
                        if let departure = glance.departure {
                            let minutes = Int(departure.timeIntervalSince(now) / 60)
                            Text(minutes < 1 ? "Now" : "\(minutes) min")
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                                .contentTransition(.numericText())
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                // Quiet unless something needs attention.
                if !failed.isEmpty {
                    Image(systemName: "wifi.exclamationmark").font(.subheadline).foregroundStyle(.orange)
                        .padding(.leading, 8)
                        .accessibilityHidden(true)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 16)
            // Optically centered below the grabber.
            .padding(.top, 8)
            .frame(maxWidth: .infinity, minHeight: state.expanded ? 48 : rowHeight, maxHeight: state.expanded ? 48 : rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(status)
        .accessibilityHint(state.expanded ? "Collapses the panel" : "Expands the panel")
    }

    private var lineSection: some View {
        Section {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(model.tracks, id: \.line.id) { track in
                        let selected = selectedLine == track.line.id
                        Button {
                            selectedLine = selected ? nil : track.line.id
                            // Get out of the way of the line just picked.
                            if !selected { withAnimation(.snappy) { state.level = .collapsed } }
                        } label: {
                            LineBadge(line: track.line)
                                .padding(3)
                                .overlay { if selected { Capsule().stroke(Color.primary, lineWidth: 2) } }
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(track.line.serviceName == track.line.serviceBadge
                                            ? track.line.serviceName
                                            : "\(track.line.serviceBadge), \(track.line.serviceName)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var settingsSection: some View {
        Section {
            Button {
                state.showingStatus = true
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(status)
                    if let lastUpdate { Text("· \(lastUpdate, style: .time)").foregroundStyle(.secondary) }
                }
            }
            Button("Lines", systemImage: "slider.horizontal.3") { state.showingEditor = true }
            Button("Saved places", systemImage: "mappin.and.ellipse") { state.showingPlaces = true }
            Button("About and notices", systemImage: "info.circle") { state.showingNotices = true }
        }
        .foregroundStyle(.primary)
    }

    private var statusMessage: String {
        if live.demo { return "These vehicles are simulated. Add a 511 key in Xcode to see live service." }
        var parts = failed.map { "\($0.name): \(live.failures[$0] ?? "")" }
        if services.contains(.muni) { parts.append("Muni positions come from 511.") }
        if services.contains(where: { $0 != .muni }) { parts.append("BART and Caltrain positions are estimated from station times.") }
        return parts.joined(separator: "\n")
    }
}
