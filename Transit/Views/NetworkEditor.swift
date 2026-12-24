import MapKit
import SwiftUI

/// Choose the transit routes and saved places shown on the map.
struct NetworkEditor: View {
    private struct RouteChoice: Identifiable {
        let lines: [Line]
        var id: String { lines.map(\.id).sorted().joined(separator: "+") }
        var badge: String {
            if lines[0].mode == "bart" { return "BART" }
            guard lines.count > 1 else { return lines[0].badge }
            return lines[0].id + "·R"
        }
        var title: String {
            lines[0].mode == "bart" ? "Daly City ↔ Embarcadero"
                : lines[0].name + (lines.count == 2 ? " + Rapid" : "")
        }
        func isSelected(in selection: Set<String>) -> Bool {
            if lines[0].mode == "bart" { return lines.contains { selection.contains($0.id) } }
            return lines.allSatisfy { selection.contains($0.id) }
        }
    }

    let lines: [Line]
    let onSave: (Set<String>, [Place]) -> Void
    let onCancel: (() -> Void)?

    @State private var selected: Set<String>
    @State private var savedPlaces: [Place]
    @State private var query = ""
    @State private var showingPlaces = false
    @State private var showingNotices = false

    init(
        lines: [Line],
        selection: Set<String>,
        places: [Place],
        onSave: @escaping (Set<String>, [Place]) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.lines = lines
        self.onSave = onSave
        self.onCancel = onCancel
        _selected = State(initialValue: selection)
        _savedPlaces = State(initialValue: places)
    }

    private let sections: [(String, String)] = [
        ("Muni Metro", "metro"),
        ("Streetcar", "streetcar"),
        ("Bus", "bus"),
        ("Cable Car", "cable"),
        ("BART", "bart"),
        ("Caltrain", "train"),
    ]

    private var routes: [RouteChoice] {
        let buses = lines.filter { $0.mode == "bus" }
        var consumed = Set<String>()
        var choices = [RouteChoice]()
        for line in buses {
            guard !consumed.contains(line.id) else { continue }
            let counterpartID = line.id.hasSuffix("R") ? String(line.id.dropLast()) : line.id + "R"
            let counterpart = buses.first { $0.id == counterpartID }
            if let counterpart {
                let pair = [line, counterpart].sorted { lhs, rhs in
                    !lhs.id.hasSuffix("R") && rhs.id.hasSuffix("R")
                }
                consumed.formUnion(pair.map { $0.id })
                choices.append(RouteChoice(lines: pair))
            } else {
                consumed.insert(line.id)
                choices.append(RouteChoice(lines: [line]))
            }
        }
        choices += lines.filter { $0.mode != "bus" && $0.mode != "bart" }.map { RouteChoice(lines: [$0]) }
        let bart = lines.filter { $0.mode == "bart" }
        if !bart.isEmpty { choices.append(RouteChoice(lines: bart)) }
        return choices.sorted { $0.badge.localizedStandardCompare($1.badge) == .orderedAscending }
    }

    var body: some View {
        let choices = routes
        let count = choices.filter { $0.lines.contains { selected.contains($0.id) } }.count
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredLines = choices.filter { choice in
            needle.isEmpty
                || choice.lines.contains { line in
                    [line.name, line.id, line.mode, choice.title].contains { $0.localizedCaseInsensitiveContains(needle) }
                }
        }
        return NavigationStack {
            List {
                if needle.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Pick the lines you ride.")
                                .font(.title2.weight(.semibold))
                            Text(count == 0 ? "Try 3–10 to start." : "\(count) selected")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 12) {
                                Button {
                                    showingPlaces = true
                                } label: {
                                    Label("Saved places", systemImage: "mappin.and.ellipse")
                                        .labelStyle(.titleAndIcon)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .fixedSize()
                                }
                                .buttonStyle(.bordered)
                                Button("Use example lines") {
                                    selected = Set(["22", "24", "F", "J", "K", "L", "M", "N"])
                                        .intersection(Set(lines.map(\.id)))
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 7)
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }

                }
                ForEach(sections, id: \.1) { title, mode in
                    let rows = filteredLines.filter { $0.lines[0].mode == mode }
                    if !rows.isEmpty {
                        Section(title) {
                            ForEach(rows) { route in
                                Button {
                                    if route.isSelected(in: selected) {
                                        route.lines.forEach { selected.remove($0.id) }
                                    } else {
                                        route.lines.forEach { selected.insert($0.id) }
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(route.badge)
                                            .font(.caption.weight(.bold))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.7)
                                            .foregroundStyle(.white)
                                            .frame(minWidth: 34, minHeight: 34)
                                            .padding(.horizontal, route.badge.count > 2 ? 6 : 0)
                                            .background(route.lines[0].serviceColor, in: Capsule())
                                        Text(route.title)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        Spacer(minLength: 8)
                                        if route.isSelected(in: selected) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(.tint)
                                        } else {
                                            Image(systemName: "circle")
                                                .font(.title3)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(
                                    route.isSelected(in: selected) ? .isSelected : [])
                            }
                        }
                    }
                }

                if filteredLines.isEmpty {
                    ContentUnavailableView.search(text: needle)
                } else if needle.isEmpty {
                    Section {
                        Button("About and notices") { showingNotices = true }
                            .foregroundStyle(.secondary)
                    } footer: {
                        Text("No location access needed. Places are saved on this device.")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search lines")
            .navigationTitle("Your network")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(selected, savedPlaces) }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
                }
            }
            .sheet(isPresented: $showingPlaces) {
                PlaceEditor(places: $savedPlaces)
            }
            .sheet(isPresented: $showingNotices) {
                NavigationStack {
                    ScrollView {
                        Text(noticesText)
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle("Notices")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingNotices = false }
                        }
                    }
                }
            }
        }
    }

    private var noticesText: String {
        guard let url = Bundle.main.url(forResource: "Notices", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            return "Third-party notices are not available."
        }
        return text
    }

}
