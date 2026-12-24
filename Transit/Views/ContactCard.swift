import Contacts
import ContactsUI
import MapKit
import SwiftUI

extension [Place] {
    /// Home and Work are unique, so a new one takes the old one's spot.
    mutating func replaceByIcon(_ new: [Place]) {
        for place in new {
            let index = firstIndex { $0.icon == place.icon }
            removeAll { $0.icon == place.icon }
            insert(place, at: Swift.min(index ?? count, count))
        }
    }
}

/// Lets the rider pick their own card and turns its addresses into places.
/// The system picker needs no permission, and the contact is not kept.
struct ContactCardButton: View {
    /// Preview launches show the picker but ignore what was picked.
    var discards = false
    var prominent = false
    /// Called with the places found, and whether anything was skipped.
    let onImport: ([Place], Bool) -> Void

    @State private var picking = false
    @State private var working = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 10) {
            if prominent {
                button.buttonStyle(.glassProminent).controlSize(.large)
            } else {
                button.buttonStyle(.borderless)
            }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background {
            ContactPicker(isPresented: $picking) { contact in
                guard !discards else { return onImport([], false) }
                add(contact)
            }
            .accessibilityHidden(true)
        }
    }

    private var button: some View {
        Button {
            picking = true
        } label: {
            Label(working ? "Finding addresses…" : "Use my contact card", systemImage: "person.crop.circle")
                .frame(maxWidth: prominent ? .infinity : nil)
        }
        .disabled(working)
    }

    private func add(_ contact: CNContact) {
        let addresses = contact.isKeyAvailable(CNContactPostalAddressesKey) ? contact.postalAddresses : []
        let home = addresses.first { $0.label == CNLabelHome }
            ?? addresses.first { ($0.label ?? "").isEmpty }
        let work = addresses.first { $0.label == CNLabelWork }
        let wanted = [("Home", "house.fill", home?.value), ("Work", "briefcase.fill", work?.value)]
            .compactMap { name, icon, address in
                address.map { (name: name, icon: icon, address: CNPostalAddressFormatter.string(from: $0, style: .mailingAddress)
                    .replacingOccurrences(of: "\n", with: ", ")) }
            }
        guard !wanted.isEmpty else {
            message = "That card has no home or work address."
            return
        }
        working = true
        message = nil
        Task {
            var places: [Place] = []
            var problems: [String] = []
            for entry in wanted {
                let items = try? await MKGeocodingRequest(addressString: entry.address)?.mapItems
                guard let coordinate = items?.first?.location.coordinate else {
                    problems.append("Couldn’t find your \(entry.name) address.")
                    continue
                }
                guard isInSanFrancisco(coordinate) else {
                    problems.append("\(entry.name) is outside San Francisco, so it wasn’t added.")
                    continue
                }
                places.append(Place(name: entry.name, icon: entry.icon, lat: coordinate.latitude, lon: coordinate.longitude))
            }
            working = false
            let added = places.isEmpty ? [] : ["Added \(places.map(\.name).joined(separator: " and "))."]
            message = (added + problems).joined(separator: "\n")
            onImport(places, !problems.isEmpty)
        }
    }
}

/// Presents the picker from UIKit, since it dismisses itself.
private struct ContactPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let onPick: (CNContact) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        context.coordinator.parent = self
        guard isPresented, host.presentedViewController == nil, host.view.window != nil else { return }
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        host.present(picker, animated: true)
    }

    final class Coordinator: NSObject, @preconcurrency CNContactPickerDelegate {
        var parent: ContactPicker

        init(_ parent: ContactPicker) { self.parent = parent }

        @MainActor func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            parent.isPresented = false
        }

        @MainActor func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            parent.isPresented = false
            parent.onPick(contact)
        }
    }
}
