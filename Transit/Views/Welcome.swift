import SwiftUI

/// Two short screens shown once: location, then places.
struct Welcome: View {
    let model: TransitModel
    let locator: Locator

    @State private var showingPlaces = ProcessInfo.processInfo.arguments.contains("-welcome-places")
    @State private var asking = false

    var body: some View {
        NavigationStack {
            SetupPage(icon: "location.fill", title: "See What’s Nearby",
                      text: "Transit SF uses your location to show nearby stops and the next buses and trains.",
                      privacy: "Your location stays on your iPhone.") {
            } actions: {
                Button {
                    locator.locate()
                    if locator.enabled && locator.authorization == .notDetermined { asking = true } else { showingPlaces = true }
                } label: {
                    Text("Continue")
                }
                .buttonStyle(.glassProminent)
                .disabled(asking)
            }
            .navigationDestination(isPresented: $showingPlaces) { WelcomePlaces(model: model) }
        }
        .onChange(of: locator.authorization) {
            guard asking, locator.authorization != .notDetermined else { return }
            asking = false
            showingPlaces = true
        }
    }
}

private struct WelcomePlaces: View {
    let model: TransitModel
    @State private var places: [Place]

    init(model: TransitModel) {
        self.model = model
        _places = State(initialValue: model.places)
    }

    var body: some View {
        SetupPage(icon: "mappin.and.ellipse", title: "Add Your Places",
                  text: "Keep home, work, and the places you visit regularly on your map.", privacy: PlaceRows.privacy) {
            PlaceRows(places: $places)
        } actions: {
            Button("Continue") { model.finishWelcome() }
                .buttonStyle(.glassProminent)
                .disabled(places.isEmpty)
            Button("Set Up Later") { model.finishWelcome() }
                .buttonStyle(.glass)
        }
        .onChange(of: places) {
            // Preview launches never save.
            if !model.preview { model.savePlaces(places) }
        }
    }
}

/// Laid out like the system's own setup: leading text at the top, with privacy and actions at the bottom.
private struct SetupPage<Rows: View, Actions: View>: View {
    let icon: String
    let title: String
    let text: String
    let privacy: String
    @ViewBuilder let rows: Rows
    @ViewBuilder let actions: Actions

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                    .frame(height: 64)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .foregroundStyle(.secondary)
            }
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 8, trailing: 8))
            .listRowBackground(Color.clear)
            Section { rows }
        }
        .scrollBounceBehavior(.basedOnSize)
        // An unseen title keeps the room for a back button, so that every page starts at the same height.
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Handshake()
                        .fill(.tint)
                        .frame(width: 30, height: 22)
                        .accessibilityHidden(true)
                    Text(privacy)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, 4)
                Group { actions }
                    .font(.headline)
                    .controlSize(.extraLarge)
                    .buttonSizing(.flexible)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 28)
            .padding(.vertical, 12)
        }
    }
}
