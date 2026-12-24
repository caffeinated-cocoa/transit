import SwiftUI
import CoreLocation

struct Dashboard: View {
    private struct VehicleDetail: Equatable {
        let id = UUID()
        let service: String
        let text: String
    }

    let model: TransitModel
    let locator: Locator
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var live: LiveTransit
    @State private var panel = PanelState()
    @State private var selectedLine: String?
    @State private var vehicle: VehicleDetail?
    @State private var recenter = 0
    @State private var awaitingFix = false
    /// Nil until the first layout is known.
    @State private var usesCard: Bool?
    @ScaledMetric private var scaledRowHeight: CGFloat = 58

    private let cardWidth: CGFloat = 320
    private var rowHeight: CGFloat { min(scaledRowHeight, 92) }

    init(model: TransitModel, locator: Locator) {
        self.model = model
        self.locator = locator
        _live = State(initialValue: LiveTransit(tracks: model.tracks, preview: model.preview))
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
            let leading = card ? geometry.safeAreaInsets.leading + cardWidth + 16 : 0
            // Bubbles stay clear of the location button: beside it in landscape, below it in portrait.
            let insets = EdgeInsets(top: geometry.safeAreaInsets.top + (card ? 0 : 56), leading: leading,
                                    bottom: card ? 0 : rowHeight + geometry.safeAreaInsets.bottom,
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
                    recenter: recenter,
                    insets: insets,
                    onVehicle: show
                )
                .id(model.selection.sorted().joined(separator: ","))
                .ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                if let selectedLine, let line = model.tracks.first(where: { $0.line.id == selectedLine })?.line {
                    pill(line)
                        // Clear of the location button, and of the card in landscape.
                        .padding(.leading, card ? cardWidth + 16 : 68)
                        .padding(.trailing, 68)
                        .padding(.top, 8)
                }
            }
            .overlay(alignment: .topTrailing) {
                locationButton
                    .padding(.trailing, 16)
                    .padding(.top, 8)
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
        .onChange(of: model.selection) {
            live.show(model.tracks)
            if let id = selectedLine { selectedLine = Self.trackID(id, model: model) }
        }
        .onChange(of: selectedLine) {
            let service = model.tracks.first { $0.line.id == selectedLine }?.line.serviceName
            if vehicle?.service != service { vehicle = nil }
        }
        // A tapped vehicle's minutes go stale quickly.
        .task(id: vehicle?.id) {
            guard vehicle != nil, (try? await Task.sleep(for: .seconds(20))) != nil else { return }
            vehicle = nil
        }
        .onChange(of: fixKey) {
            guard awaitingFix, locator.coordinate != nil else { return }
            awaitingFix = false
            recenter += 1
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

    private func updateLayout() {
        guard usesCard == nil || !panel.presentingSheet else { return }
        usesCard = verticalSize == .compact
    }

    private var homePanel: some View {
        HomePanel(model: model, locator: locator, live: live, state: panel,
                  selectedLine: $selectedLine, rowHeight: rowHeight)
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
                if panel.expanded { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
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
            .accessibilityLabel(panel.expanded ? "Collapse panel" : "Expand panel")
            homePanel
        }
        .frame(width: cardWidth, height: panel.expanded ? max(rowHeight + 16, height - 16) : rowHeight + 16,
               alignment: .top)
        .background { if panel.expanded { Rectangle().fill(.regularMaterial) } }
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
                recenter += 1
                return
            }
            locator.locate()
            if locator.coordinate != nil {
                recenter += 1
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
        .accessibilityLabel("Center near me")
    }

    private func pill(_ line: Line) -> some View {
        HStack(spacing: 8) {
            LineBadge(line: line)
                .accessibilityHidden(true)
            Text(vehicle?.text ?? line.serviceName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(3)
                .accessibilityLabel(vehicle.map { "\(line.serviceBadge) \($0.text)" } ?? line.serviceName)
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
            .accessibilityLabel("Show all lines")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.leading, 7)
        .padding(.trailing, 4)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func show(_ group: VehicleLayout.Group) {
        let text = Dictionary(grouping: group.members, by: \.destination)
            .sorted { $0.key < $1.key }
            .map { destination, members in
                var text = destination.isEmpty ? "Direction unavailable" : "To \(destination)"
                if members.count > 1 { text = "\(members.count) × \(text)" }
                if let arrival = members.compactMap(\.arrival).min(by: { $0.minutes < $1.minutes }) {
                    text += arrival.minutes < 1 ? " · Now" : " · \(arrival.minutes) min"
                }
                return text
            }
            .joined(separator: "\n")
        vehicle = VehicleDetail(service: group.anchor.line.serviceName, text: text)
        AccessibilityNotification.Announcement("\(group.anchor.line.serviceBadge) \(text)").post()
    }
}
