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
                Drawing.assemble(&context, plan: plan, pace: .first, time: time)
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
            MapView.hasOpened = true
            // Lets the names be placed before anything moves.
            try? await Task.sleep(for: .milliseconds(200))
            self.start = .now
            try? await Task.sleep(for: .seconds(Drawing.Pace.first.total + 0.5))
            if !Task.isCancelled { onFinish() }
        }
    }
}

/// The same in under a second, over the map it leaves behind, each time the app launches.
struct MapOpening: View {
    let plan: Drawing.Plan
    let scale: CGFloat
    /// The top left corner of the screen on the map.
    let origin: CGPoint
    let onFinish: () -> Void

    @State private var start: Date?
    @State private var finished = false

    var body: some View {
        // Read here, since a canvas doesn't notice state changing on its own.
        let start = start
        TimelineView(.animation(paused: finished)) { timeline in
            Canvas(opaque: true) { context, _ in
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -origin.x, y: -origin.y)
                Drawing.assemble(&context, plan: plan, pace: .usual, time: start.map { timeline.date.timeIntervalSince($0) } ?? 0)
            }
            .multilineTextAlignment(.center)
        }
        .task {
            // Names are placed on the first frame.
            try? await Task.sleep(for: .milliseconds(30))
            self.start = .now
            try? await Task.sleep(for: .seconds(Drawing.Pace.usual.total))
            finished = true
            onFinish()
        }
    }
}
