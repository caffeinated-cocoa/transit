import SwiftUI

/// Every line in a sheet, over a map with only the ones picked. The vehicles are a demonstration.
/// Used by setup and for editing lines later.
struct LineChooser: View {
    let model: TransitModel
    /// During setup, the map puts itself together first.
    let welcome: Bool
    /// False once a later screen covers this one, which takes the sheet away.
    let active: Bool
    let onCancel: (() -> Void)?
    let onDone: (Set<String>) -> Void

    @State private var picked: Set<String>
    @State private var tracks: [Track] = []
    @State private var live = LiveTransit(tracks: [], preview: true)
    @State private var move = MapViewport.Move()
    @State private var showing = false
    @State private var finished = false
    @State private var introducing: Bool
    private let choices: [RouteChoice]

    init(model: TransitModel, welcome: Bool = false, active: Bool = true, onCancel: (() -> Void)? = nil,
         onDone: @escaping (Set<String>) -> Void) {
        self.model = model
        self.welcome = welcome
        self.active = active
        self.onCancel = onCancel
        self.onDone = onDone
        choices = RouteChoice.all(in: model.lines)
        // Not when coming back from a later screen.
        _introducing = State(initialValue: welcome && active && !UIAccessibility.isReduceMotionEnabled && !UIAccessibility.isVoiceOverRunning)
        let args = ProcessInfo.processInfo.arguments
        let sample = args.firstIndex(of: "-welcome-lines").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        _picked = State(initialValue: sample.map { Set($0.split(separator: ",").map(String.init)) } ?? model.selection)
    }

    var body: some View {
        GeometryReader { geometry in
            if !introducing {
                MapViewport(
                    tracks: tracks, places: [], location: nil, focus: nil, motion: live.motion, demo: true,
                    selectedLine: Binding(get: { nil }, set: { id in
                        if let choice = choices.first(where: { $0.lines.contains { $0.id == id } }) {
                            picked = choice.toggled(in: picked)
                        }
                    }),
                    move: move,
                    // Stays framed above the half-height sheet, even while the sheet is expanded.
                    insets: EdgeInsets(top: geometry.safeAreaInsets.top, leading: 0,
                                       bottom: (geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom) / 2,
                                       trailing: 0)
                )
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        .overlay {
            if introducing {
                MapIntro {
                    guard introducing else { return }
                    withAnimation(.easeInOut(duration: 0.6)) { introducing = false }
                    showing = active
                }
                .transition(.opacity)
            }
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: picked)
        .onChange(of: picked, initial: true) { update() }
        .onChange(of: active, initial: true) { showing = active && !introducing }
        .sheet(isPresented: $showing) {
            guard finished else { return }
            finished = false
            onDone(picked)
        } content: {
            LinePicker(choices: choices, picked: $picked, welcome: welcome, onCancel: onCancel) {
                // Over the main map, everything closes together. Otherwise the sheet goes first.
                if onCancel != nil { return onDone(picked) }
                finished = true
                showing = false
            }
        }
    }

    private func update() {
        tracks = Schematic(lines: model.lines.filter { picked.contains($0.id) }).tracks
        live = LiveTransit(tracks: tracks, preview: true)
        move = .init(id: move.id + 1, target: .network)
    }
}

/// Starts expanded, then makes room for the map once a line is picked.
private struct LinePicker: View {
    let choices: [RouteChoice]
    @Binding var picked: Set<String>
    let welcome: Bool
    let onCancel: (() -> Void)?
    let onDone: () -> Void
    /// The lines already chosen when this opened. They stay at the top, even once deselected.
    @State private var yours: [RouteChoice]

    @State private var detent: PresentationDetent
    @State private var query = ""
    @State private var searching = false

    init(choices: [RouteChoice], picked: Binding<Set<String>>, welcome: Bool, onCancel: (() -> Void)?, onDone: @escaping () -> Void) {
        self.choices = choices
        _picked = picked
        self.welcome = welcome
        self.onCancel = onCancel
        self.onDone = onDone
        _yours = State(initialValue: choices.filter { $0.isSelected(in: picked.wrappedValue) })
        _detent = State(initialValue: picked.wrappedValue.isEmpty ? .large : .medium)
    }

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = choices.filter { $0.matches(needle) }
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    if needle.isEmpty, welcome {
                        Text("Choose the lines you ride most frequently to see them on your personalized transit map.")
                            .foregroundStyle(.secondary)
                            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                            .listRowBackground(Color.clear)
                    }
                    RouteRows(choices: found, yours: needle.isEmpty ? yours : [], selected: $picked) { choice in
                        reveal(choice, with: scroll)
                    }
                    if found.isEmpty { ContentUnavailableView.search(text: needle) }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(detent == .medium ? .hidden : .automatic)
            }
            .searchable(text: $query, isPresented: $searching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Lines")
            .navigationTitle("Choose Lines")
            .navigationBarTitleDisplayMode(detent == .medium ? .inline : .large)
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(welcome ? "Next" : "Save", action: onDone).fontWeight(.semibold).disabled(picked.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationContentInteraction(.scrolls)
        .interactiveDismissDisabled()
        .onChange(of: searching) { if searching { detent = .large } }
    }

    /// Shows the map after the first pick, and after each one found by searching. Otherwise the rider's height stays.
    private func reveal(_ choice: RouteChoice, with scroll: ScrollViewProxy) {
        let first = picked == Set(choice.lines.map(\.id))
        guard choice.isSelected(in: picked), first || searching else { return }
        query = ""
        searching = false
        Task {
            // The full list has to be back before it can scroll to the line.
            try? await Task.sleep(for: .milliseconds(100))
            detent = .medium
            // Centers it in the shorter sheet.
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation { scroll.scrollTo(choice.id, anchor: .center) }
        }
    }
}
