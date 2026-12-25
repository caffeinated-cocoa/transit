import SwiftUI
import CoreLocation
import Observation

/// Panel state lives outside the panel so rotating keeps it.
@MainActor
@Observable
final class PanelState {
    enum Level { case collapsed, medium, large }

    var level = ProcessInfo.processInfo.arguments.contains("-nearby") ? Level.medium : .collapsed
    var showingEditor = false
    var showingPlaces = false
    var showingNotices = false
    var showingStatus = false
    /// Set when the location button can't help.
    var locationProblem: Locator.State?

    var presentingSheet: Bool { showingEditor || showingPlaces || showingNotices }
    var expanded: Bool { level != .collapsed }
    /// Follows the panel as it is dragged.
    var height: CGFloat = 0
}

/// Everything that isn't the map: nearby departures, lines, status and settings.
struct HomePanel: View {
    let model: TransitModel
    let locator: Locator
    let live: LiveTransit
    @Bindable var state: PanelState
    let selectedLine: String?
    let onSelect: (Line?) -> Void
    let rowHeight: CGFloat
    @Environment(\.openURL) private var openURL
    @State private var confirmingReset = false

    private var services: [LiveTransit.Service] { LiveTransit.services(for: model.selectedLines) }
    private var failed: [LiveTransit.Service] { services.filter { live.failures[$0] != nil } }
    private var lastUpdate: Date? { services.lazy.compactMap { live.updates[$0] }.first }
    private var status: String {
        if live.demo { return "Simulated" }
        if services.contains(where: { live.updates[$0] == nil && live.failures[$0] == nil }) { return "Updating…" }
        if failed.isEmpty { return "Available" }
        return failed.count == services.count ? "Unavailable" : "Partially Available"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { _ in
            let now = Date.now
            let rows = rows(at: now)
            ZStack(alignment: .top) {
                collapsed(rows ?? [], now: now)
                    .modifier(Reveal(state: state, rowHeight: rowHeight, whenOpen: false))
                VStack(spacing: 0) {
                    titleButton.frame(height: 48).padding(.top, 6)
                    List {
                        Section {
                            if let rows {
                                ForEach(rows) { row in
                                    LineRow(lines: row.lines, title: row.stop, departures: row, selectedLine: selectedLine, now: now) {
                                        pick(row)
                                    }
                                }
                            } else {
                                Button(locator.state == .locating ? "Locating…" : "Use Current Location", systemImage: "location") {
                                    if locator.state == .denied { state.locationProblem = .denied } else { locator.locate() }
                                }
                                .disabled(locator.state == .locating)
                            }
                            // The rest stop too far away to list times.
                            ForEach(farLines(rows ?? [])) { line in
                                LineRow(lines: [line], title: line.serviceName, departures: nil, selectedLine: selectedLine, now: now) {
                                    onSelect(selectedLine == line.id ? nil : line)
                                }
                            }
                        }
                        Section { settings }
                    }
                    .listStyle(.insetGrouped)
                    .contentMargins(.top, 4, for: .scrollContent)
                    .scrollContentBackground(.hidden)
                }
                .modifier(Reveal(state: state, rowHeight: rowHeight, whenOpen: true))
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { state.height = $0 }
        .fullScreenCover(isPresented: $state.showingEditor) {
            LineChooser(model: model, onCancel: { state.showingEditor = false }) { picked in
                model.save(picked, model.places)
                state.showingEditor = false
            }
        }
        .sheet(isPresented: $state.showingPlaces) {
            PlaceEditor(places: Binding(get: { model.places }, set: { model.savePlaces($0) }))
        }
        .sheet(isPresented: $state.showingNotices) {
            NoticesView()
        }
        .alert("Transit Data", isPresented: $state.showingStatus) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusMessage)
        }
        .alert(state.locationProblem == .denied ? "Location Access Is Off" : "Location Not Available", isPresented: Binding(get: { state.locationProblem != nil },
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
                 ? "To see what’s nearby, allow location access in Settings."
                 : "Your location couldn’t be determined, or it’s outside San Francisco.")
        }
    }

