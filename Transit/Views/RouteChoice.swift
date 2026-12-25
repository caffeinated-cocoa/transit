import SwiftUI

/// What the rider picks as one line: a bus with its Rapid, or all of BART.
struct RouteChoice: Identifiable {
    /// Kinds of service, in the order they're listed.
    static let sections: [(String, String)] = [
        ("Muni Metro", "metro"),
        ("BART", "bart"),
        ("Caltrain", "train"),
        ("Streetcar", "streetcar"),
        ("Cable Car", "cable"),
        ("Bus", "bus"),
    ]

    let lines: [Line]
    var id: String { lines.map(\.id).sorted().joined(separator: "+") }
    var badge: String {
        if lines[0].mode == "bart" { return "BART" }
        guard lines.count > 1 else { return lines[0].badge }
        return lines[0].id + "·R"
    }
    var title: String {
        lines[0].mode == "bart" ? "Daly City ↔ Embarcadero" : lines[0].mode == "train" ? "San Francisco ↔ Peninsula"
            : lines[0].name + (lines.count == 2 ? " + Rapid" : "")
    }

    func isSelected(in selection: Set<String>) -> Bool {
        if lines[0].mode == "bart" { return lines.contains { selection.contains($0.id) } }
        return lines.allSatisfy { selection.contains($0.id) }
    }

    func toggled(in selection: Set<String>) -> Set<String> {
        let ids = lines.map(\.id)
        return isSelected(in: selection) ? selection.subtracting(ids) : selection.union(ids)
    }

    /// An empty search matches everything.
    func matches(_ search: String) -> Bool {
        search.isEmpty || lines.contains { line in
            [line.name, line.id, line.mode, title].contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    /// Sorted by badge.
    static func all(in lines: [Line]) -> [RouteChoice] {
        let buses = lines.filter { $0.mode == "bus" }
        var consumed = Set<String>()
        var choices = [RouteChoice]()
        for line in buses where !consumed.contains(line.id) {
            let counterpartID = line.id.hasSuffix("R") ? String(line.id.dropLast()) : line.id + "R"
            let pair = [line] + buses.filter { $0.id == counterpartID }
            consumed.formUnion(pair.map(\.id))
            choices.append(RouteChoice(lines: pair.sorted { !$0.id.hasSuffix("R") && $1.id.hasSuffix("R") }))
        }
        choices += lines.filter { $0.mode != "bus" && $0.mode != "bart" }.map { RouteChoice(lines: [$0]) }
        let bart = lines.filter { $0.mode == "bart" }
        if !bart.isEmpty { choices.append(RouteChoice(lines: bart)) }
        return choices.sorted { $0.badge.localizedStandardCompare($1.badge) == .orderedAscending }
    }
}

/// Lines to choose from, grouped by kind of service.
struct RouteRows: View {
    let choices: [RouteChoice]
    /// Listed first, so they are easy to find and remove.
    var yours: [RouteChoice] = []
    @Binding var selected: Set<String>
    var onToggle: (RouteChoice) -> Void = { _ in }

    var body: some View {
        if !yours.isEmpty {
            Section("Your Lines") { ForEach(yours, content: row) }
        }
        let first = Set(yours.map(\.id))
        ForEach(RouteChoice.sections, id: \.1) { title, mode in
            let rows = choices.filter { $0.lines[0].mode == mode && !first.contains($0.id) }
            if !rows.isEmpty {
                Section(title) { ForEach(rows, content: row) }
            }
        }
    }

    private func row(_ route: RouteChoice) -> some View {
        let on = route.isSelected(in: selected)
        return Button {
            selected = route.toggled(in: selected)
            onToggle(route)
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
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
