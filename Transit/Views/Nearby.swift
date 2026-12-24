import SwiftUI
import CoreLocation

/// Departure boards around the rider or a saved place, as list sections.
struct Nearby: View {
    let locator: Locator
    let places: [Place]
    let state: PanelState
    let boards: [Departures.Board]?
    let now: Date

    var body: some View {
        let place = state.place(places: places, locator: locator)
        Section {
            if !places.isEmpty || locator.point != nil {
                originMenu(place)
            }
            if boards != nil {
                Picker("Direction", selection: Bindable(state).downtown) {
                    Text("Downtown").tag(true)
                    Text("Other ways").tag(false)
                }
                .pickerStyle(.segmented)
            }
        } footer: {
            if boards != nil, place == nil, locator.state == .denied || locator.state == .unavailable {
                Text(promptText)
            }
        }
        if let boards {
            let shown = boards.filter { $0.downtown == state.downtown }
            ForEach(shown) { board in
                Section {
                    ForEach(board.options) { row($0) }
                } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(board.name).font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Label("\(board.walkMinutes) min", systemImage: "figure.walk")
                            .accessibilityLabel("About \(board.walkMinutes) minute walk")
                    }
                    .textCase(nil)
                    .listRowInsets(EdgeInsets(top: 10, leading: 22, bottom: 2, trailing: 22))
                }
            }
            if shown.isEmpty {
                ContentUnavailableView("No nearby stops", systemImage: "tram",
                                       description: Text("None of your lines stop nearby this way."))
            }
        } else {
            locationPrompt
        }
    }

    private func originMenu(_ place: Place?) -> some View {
        Menu {
            Button("My location", systemImage: "location") {
                state.choose(nil)
                if locator.point == nil { locator.locate() }
            }
            ForEach(places) { saved in
                Button(saved.name, systemImage: saved.icon) { state.choose(saved.id) }
            }
            if locator.point != nil {
                Divider()
                Button("Stop using location", systemImage: "location.slash") {
                    state.choose(nil)
                    locator.clear()
                }
            }
        } label: {
            Label(place?.name ?? "My location", systemImage: place?.icon ?? "location.fill")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
    }

    private func row(_ option: Departures.Option) -> some View {
        HStack(spacing: 12) {
            LineBadge(line: option.line)
            VStack(alignment: .leading, spacing: 2) {
                Text(Departures.displayName(option.destination)).font(.subheadline).lineLimit(2)
                if !option.times.isEmpty {
                    Text("Departs in \(countdown(option.times)) min")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if let leave = option.leaveText(at: now) {
                Text(leave).font(.headline).monospacedDigit()
            } else {
                Text(option.times.isEmpty ? "No live times" : "Tight to catch")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func countdown(_ times: [Date]) -> String {
        times.map {
            let minutes = max(0, Int($0.timeIntervalSince(now) / 60))
            return minutes == 0 ? "<1" : String(minutes)
        }.joined(separator: ", ")
    }

    private var locationPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: locator.state == .denied ? "location.slash" : "location")
                .font(.largeTitle).foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text(promptText).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button {
                state.choose(nil)
                locator.locate()
            } label: {
                Text(locator.state == .locating ? "Finding you…" : "Use my location")
            }
            .buttonStyle(.borderedProminent)
            .disabled(locator.state == .locating)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var promptText: String {
        switch locator.state {
        case .idle: "Show where you are on the map and find nearby stops."
        case .locating: "Getting your location…"
        case .denied: "Location access is off. Allow it in Settings, then try again."
        case .unavailable: "Couldn’t get a San Francisco location. Try again."
        }
    }
}

extension Departures.Option {
    /// Nil when there is nothing catchable.
    func leaveText(at now: Date) -> String? {
        catchable(at: now).map {
            let wait = max(0, max(0, Int($0.timeIntervalSince(now) / 60)) - walkMinutes)
            return wait == 0 ? "Leave now" : "Leave in \(wait) min"
        }
    }
}

struct LineBadge: View {
    let line: Line
    var compact = false

    var body: some View {
        Text(line.serviceBadge)
            .font((compact ? Font.footnote : .subheadline).bold())
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.white)
            .padding(.horizontal, line.serviceBadge.count > 2 ? 8 : 2)
            .frame(minWidth: compact ? 26 : 32, minHeight: compact ? 26 : 32)
            .background(line.serviceColor, in: Capsule())
    }
}
