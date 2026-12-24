import SwiftUI

/// Two short screens shown once: location, then Home and Work.
struct Welcome: View {
    let model: TransitModel
    let locator: Locator

    private enum Step { case location, places }
    @State private var step = Step.location
    @State private var asking = false
    @State private var imported = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: step == .location ? "location.circle.fill" : "house.circle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(step == .location ? "What’s coming your way" : "Home and Work")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(step == .location
                     ? "Use your location to see what’s heading toward you."
                     : "Pick your own contact card to put them on the map. Addresses are looked up with Apple Maps and saved on this device.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            .padding(.vertical, 40)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 14) {
                if step == .location {
                    Button {
                        locator.locate()
                        if locator.enabled && locator.authorization == .notDetermined {
                            asking = true
                        } else {
                            step = .places
                        }
                    } label: {
                        Text("Use my location").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(asking)
                    Button("Not now") { step = .places }
                } else {
                    ContactCardButton(discards: model.preview, prominent: true) { places, skipped in
                        if !places.isEmpty {
                            var updated = model.places
                            updated.replaceByIcon(places)
                            model.savePlaces(updated)
                            imported = true
                        }
                        // Stay only when there is something to read.
                        if !skipped { model.finishWelcome() }
                    }
                    Button(imported ? "Continue" : "Skip") { model.finishWelcome() }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: 420)
        }
        .onChange(of: locator.authorization) {
            if asking, locator.authorization != .notDetermined {
                asking = false
                step = .places
            }
        }
    }
}
