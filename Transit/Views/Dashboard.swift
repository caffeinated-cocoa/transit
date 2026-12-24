import SwiftUI

struct Dashboard: View {
    let model: TransitModel
    @Environment(\.scenePhase) private var phase
    @State private var locator = Locator()
    @State private var motion: Motion
    @State private var showingEditor = false
    @State private var showingNearby = false
    @State private var showingStatus = false
    @State private var selectedVehicle: Marker?
    @State private var lastUpdate: Date?
    @State private var observations: [VehicleObservation] = []
    @State private var failureMessage: String?
    @State private var refreshing = false

    init(model: TransitModel) {
        self.model = model
        _motion = State(initialValue: Motion(tracks: model.tracks))
    }

    private var key: String {
        (Bundle.main.object(forInfoDictionaryKey: "Transit511Key") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var demo: Bool { model.preview || key.isEmpty }
    private var hasMuni: Bool {
        model.selectedLines.contains { !["bart", "train"].contains($0.mode) }
    }
    private var status: String {
        if demo { return "Demo" }
        if !hasMuni { return "Map only" }
        if refreshing || (lastUpdate == nil && failureMessage == nil) { return "Updating" }
        return failureMessage == nil ? "Live" : "Offline"
    }

    var body: some View {
        MapViewport(
            tracks: model.tracks,
            places: model.places,
            location: locator.point,
            motion: motion,
            demo: demo,
            onVehicle: { selectedVehicle = $0 }
        )
        .id(model.selection.sorted().joined(separator: ","))
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            HStack {
                Button { showingEditor = true } label: {
                    Label("Lines", systemImage: "slider.horizontal.3")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 13).padding(.vertical, 10)
                }
                .accessibilityLabel("Edit lines")
                .glassEffect()
                .sheet(isPresented: $showingEditor) {
                    NetworkEditor(lines: model.lines, selection: model.selection, places: model.places,
                                  onSave: { model.save($0, $1); showingEditor = false },
                                  onCancel: { showingEditor = false })
                }
                Spacer()
                Button { showingNearby = true } label: {
                    Image(systemName: "location.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 42, height: 40)
                }
                .accessibilityLabel("Nearby")
                .glassEffect(.regular, in: Circle())
                .sheet(isPresented: $showingNearby) {
                    Nearby(locator: locator, lines: model.selectedLines, observations: observations, demo: demo)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .overlay(alignment: .bottom) {
            Button { showingStatus = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(status == "Live" ? Color.green : (status == "Offline" ? Color.orange : Color.secondary))
                        .frame(width: 7, height: 7)
                    Text(status).font(.caption.weight(.semibold))
                    if let lastUpdate { Text("· \(lastUpdate, style: .time)").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 13).padding(.vertical, 9)
            }
            .buttonStyle(.plain)
            .glassEffect()
            .padding(.bottom, 12)
            .alert("Transit data", isPresented: $showingStatus) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(statusMessage)
            }
        }
        .sheet(item: $selectedVehicle) { marker in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Text(marker.line.badge)
                        .font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(marker.line.color, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(marker.line.name).font(.headline)
                        Text(marker.destination.isEmpty ? "Direction unavailable" : "To \(marker.destination)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .padding(20).presentationDetents([.height(115)]).presentationDragIndicator(.visible)
        }
        .onChange(of: model.selection) {
            motion = Motion(tracks: model.tracks)
            motion.update(observations, at: .now)
        }
        .task(id: phase == .active && !demo && hasMuni) {
            guard phase == .active, !demo, hasMuni else { return }
            while !Task.isCancelled {
                // A single agency-wide response also covers edits to the selection.
                let delay = lastUpdate?.addingTimeInterval(61).timeIntervalSinceNow ?? 0
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled else { break }
                await refresh()
                if failureMessage != nil { try? await Task.sleep(for: .seconds(61)) }
            }
        }
    }

    private var statusMessage: String {
        if demo { return "These vehicles are simulated. Add a 511 key in Xcode to see live Muni service." }
        if !hasMuni { return "BART and Caltrain are shown without live positions." }
        if let failureMessage { return "Live vehicle data is unavailable. \(failureMessage)" }
        return lastUpdate.map { "Live 511 vehicle positions. Last updated \( $0.formatted(date: .omitted, time: .shortened) ). BART and Caltrain are shown as static routes." }
            ?? "Live 511 vehicle positions. BART and Caltrain are shown as static routes."
    }

    @MainActor
    private func refresh() async {
        refreshing = true
        defer { refreshing = false }
        do {
            let observations = try await VehicleFeed().fetch(key: key)
            try Task.checkCancellation()
            motion.update(observations, at: .now)
            self.observations = observations
            lastUpdate = .now
            failureMessage = nil
        } catch is CancellationError {
            return
        } catch VehicleFeed.Failure.rateLimited, VehicleFeed.Failure.httpStatus(429) {
            failureMessage = "511’s hourly limit was reached. We’ll retry automatically."
        } catch {
            // Keep the last successful state; never replace failures with simulated positions.
            failureMessage = "Could not refresh right now."
        }
    }
}
