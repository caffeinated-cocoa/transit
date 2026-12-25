import SwiftUI

/// The first thing a new rider sees: an outline of the city that fills with everything but the lines, which come next.
/// Tapping skips it.
struct MapIntro: View {
    let onFinish: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var start: Date?
    @State private var plan: Drawing.Plan?

    var body: some View {
        // Read here, since a canvas doesn't notice state changing on its own.
        let plan = plan, start = start
        TimelineView(.animation) { timeline in
            Canvas(opaque: true) { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Drawing.Ink(dark: colorScheme == .dark).land))
                guard let plan else { return }
                let time = start.map { timeline.date.timeIntervalSince($0) } ?? 0
                // Starts with the whole city, then moves in as the details arrive.
                let t = min(1, max(0, (time - 1.5) / 1.9)), near = t * t * (3 - 2 * t)
                let scale = min(size.width / 640, size.height / 760) * (1 + 0.6 * near)
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -(312 + 78 * near), y: -(372 - 12 * near))
                Drawing.assemble(&context, plan: plan, time: time)
            }
            .multilineTextAlignment(.center)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .onTapGesture(perform: onFinish)
        .onChange(of: colorScheme, initial: true) {
            self.plan = Drawing.Plan(.init(tracks: [], places: [], dark: colorScheme == .dark), scale: 1)
        }
        .task {
            // Lets the names be placed before anything moves.
            try? await Task.sleep(for: .milliseconds(200))
            self.start = .now
            try? await Task.sleep(for: .seconds(Drawing.assemblyTime + 0.5))
            if !Task.isCancelled { onFinish() }
        }
    }
}