    /// Nil until there is somewhere to look from.
    private func rows(at now: Date) -> [Departures.Row]? {
        let home = model.places.first { $0.icon == "house.fill" }.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        guard let origin = locator.coordinate ?? model.previewFocus ?? home else { return nil }
        return Departures.rows(lat: origin.latitude, lon: origin.longitude, lines: model.selectedLines,
                               observations: live.demo ? [] : live.observations,
                               runs: live.demo ? [] : live.recentRuns(at: now), now: now)
    }

    private var title: String {
        let atHome = locator.coordinate == nil && model.previewFocus == nil && model.places.contains { $0.icon == "house.fill" }
        return atHome ? "Near Home" : "Nearby"
    }

    private var titleButton: some View {
        Button {
            withAnimation(.snappy) { state.level = state.expanded ? .collapsed : .medium }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                // Quiet unless something needs attention.
                if !failed.isEmpty { Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(status)
        .accessibilityHint(state.expanded ? "Shows less" : "Shows more")
    }

    /// The closest lines and their next departures.
    @ViewBuilder private func collapsed(_ rows: [Departures.Row], now: Date) -> some View {
        Group {
            if rows.isEmpty {
                titleButton
            } else {
                NearbyStrip(rows: rows, selectedLine: selectedLine, now: now, onPick: pick)
                    .padding(.leading, 22)
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: "Expand") { state.level = .medium }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // Optically centered below the grabber.
        .padding(.top, 10)
        .frame(height: rowHeight)
    }

    private func farLines(_ rows: [Departures.Row]) -> [Line] {
        let near = Set(rows.flatMap(\.lines).map(\.id))
        return model.tracks.map(\.line).filter { line in
            !near.contains(line.id) && !(line.mode == "bart" && rows.contains { $0.lines[0].mode == "bart" })
        }
    }

    /// Picks the row's next line to leave. Tapping again moves on to the others that share the platform.
    private func pick(_ row: Departures.Row) {
        guard let index = row.lines.firstIndex(where: { $0.id == selectedLine }) else { return onSelect(row.next) }
        onSelect(row.lines.count > 1 ? row.lines[(index + 1) % row.lines.count] : nil)
    }

    @ViewBuilder private var settings: some View {
        Button("Edit Lines", systemImage: "slider.horizontal.3") { state.showingEditor = true }
        Button("Saved Places", systemImage: "mappin.and.ellipse") { state.showingPlaces = true }
        Button("Legal Notices", systemImage: "info.circle") { state.showingNotices = true }
        Button { state.showingStatus = true } label: {
            LabeledContent("Transit Data") {
                Text(failed.isEmpty ? lastUpdate.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? status : status)
            }
            .foregroundStyle(.primary)
        }
        #if DEBUG
        Button("Erase All Settings", systemImage: "trash", role: .destructive) { confirmingReset = true }
            .confirmationDialog("Erase All Settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Erase All Settings", role: .destructive) {
                    locator.clear()
                    model.reset()
                }
            } message: {
                Text("This deletes your lines and places, and starts setup again.")
            }
        #endif
    }

    private var statusMessage: String {
        if live.demo { return "Vehicles are simulated. To see live service, add a 511 key in Xcode." }
        var parts = failed.map { "\($0.name): \(live.failures[$0] ?? "")" }
        if services.contains(.muni) { parts.append("Muni locations are provided by 511.") }
        if services.contains(where: { $0 != .muni }) { parts.append("BART and Caltrain locations are estimated from station times.") }
        return parts.joined(separator: "\n")
    }
}

/// Fades between the collapsed and open panel as it is dragged. Only this reads the changing
/// height, and it never affects layout: that would move the panel under the finger again.
private struct Reveal: ViewModifier {
    let state: PanelState
    let rowHeight: CGFloat
    let whenOpen: Bool

    func body(content: Content) -> some View {
        let open = min(max((state.height - rowHeight - 20) / 80, 0), 1)
        content
            .opacity(whenOpen ? open : 1 - open)
            .accessibilityHidden(whenOpen ? open == 0 : open > 0)
    }
}
