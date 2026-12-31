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
    /// Called with the places found, and whether anything was skipped.
    let onImport: ([Place], Bool) -> Void

    @State private var picking = false
    @State private var working = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { picking = true } label: {
                Label(working ? "Finding Addresses…" : "Add from Contacts…", systemImage: "person.crop.circle")
            }
            .disabled(working)
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .background {
            ContactPicker(isPresented: $picking) { contact in
                add(contact)
            }
            .accessibilityHidden(true)
        }
    }

    private func add(_ contact: CNContact) {
        let addresses = contact.isKeyAvailable(CNContactPostalAddressesKey) ? contact.postalAddresses : []
        let home = addresses.first { $0.label == CNLabelHome }
            ?? addresses.first { ($0.label ?? "").isEmpty }
        let work = addresses.first { $0.label == CNLabelWork }
        let wanted = [("Home", "house.fill", home?.value), ("Work", "briefcase.fill", work?.value)]
            .compactMap { name, icon, address in
                address.map { value in
                    // Apartment numbers stay on the phone, so take them out before the lookup.
                    let plain = value.mutableCopy() as! CNMutablePostalAddress
                    plain.street = streetAddress(plain.street)
                    return (name: name, icon: icon, address: CNPostalAddressFormatter.string(from: plain, style: .mailingAddress)
                        .replacingOccurrences(of: "\n", with: ", "))
                }
            }
        guard !wanted.isEmpty else {
            message = "This contact doesn’t have a home or work address."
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
                    problems.append("The \(entry.name) address couldn’t be found.")
                    continue
                }
                guard isInSanFrancisco(coordinate) else {
                    problems.append("\(entry.name) wasn’t added because it’s outside San Francisco.")
                    continue
                }
                places.append(Place(name: entry.name, icon: entry.icon, lat: coordinate.latitude, lon: coordinate.longitude,
                                    address: streetAddress(entry.address)))
            }
            working = false
            let added = places.isEmpty ? [] : ["\(places.map(\.name).joined(separator: " and ")) added."]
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
