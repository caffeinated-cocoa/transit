import SwiftUI
import CoreLocation

struct Dashboard: View {
    let model: TransitModel
    let locator: Locator
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var live: LiveTransit
    @State private var panel = PanelState()
    @State private var selectedLine: String?
    @State private var move = MapViewport.Move()
    @State private var awaitingFix = false
    /// Nil until the first layout is known.
    @State private var usesCard: Bool?
    @ScaledMetric private var scaledRowHeight: CGFloat = 102

    @AppStorage(FocusTip.seenKey) private var seenTip = false

    private let cardWidth: CGFloat = 272
    private var rowHeight: CGFloat { min(scaledRowHeight, 150) }

    init(model: TransitModel, locator: Locator) {
        self.model = model
        self.locator = locator
        _live = State(initialValue: LiveTransit(tracks: model.tracks, lines: model.lines, preview: model.preview))
        let args = ProcessInfo.processInfo.arguments
        let wanted = args.firstIndex(of: "-select").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        _selectedLine = State(initialValue: wanted.flatMap { Self.trackID($0, model: model) })
    }

    /// BART lines share one track, so any of their IDs means that track.
    private static func trackID(_ id: String, model: TransitModel) -> String? {
        if model.tracks.contains(where: { $0.line.id == id }) { return id }
        guard model.lines.first(where: { $0.id == id })?.mode == "bart" else { return nil }
        return model.tracks.first { $0.line.mode == "bart" }?.line.id
    }

    private var services: [LiveTransit.Service] { LiveTransit.services(for: model.selectedLines) }
    private var focus: CLLocationCoordinate2D? {
        locator.coordinate ?? model.previewFocus ?? model.places.first { $0.icon == "house.fill" }
            .map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }
    private var fixKey: String {
        locator.coordinate.map { "\($0.latitude),\($0.longitude)" } ?? ""
    }

