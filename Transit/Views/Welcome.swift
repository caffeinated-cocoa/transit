import SwiftUI

/// Three short screens shown once: lines, location, then places.
struct Welcome: View {
    private enum Step { case location, places }

    let model: TransitModel
    let locator: Locator

    @State private var path: [Step] = {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-welcome-places") ? [.location, .places] : args.contains("-welcome-location") ? [.location] : []
    }()
    @State private var asking = false

    var body: some View {
        NavigationStack(path: $path) {
            LineChooser(model: model, welcome: true, active: path.isEmpty) { picked in
                model.save(picked, model.places)
                path = [.location]
            }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .location: location
                    case .places: WelcomePlaces(model: model)
                    }
                }
        }
        .onChange(of: locator.authorization) {
            guard asking, locator.authorization != .notDetermined else { return }
            asking = false
            path = [.location, .places]
        }
    }

    private var location: some View {
        SetupPage(icon: "location.fill", title: "See What’s Nearby",
                  text: "Transit SF uses your location to show nearby stops and the next buses and trains.",
                  privacy: "Your location stays on your iPhone.") {
        } actions: {
            Button("Continue") {
                locator.locate()
                if locator.enabled && locator.authorization == .notDetermined { asking = true } else { path = [.location, .places] }
            }
            .buttonStyle(.glassProminent)
            .disabled(asking)
        }
    }
}

private struct WelcomePlaces: View {
    let model: TransitModel
    @State private var places: [Place]
    @State private var sheet: PlaceSheet?

    init(model: TransitModel) {
        self.model = model
        _places = State(initialValue: model.places)
    }

    var body: some View {
        SetupPage(icon: "mappin.and.ellipse", title: "Add Places",
                  text: "See home, work, and the places you visit most on your map.", privacy: PlaceRows.privacy) {
            PlaceRows(places: $places, sheet: $sheet)
        } actions: {
            Button("Continue") { model.finishWelcome() }
                .buttonStyle(.glassProminent)
                .disabled(places.isEmpty)
            Button("Set Up Later") { model.finishWelcome() }
                .buttonStyle(.glass)
        }
        .placeSheet($sheet, places: $places)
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
