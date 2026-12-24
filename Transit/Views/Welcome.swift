import SwiftUI

/// Two short screens shown once: location, then Home and Work.
struct Welcome: View {
    let model: TransitModel
    let locator: Locator

    @State private var showingPlaces = ProcessInfo.processInfo.arguments.contains("-welcome-places")
    @State private var asking = false

    var body: some View {
        NavigationStack {
            SetupPage(icon: "location.fill", title: "See What’s Coming",
                      text: "Transit uses your location to show the buses and trains heading toward you.") {
                Button {
                    locator.locate()
                    if locator.enabled && locator.authorization == .notDetermined { asking = true } else { showingPlaces = true }
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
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
    @State private var added = false

    var body: some View {
        SetupPage(icon: "house.fill", title: "Add Home and Work",
                  text: "Choose your contact card to put them on the map. Addresses are looked up with Apple Maps and saved only on this iPhone.") {
            ContactCardButton(title: "Choose Contact Card", wide: true, discards: model.preview) { found, partial in
                guard !found.isEmpty else { return }
                var places = model.places
                places.replaceByIcon(found)
                model.savePlaces(places)
                // Stay to explain when something couldn't be added.
                if partial { added = true } else { model.finishWelcome() }
            }
            .buttonStyle(.borderedProminent)
            Button(added ? "Continue" : "Set Up Later") { model.finishWelcome() }
        }
    }
}

/// The system's setup layout: a symbol, a title and a sentence, with the actions at the bottom.
private struct SetupPage<Actions: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .frame(height: 80)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(text)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .padding(.top, 64)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 16) { actions }
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 520)
        }
    }
}
