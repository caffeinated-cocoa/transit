import SwiftUI

/// Every line in a sheet, over a map with only the ones picked and no vehicles.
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
                    tracks: tracks, places: [], location: nil, focus: nil, motion: Motion(tracks: []), demo: false,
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
                .overlay(alignment: .top) { StatusBarBlur(height: geometry.safeAreaInsets.top) }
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
        move = .init(id: move.id + 1, target: .network)
    }
}

/// Starts expanded, then makes room for the map once the rider stops picking for a moment.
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
    /// Whether the map has had its room. After that the rider's height stays.
    @State private var settled: Bool
    /// The last line picked, while the sheet waits to make room.
    @State private var latest: RouteChoice?
    @State private var waiting: Task<Void, Never>?

    init(choices: [RouteChoice], picked: Binding<Set<String>>, welcome: Bool, onCancel: (() -> Void)?, onDone: @escaping () -> Void) {
        self.choices = choices
        _picked = picked
        self.welcome = welcome
        self.onCancel = onCancel
        self.onDone = onDone
        _yours = State(initialValue: choices.filter { $0.isSelected(in: picked.wrappedValue) })
        _settled = State(initialValue: !picked.wrappedValue.isEmpty)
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
                        latest = choice
                        makeRoom(with: scroll)
                    }
                    if found.isEmpty { ContentUnavailableView.search(text: needle) }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(detent == .medium ? .hidden : .automatic)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { waiting?.cancel() } else if phase == .idle, latest != nil { makeRoom(with: scroll) }
                }
            }
            .searchable(text: $query, isPresented: $searching,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Lines")
            .navigationTitle("Choose Lines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let onCancel {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: onCancel) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm, action: onDone)
                        .accessibilityLabel(welcome ? "Next" : "Save")
                        .disabled(picked.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationContentInteraction(.scrolls)
        .interactiveDismissDisabled()
        .onChange(of: searching) { if searching { detent = .large } }
        .onChange(of: query) {
            // Typing again means they aren't done.
            if !query.isEmpty { waiting?.cancel(); latest = nil }
        }
    }

    /// Shows the map a second after the last tap: the first time, and after picking from a search.
    private func makeRoom(with scroll: ScrollViewProxy) {
        waiting?.cancel()
        guard detent == .large, !settled || searching else { return latest = nil }
        waiting = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let choice = latest, !picked.isEmpty else { return }
            latest = nil
            settled = true
            if searching {
                // The search has to be gone before the sheet changes size, or its field lands on top of the list.
                query = ""
                searching = false
                try? await Task.sleep(for: .milliseconds(400))
            }
            detent = .medium
            // Centers the line in the shorter sheet.
            try? await Task.sleep(for: .milliseconds(400))
            withAnimation { scroll.scrollTo(choice.id, anchor: .center) }
        }
    }
}
