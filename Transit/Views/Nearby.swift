import SwiftUI

/// A line in the panel's table, with departures once there's somewhere to look from.
struct LineRow: View {
    let lines: [Line]
    let title: String
    let departures: Departures.Row?
    var loading = false
    let selectedLine: String?
    let now: Date
    let action: () -> Void

    var body: some View {
        let selected = lines.contains { $0.id == selectedLine }
        Button(action: action) {
            HStack(spacing: 12) {
                LineBadges(lines: lines, selected: selectedLine)
                    .frame(minWidth: 70, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .lineLimit(1)
                    if let departures {
                        let inbound = departures.branches(inbound: true, after: now), outbound = departures.branches(inbound: false, after: now)
                        Group {
                            ForEach(inbound, content: times)
                            // Several places each way need telling apart.
                            if inbound.count + outbound.count > 2, !inbound.isEmpty, !outbound.isEmpty { Divider().padding(.vertical, 2) }
                            ForEach(outbound, content: times)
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
        .accessibilityHint(lines.count > 1 ? "Shows each line" : "")
    }

    /// "Downtown    4, 12 min"
    private func times(_ branch: Departures.Branch) -> some View {
        let minutes = branch.departures.map { $0.minutes(from: now) }
        var list = Text("")
        for (index, value) in minutes.enumerated() {
            let time = Text(value == 0 ? "<1" : "\(value)").fontWeight(index == 0 ? .bold : .regular)
            let ending = Text(index < minutes.count - 1 ? ", " : " min").foregroundStyle(.secondary)
            list = Text("\(list)\(time)\(ending)")
        }
        return HStack(spacing: 8) {
            Text("\(Text(branch.line.map { "\($0) " } ?? "").fontWeight(.semibold))\(branch.destination)")
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if minutes.isEmpty && loading {
                LoadingTime(sample: "00, 00 min")
                    .layoutPriority(1)
            } else {
                (minutes.isEmpty ? Text("–").foregroundStyle(.tertiary) : list)
                    .layoutPriority(1)
                    // Digits can get stuck halfway through a change.
                    .contentTransition(.identity)
                    .transaction { $0.animation = nil }
                    .accessibilityLabel(minutes.isEmpty ? "no times" : minutes.map(spokenMinutes).joined(separator: ", "))
            }
        }
    }
}

private func spokenMinutes(_ minutes: Int) -> String {
    minutes == 0 ? "less than 1 minute" : minutes == 1 ? "1 minute" : "\(minutes) minutes"
}

extension Departures.Departure {
    func minutes(from now: Date) -> Int { max(0, Int(time.timeIntervalSince(now) / 60)) }
}

/// Lines side by side with the next departure each way under them, scrolling to those farther off.
struct NearbyStrip: View {
    let rows: [Departures.Row]
    let selectedLine: String?
    let now: Date
    let loading: (Departures.Row) -> Bool
    let onPick: (Departures.Row) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                Text("Inbound").frame(height: Self.timeHeight)
                Text("Outbound").frame(height: Self.timeHeight)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.bottom, 6)
            .accessibilityHidden(true)
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(rows) { column($0) }
                }
                .padding(.leading, Self.fade - 6)
                .padding(.trailing, Self.fade)
            }
            .scrollIndicators(.hidden)
            // Columns fade out before they reach the labels, and where there are more of them.
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade * 1.5)
                }
            }
        }
    }

    private static let fade: CGFloat = 14
    private static let spacing: CGFloat = 1
    private static let timeHeight: CGFloat = 19

    private func column(_ row: Departures.Row) -> some View {
        let selected = row.lines.contains { $0.id == selectedLine }
        return Button { onPick(row) } label: {
            VStack(alignment: .leading, spacing: Self.spacing) {
                LineBadges(lines: row.lines, selected: selectedLine, compact: true)
                    .frame(height: 28)
                    .padding(.bottom, 4)
                time(row.inbound, loading: loading(row), spoken: "Inbound")
                time(row.outbound, loading: loading(row), spoken: "Outbound")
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

    @ViewBuilder private func time(_ departures: [Departures.Departure], loading: Bool, spoken: String) -> some View {
        let minutes = departures.first { $0.time > now }?.minutes(from: now)
        if minutes == nil && loading {
            LoadingTime(sample: "00 min")
                .font(.subheadline.weight(.semibold))
                .frame(height: Self.timeHeight)
                .accessibilityLabel("\(spoken), loading")
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                // Room for two digits, so that every "min" lines up.
                Text("00").hidden().overlay(alignment: .trailing) {
                    Text(minutes.map { $0 == 0 ? "<1" : "\($0)" } ?? "–")
                        .fixedSize()
                        .foregroundStyle(minutes == nil ? .tertiary : .primary)
                }
                if minutes != nil {
                    Text("min").font(.caption).foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .contentTransition(.numericText())
            .frame(height: Self.timeHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spoken), \(minutes.map(spokenMinutes) ?? "no times")")
        }
    }
}

/// Stands in for a time that is still on its way, pulsing gently.
private struct LoadingTime: View {
    /// Sets how wide the placeholder is.
    let sample: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(sample)
            .monospacedDigit()
            .redacted(reason: .placeholder)
            .phaseAnimator(reduceMotion ? [1.0] : [1.0, 0.35]) { content, opacity in
                content.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.8) }
            .accessibilityLabel("loading")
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
