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
    /// Metro lines at one platform that the rider has spread out into rows of their own.
    var split: Set<String> = []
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
        // Every second, so that minutes turn over along with those on the map.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let now = Date.now
            let rows = rows(at: now)
            ZStack(alignment: .top) {
                collapsed(rows ?? [], now: now)
                    .modifier(Reveal(state: state, rowHeight: rowHeight, whenOpen: false))
                VStack(spacing: 0) {
                    titleButton.frame(height: 48).padding(.top, state.level == .large ? 14 : 6)
                    ScrollViewReader { scroll in List {
                        Section { edits }
                        Section {
                            if let rows {
                                ForEach(rows) { row in
                                    LineRow(lines: row.lines, title: row.stop, departures: row, loading: loading(row, at: now),
                                            selectedLine: selectedLine, now: now) {
                                        let shrinks = state.level == .large && row.lines.count == 1
                                        pick(row)
                                        // The panel is about to be half as tall. Keep the row in view.
                                        if shrinks { keep(row.id, in: scroll) }
                                    }
                                }
                            } else {
                                Button(locator.state == .locating ? "Locating…" : "Use Current Location", systemImage: "location") {
                                    if locator.state == .denied { state.locationProblem = .denied } else { locator.locate() }
                                }
                                .disabled(locator.state == .locating)
                                ForEach(model.tracks.map(\.line)) { line in
                                    LineRow(lines: [line], title: line.serviceName, departures: nil, selectedLine: selectedLine, now: now) {
                                        onSelect(selectedLine == line.id ? nil : line)
                                    }
                                }
                            }
                        }
                        Section { settings } footer: {
                            if credits511 { credit.frame(maxWidth: .infinity) }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .contentMargins(.top, 4, for: .scrollContent)
                    .listSectionSpacing(16)
                    .scrollContentBackground(.hidden) }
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

    /// Lines that share a row also share a service.
    private func loading(_ row: Departures.Row, at now: Date) -> Bool {
        live.isLoading(LiveTransit.Service(row.lines[0]), at: now)
    }

    /// Nil until there is somewhere to look from.
    private func rows(at now: Date) -> [Departures.Row]? {
        let home = model.places.first { $0.icon == "house.fill" }.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        guard let origin = locator.coordinate ?? model.previewFocus ?? home else { return nil }
        let rows = Departures.rows(lat: origin.latitude, lon: origin.longitude, lines: model.selectedLines,
                               observations: live.demo ? [] : live.observations,
                               runs: live.demo ? [] : live.recentRuns(at: now), now: now)
        return rows.flatMap { state.split.contains($0.id) ? $0.split : [$0] }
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
                NearbyStrip(rows: rows, selectedLine: selectedLine, now: now, loading: { loading($0, at: now) }, onPick: pick)
                    .padding(.leading, 22)
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: "Expand") { state.level = .medium }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // Optically centered below the grabber.
        .padding(.top, 10)
        .frame(height: rowHeight)
        .overlay(alignment: .bottom) {
            // In the room the panel has below its rows, above the home indicator.
            if credits511 { credit.offset(y: 12) }
        }
    }

    /// 511's terms require its credit and link near its data. BART has its own feed.
    private var credits511: Bool { !live.demo && services.contains { $0 != .bart } }

    private var credit: some View {
        Link("Data provided by 511.org", destination: URL(string: "https://www.511.org")!)
            .font(.caption2)
            .tint(.secondary)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Lines that share a platform spread out first, to pick one of them.
    private func pick(_ row: Departures.Row) {
        guard row.lines.count == 1 else { return withAnimation(.snappy) { _ = state.split.insert(row.id) } }
        onSelect(selectedLine == row.lines[0].id ? nil : row.lines[0])
    }

    private func keep(_ row: String, in scroll: ScrollViewProxy) {
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { scroll.scrollTo(row, anchor: .center) }
        }
    }

    private var edits: some View {
        HStack(spacing: 10) {
            edit("Edit Lines", icon: "slider.horizontal.3") { state.showingEditor = true }
            edit("Edit Places", icon: "mappin.and.ellipse") { state.showingPlaces = true }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .buttonSizing(.flexible)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func edit(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title).foregroundStyle(Color.primary) } icon: { Image(systemName: icon).foregroundStyle(.tint) }
        }
    }

    @ViewBuilder private var settings: some View {
        Button("Legal Notices", systemImage: "info.circle") { state.showingNotices = true }
        Button { state.showingStatus = true } label: {
            LabeledContent {
                Text(failed.isEmpty ? lastUpdate.map { "Updated \($0.formatted(date: .omitted, time: .shortened))" } ?? status : status)
                    .foregroundStyle(Color.secondary)
            } label: {
                Label("Transit Data", systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(.tint)
            }
        }
        #if DEBUG
        Button("Clear Settings", systemImage: "arrow.counterclockwise") { confirmingReset = true }
            .confirmationDialog("Clear Settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
                Button("Clear Settings", role: .destructive) {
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
