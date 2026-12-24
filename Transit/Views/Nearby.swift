import SwiftUI

/// A line in the panel's table, with departures when it stops nearby.
struct LineRow: View {
    let lines: [Line]
    let title: String
    let departures: Departures.Row?
    let selectedLine: String?
    let now: Date
    let action: () -> Void

    var body: some View {
        let selected = lines.contains { $0.id == selectedLine }
        Button(action: action) {
            HStack(spacing: 12) {
                LineBadges(lines: lines, selected: selectedLine)
                    .frame(minWidth: 62, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .lineLimit(1)
                    if let departures {
                        Group {
                            times(departures.destination(inbound: true), departures.inbound, named: false)
                            times(departures.destination(inbound: false), departures.outbound, named: departures.lines.count > 1)
                        }
                        .font(.subheadline)
                        .monospacedDigit()
                        .lineLimit(1)
                    }
                }
            }
            .foregroundStyle(Color.primary)
        }
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowBackground(selected ? Color(.systemFill) : nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "Downtown    4, 12 min"
    private func times(_ destination: String, _ departures: [Departures.Departure], named: Bool) -> some View {
        let shown = departures.filter { $0.time > now }
        var list = Text("")
        var spoken: [String] = []
        for (index, departure) in shown.enumerated() {
            let minutes = departure.minutes(from: now)
            // Outbound lines part ways, so say which one it is.
            let name = Text(named ? "\(departure.line) " : "").foregroundStyle(.secondary)
            let value = Text(minutes == 0 ? "Now" : "\(minutes)").fontWeight(index == 0 ? .bold : .regular)
            let ending = Text(index < shown.count - 1 ? ", " : minutes == 0 ? "" : " min").foregroundStyle(.secondary)
            list = Text("\(list)\(name)\(value)\(ending)")
            spoken.append((named ? "\(departure.line) " : "") + (minutes == 0 ? "now" : "\(minutes) minutes"))
        }
        return HStack(spacing: 8) {
            Text(destination).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            (shown.isEmpty ? Text("–").foregroundStyle(.tertiary) : list)
                .layoutPriority(1)
                .accessibilityLabel(shown.isEmpty ? "no times" : spoken.joined(separator: ", "))
        }
    }
}

extension Departures.Departure {
    func minutes(from now: Date) -> Int { max(0, Int(time.timeIntervalSince(now) / 60)) }
}

/// Lines side by side with the next departure each way under them, scrolling to those farther off.
struct NearbyStrip: View {
    let rows: [Departures.Row]
    let selectedLine: String?
    let now: Date
    let onPick: (Departures.Row) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                Text("IB").frame(height: Self.timeHeight)
                Text("OB").frame(height: Self.timeHeight)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.bottom, 6)
            .accessibilityHidden(true)
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(rows) { column($0) }
                }
                .padding(.horizontal, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private static let spacing: CGFloat = 1
    private static let timeHeight: CGFloat = 19

    private func column(_ row: Departures.Row) -> some View {
        let selected = row.lines.contains { $0.id == selectedLine }
        return Button { onPick(row) } label: {
            VStack(alignment: .leading, spacing: Self.spacing) {
                LineBadges(lines: row.lines, selected: selectedLine, compact: true)
                    .frame(height: 28)
                    .padding(.bottom, 4)
                time(row.inbound, spoken: "Inbound")
                time(row.outbound, spoken: "Outbound")
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .frame(minWidth: 68, alignment: .leading)
            .background(selected ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func time(_ departures: [Departures.Departure], spoken: String) -> some View {
        let minutes = departures.first { $0.time > now }?.minutes(from: now)
        return Group {
            if minutes == 0 {
                Text("Now")
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // Room for two digits, so that every "min" lines up.
                    Text("00").hidden().overlay(alignment: .trailing) {
                        Text(minutes.map(String.init) ?? "–")
                            .fixedSize()
                            .foregroundStyle(minutes == nil ? .tertiary : .primary)
                    }
                    if minutes != nil {
                        Text("min").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .monospacedDigit()
        .contentTransition(.numericText())
        .frame(height: Self.timeHeight)
        .accessibilityLabel("\(spoken), \(minutes.map { $0 == 0 ? "now" : "\($0) minutes" } ?? "no times")")
    }
}

/// A line's badge, or a small cluster for lines that share a platform.
struct LineBadges: View {
    let lines: [Line]
    /// Fades the others when one of a cluster is in focus.
    var selected: String?
    var compact = false

    var body: some View {
        if lines.count == 1 {
            LineBadge(line: lines[0], compact: compact)
        } else {
            VStack(spacing: 2) {
                ForEach(Array(stride(from: 0, to: lines.count, by: 3)), id: \.self) { start in
                    HStack(spacing: 2) {
                        ForEach(lines[start..<min(start + 3, lines.count)]) { line in
                            Text(line.serviceBadge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(line.serviceColor, in: Circle())
                                .opacity(lines.contains { $0.id == selected } && line.id != selected ? 0.35 : 1)
                        }
                    }
                }
            }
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