    var body: some View {
        GeometryReader { geometry in
            let card = usesCard == true
            let screen = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            let leading = card ? geometry.safeAreaInsets.leading + cardWidth + 16 : 0
            let insets = EdgeInsets(top: geometry.safeAreaInsets.top + (selectedLine == nil ? 8 : 56), leading: leading,
                                    bottom: card ? 0 : panel.expanded ? screen / 2 : rowHeight + geometry.safeAreaInsets.bottom,
                                    trailing: card ? geometry.safeAreaInsets.trailing + 64 : 0)
            ZStack {
                MapViewport(
                    tracks: model.tracks,
                    places: model.places,
                    location: locator.point ?? model.previewFocus.map { Schematic.project(lat: $0.latitude, lon: $0.longitude) },
                    focus: focus,
                    motion: live.motion,
                    demo: live.demo,
                    selectedLine: $selectedLine,
                    move: move,
                    insets: insets,
                    opens: true,
                    locating: locator.expectsFix
                )
                .id(model.selection.sorted().joined(separator: ","))
                .ignoresSafeArea()
            }
            .overlay(alignment: .top) { StatusBarBlur(height: geometry.safeAreaInsets.top) }
            .overlay(alignment: .top) {
                if showsTip {
                    FocusTip { seenTip = true }
                        .padding(.leading, card ? cardWidth + 16 : 16)
                        .padding(.trailing, 16)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let selectedLine, let line = model.tracks.first(where: { $0.line.id == selectedLine })?.line {
                    pill(line)
                        .padding(.leading, card ? cardWidth + 16 : 16)
                        .padding(.trailing, 16)
                        .padding(.top, 8)
                }
            }
            .animation(.snappy, value: showsTip)
            .overlay(alignment: .bottomTrailing) {
                AbovePanel(state: panel, resting: card ? nil : rowHeight, limit: screen * 0.6) { locationButton }
                    .padding(.trailing, 16)
            }
            // Beside the location button. The open panel carries its own credit.
            .overlay(alignment: .bottomLeading) {
                AbovePanel(state: panel, resting: card ? nil : rowHeight, limit: screen * 0.6) {
                    DataCredit(demo: live.demo, services: services)
                        .opacity(card || panel.level == .collapsed ? 1 : 0)
                }
                .padding(.leading, card ? cardWidth + 24 : 16)
            }
            .overlay(alignment: .bottomLeading) {
                if card {
                    landscapeCard(height: geometry.size.height)
                        .padding(.leading, 8)
                        .padding(.vertical, 8)
                }
            }
        }
        .sheet(isPresented: Binding(get: { usesCard == false }, set: { _ in })) {
            portraitSheet
        }
        // Switching layouts would discard an open editor, so wait until it closes.
        .onChange(of: verticalSize, initial: true) { updateLayout() }
        .task {
            // Simulator screenshots can't turn the device.
            guard model.preview, ProcessInfo.processInfo.arguments.contains("-landscape") else { return }
            let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        .onChange(of: panel.presentingSheet) { updateLayout() }
        .onChange(of: selectedLine) { if selectedLine != nil, !model.preview { seenTip = true } }
        .onChange(of: model.selection) {
            live.show(model.tracks)
            if let id = selectedLine { selectedLine = Self.trackID(id, model: model) }
        }
        .onChange(of: fixKey) {
            guard awaitingFix, locator.coordinate != nil else { return }
            awaitingFix = false
            go(.rider)
        }
        .onChange(of: locator.state) {
            guard awaitingFix, locator.state == .denied || locator.state == .unavailable else { return }
            awaitingFix = false
            panel.locationProblem = locator.state
        }
        .task(id: phase == .active ? services : []) {
            if phase == .active { await live.run(services) }
        }
    }

    private var showsTip: Bool {
        selectedLine == nil && (model.preview ? ProcessInfo.processInfo.arguments.contains("-tip") : !seenTip)
    }

    private func updateLayout() {
        guard usesCard == nil || !panel.presentingSheet else { return }
        usesCard = verticalSize == .compact
    }

    private var homePanel: some View {
        HomePanel(model: model, locator: locator, live: live, state: panel,
                  selectedLine: selectedLine, onSelect: focus(on:), rowHeight: rowHeight)
    }

    private func go(_ target: MapViewport.Move.Target) {
        move = .init(id: move.id + 1, target: target)
    }

    /// Shows a line picked in the panel, together with the rider and what's coming.
    private func focus(on line: Line?) {
        selectedLine = line.flatMap { Self.trackID($0.id, model: model) }
        guard selectedLine != nil else { return }
        // Leave the map in view above the panel.
        if usesCard == false, panel.level == .large { withAnimation(.snappy) { panel.level = .medium } }
        go(.line)
    }

    private var portraitSheet: some View {
        let collapsed = PresentationDetent.height(rowHeight)
        let detent = Binding<PresentationDetent>(
            get: {
                switch panel.level {
                case .collapsed: collapsed
                case .medium: .medium
                case .large: .large
                }
            },
            set: { panel.level = $0 == .large ? .large : $0 == .medium ? .medium : .collapsed }
        )
        return homePanel
            .background {
                // Glass over the map at half height. At full height, what a grouped table sits on.
                if panel.expanded { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
                Color(.systemGroupedBackground).ignoresSafeArea()
                    .opacity(panel.level == .large ? 1 : 0)
                    .animation(.smooth(duration: 0.25), value: panel.level)
            }
            .presentationDetents([collapsed, .medium, .large], selection: detent)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationDragIndicator(.visible)
            .interactiveDismissDisabled()
            .preferredColorScheme(model.previewScheme)
    }

    private func landscapeCard(height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(spacing: 0) {
            Button {
                withAnimation(.snappy) { panel.level = panel.expanded ? .collapsed : .large }
            } label: {
                Capsule().fill(.tertiary)
                    .frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity, minHeight: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(panel.expanded ? "Collapse" : "Expand")
            homePanel
        }
        .frame(width: cardWidth, height: panel.expanded ? max(rowHeight + 16, height - 16) : rowHeight + 16,
               alignment: .top)
        .background { if panel.expanded { Color(.systemGroupedBackground) } }
        .clipShape(shape)
        .glassEffect(.regular, in: shape)
        .simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { value in
                let move = value.translation
                guard abs(move.height) > abs(move.width) else { return }
                // Once open, downward drags belong to the list unless they start at the top.
                if move.height < -30, !panel.expanded {
                    withAnimation(.snappy) { panel.level = .large }
                } else if move.height > 30, value.startLocation.y < rowHeight + 16 {
                    withAnimation(.snappy) { panel.level = .collapsed }
                }
            }
        )
    }

    private var locationButton: some View {
        Button {
            guard locator.enabled else {
                go(.rider)
                return
            }
            locator.locate()
            if locator.coordinate != nil {
                go(.rider)
            } else if locator.state == .denied {
                panel.locationProblem = .denied
            } else {
                awaitingFix = true
            }
        } label: {
            Image(systemName: locator.coordinate != nil || model.previewFocus != nil ? "location.fill" : "location")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 46, height: 46)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("Current Location")
    }

    private func pill(_ line: Line) -> some View {
        HStack(spacing: 8) {
            LineBadge(line: line)
                .accessibilityHidden(true)
            if line.serviceName != line.serviceBadge {
                Text(line.serviceName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            Button {
                selectedLine = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show All Lines")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Rides just above the panel, and fades once that fills the screen. It is a view of its own
/// so that dragging the panel doesn't update the map.
private struct AbovePanel<Content: View>: View {
    let state: PanelState
    /// The collapsed panel's height, or nil when the panel is off to the side.
    let resting: CGFloat?
    let limit: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let height = resting.map { max($0, state.height) } ?? 0
        content
            .padding(.bottom, min(height, limit) + 12)
            .opacity(height > limit ? 0 : 1)
            .animation(.easeOut(duration: 0.15), value: height > limit)
    }
}

/// Says where the live data comes from, next to where it shows, or that there is none.
/// 511's terms require the credit and its link.
struct DataCredit: View {
    let demo: Bool
    let services: [LiveTransit.Service]

    /// BART has its own feed.
    static func credits511(_ services: [LiveTransit.Service]) -> Bool { services.contains { $0 != .bart } }

    var body: some View {
        Group {
            if demo {
                Text("Demo").foregroundStyle(.secondary)
            } else if Self.credits511(services) {
                Link("Data provided by 511.org", destination: URL(string: "https://www.511.org")!)
            }
        }
        .font(.caption2.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .opacity(demo || Self.credits511(services) ? 1 : 0)
    }
}

/// Shown until a line is first picked, as nothing else says that one can be.
struct FocusTip: View {
    static let seenKey = "transit.focusTipSeen"
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "hand.tap.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Focus on a Line").font(.subheadline.weight(.semibold))
                Text("Tap a line on the map or in Nearby to see when it’s coming.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Close", systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .padding(4)
                .contentShape(Rectangle())
        }
        .padding(14)
        .frame(maxWidth: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Keeps the time and battery legible over the map, and fades into it.
struct StatusBarBlur: View {
    let height: CGFloat

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .frame(height: height > 0 ? height + 14 : 0)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
