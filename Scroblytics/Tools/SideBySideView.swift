import SwiftData
import SwiftUI

/// The comparison tool's page: the items, a chart of their running totals or their plays each month, and a small table.
struct SideBySideView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator

    enum Showing: String, Codable, CaseIterable, Identifiable {
        case total, months
        var id: Self { self }
        var label: String { self == .total ? "Running total" : "Each month" }
    }

    struct Options: Codable, Equatable {
        var kind = SideBySide.Kind.artist
        /// Each kind keeps its own list.
        var artists: [SideBySide.Item] = []
        var albums: [SideBySide.Item] = []
        var tracks: [SideBySide.Item] = []
        var showing = Showing.months
        var alignment = SideBySide.Alignment.firstPlay { didSet { if alignment != .date { highlightsSwaps = false; showsLibrary = false } } }
        var smoothing = SideBySide.Smoothing.three
        var separateRows = false
        /// Swaps are stretches of the calendar: showing them lines the chart up by date, and leaving that hides them.
        var highlightsSwaps = false { didSet { if highlightsSwaps { alignment = .date } } }
        /// Every play in the history as one more line. What else was played at the time needs the calendar, as swaps do.
        var showsLibrary = false { didSet { if showsLibrary { alignment = .date } } }

        enum CodingKeys: String, CodingKey {
            case kind, artists, albums, tracks, showing = "view", alignment = "lineUp", smoothing = "average", separateRows = "rows", highlightsSwaps = "swaps", showsLibrary = "library"
        }

        var items: [SideBySide.Item] {
            get { kind == .artist ? artists : kind == .album ? albums : tracks }
            set {
                switch kind {
                case .artist: artists = newValue
                case .album: albums = newValue
                case .track: tracks = newValue
                }
            }
        }
    }

    private struct LoadKey: Equatable {
        let ready: Bool
        let items: [SideBySide.Item]
        let refresh: Int
    }

    @Environment(\.modelContext) private var modelContext
    /// Absent outside the main window.
    @Environment(SideBySideRouter.self) private var router: SideBySideRouter?
    @State private var options = Options()
    @State private var isReady = false
    @State private var comparison: SideBySide.Comparison?
    @State private var focus: String?
    @State private var isChoosing = false
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var refresh = 0
    @State private var errorMessage: String?
    /// The item chosen next in the search is one to find the closest matches of.
    @State private var findsClosest = false
    @State private var isFindingClosest = false
    @State private var closestMessage: String?
    /// Why Surprise Me chose the pair, said for as long as it is the pair compared.
    @State private var surprise: SideBySide.Story?
    @State private var isFindingSurprise = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if navigation.originWasOpenedOverAnotherPage {
                    ToolReturnBreadcrumb(title: "Back", page: SideBySide.toolName, help: "Back to the page you came from") { navigation.closePageOver() }
                } else if let predecessor = navigation.predecessor, !navigation.isOverAnotherPage {
                    ToolReturnBreadcrumb(title: predecessor.source, page: SideBySide.toolName, help: "Back to \(predecessor.detail)") { navigation.returnToPredecessor() }
                }
                PageSettingsHeader(LocalizedStringKey(SideBySide.toolName)) { SideBySideControls(options: $options) }
                SideBySideItemsBar(
                    items: options.items, comparison: comparison, kind: options.kind, focus: $focus,
                    onAdd: { search() }, onRemove: remove, onStartOver: startOver,
                    canShare: SideBySideShare.canShare(comparison, items: options.items, options: options),
                    shareCard: { comparison.flatMap { SideBySideShare.card($0, options: options, focus: focus) } }
                )
                if let errorMessage { Text(errorMessage).font(AppTypography.compactMetadata).foregroundStyle(.red) }
                if isFindingClosest {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding the closest matches…") }.font(AppTypography.metadata).foregroundStyle(.secondary)
                } else if let closestMessage {
                    Text(closestMessage).font(AppTypography.metadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if isFindingSurprise {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for a good pair…") }.font(AppTypography.metadata).foregroundStyle(.secondary)
                } else if let surprise, options.items.map(\.id) == [surprise.a.id, surprise.b.id] {
                    Text(surprise.text).font(AppTypography.compactTitle).fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .padding(16)
        }
        .navigationTitle(SideBySide.toolName)
        .overlay {
            if isChoosing {
                GlobalSearchOverlay(isPresented: $isChoosing, onSelect: choose, allowedKinds: [options.kind.searchKind]).id(options.kind)
            }
        }
        .task {
            options = ToolFilterSettingsStore.load(Options.self, toolId: SideBySide.toolId, context: modelContext, default: Options())
            takeRequest()
            isReady = true
        }
        .task(id: LoadKey(ready: isReady, items: options.items, refresh: refresh)) { if isReady { await load() } }
        .onChange(of: options) { old, new in
            if isReady { ToolFilterSettingsStore.save(new, toolId: SideBySide.toolId, context: modelContext) }
            if old.kind != new.kind { focus = nil }
            if old.kind != new.kind || old.items != new.items { closestMessage = nil }
        }
        .onChange(of: router?.request?.id) { if isReady { takeRequest() } }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in refresh += 1 }
    }

    @ViewBuilder
    private var content: some View {
        if options.items.isEmpty {
            ContentUnavailableView {
                Label("Choose what to compare", systemImage: SideBySide.symbol)
            } description: {
                Text("Pick two to five \(options.kind.plural.lowercased()) to see their listening histories on one chart.")
            } actions: {
                SideBySideStarters(kind: options.kind, onSearch: { search() }, onTop: startWithTop, onRandom: startWithRandom, onSurprise: startWithSurprise, onClosest: { search(thenFindClosest: true) })
                    .disabled(isFindingSurprise)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if let comparison {
            SideBySideResults(
                comparison: comparison, options: $options, focus: focus,
                needsAnother: options.items.count < SideBySide.fewest,
                onClosest: isFindingClosest ? nil : { if let only = options.items.first { addClosest(to: only) } },
                onOpen: open
            )
        } else if hasLoaded, !isLoading {
            ContentUnavailableView("No scrobbles yet", systemImage: SideBySide.symbol, description: Text("Once your history is imported, you can compare what is in it."))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            ProgressView("Reading your history…").frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    // MARK: Choosing

    private func search(thenFindClosest: Bool = false) {
        findsClosest = thenFindClosest
        isChoosing = true
    }

    private func choose(_ result: SearchResult) {
        guard let item = SideBySide.Item(result) else { return }
        options.items = SideBySide.adding(item, to: options.items)
        if findsClosest { findsClosest = false; addClosest(to: item) }
    }

    private func startOver() {
        options.items = []
        focus = nil
    }

    /// Adds what is most like `seed`, the only item so far.
    private func addClosest(to seed: SideBySide.Item) {
        guard !isFindingClosest else { return }
        isFindingClosest = true
        closestMessage = nil
        Task {
            defer { isFindingClosest = false }
            var found: [SideBySide.Item] = [], message: String?
            do {
                let library = await GlobalSearchIndex.shared.current(container: modelContainer)
                found = try await SideBySide.Closest(container: modelContainer).items(to: seed, count: SideBySide.starters, library: library)
                if found.isEmpty { message = "Nothing in your history is among what Last.fm calls similar to \(seed.name). You can still add others yourself." }
            } catch {
                message = "Couldn’t find the closest matches. \(error.localizedDescription)"
            }
            // Something may have been added or removed, or another kind picked, while Last.fm answered.
            guard options.items.map(\.id) == [seed.id] else { return }
            if found.isEmpty { closestMessage = message } else { options.items = found.reduce(options.items) { SideBySide.adding($1, to: $0) } }
        }
    }

    private func remove(_ item: SideBySide.Item) {
        options.items.removeAll { $0.id == item.id }
        if focus == item.id { focus = nil }
    }

    /// "Compare with…" starts a comparison from the item it was chosen on, and asks for the one to compare it with.
    private func takeRequest() {
        guard let item = router?.take() else { return }
        var asked = options
        asked.kind = item.kind
        asked.items = SideBySide.adding(item, to: [])
        options = asked
        focus = nil
        search()
    }

    private func startWithTop() {
        start { await SideBySide.topItems($0, count: SideBySide.starters, container: modelContainer) }
    }

    private func startWithRandom() {
        start { await SideBySide.randomItems($0, count: SideBySide.starters, container: modelContainer) }
    }

    private func startWithSurprise() {
        guard !isFindingSurprise else { return }
        let kind = options.kind
        isFindingSurprise = true
        errorMessage = nil
        Task {
            defer { isFindingSurprise = false }
            do {
                let story = try await SideBySide.surprise(kind, container: modelContainer)
                guard options.kind == kind, options.items.isEmpty else { return }
                guard let story else { closestMessage = "There aren’t two \(kind.plural.lowercased()) you have played at least \(SideBySide.enoughPlays) times yet."; return }
                surprise = story
                options.items = [story.a, story.b].reduce([]) { SideBySide.adding($1, to: $0) }
            } catch {
                errorMessage = "Couldn’t read your history: \(error.localizedDescription)"
            }
        }
    }

    private func start(with choose: @escaping (SideBySide.Kind) async -> [SideBySide.Item]) {
        let kind = options.kind
        Task {
            let items = await choose(kind)
            // Something may have been chosen, or another kind picked, while the list was read.
            guard options.kind == kind, options.items.isEmpty else { return }
            options.items = items
        }
    }

    private func open(_ item: SideBySide.Item) {
        switch item.kind {
        case .artist: navigation.goToArtist(ArtistIdentity(name: item.artist))
        case .album: navigation.goToAlbum(AlbumIdentity(artist: item.artist, name: item.name))
        case .track: navigation.goToTrack(TrackIdentity(artist: item.artist, name: item.name))
        }
    }

    private func load() async {
        let items = options.items
        // What is shown stays up while the next one is read, unless it is of another kind.
        if comparison?.series.first?.item.kind != items.first?.kind { comparison = nil }
        guard !items.isEmpty else { comparison = nil; return }
        isLoading = true
        do {
            let made = try await SideBySide.load(items, container: modelContainer)
            guard !Task.isCancelled else { return }
            comparison = made
            errorMessage = nil
            hasLoaded = true
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "Couldn’t read your history: \(error.localizedDescription)"
            hasLoaded = true
        }
        isLoading = false
    }
}

extension SideBySideView.Options {
    /// Whether the chart marks swaps: they need the calendar, months, and two to compare.
    func showsSwaps(_ comparison: SideBySide.Comparison) -> Bool { showing == .months && alignment == .date && highlightsSwaps && comparison.series.count > 1 }

    /// The full library, when it is on the chart.
    func library(in comparison: SideBySide.Comparison) -> SideBySide.Series? { alignment == .date && showsLibrary ? comparison.library : nil }

    /// A choice that wasn't saved has its default, so one added later never loses the others.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        kind = try saved.decodeIfPresent(SideBySide.Kind.self, forKey: .kind) ?? kind
        artists = try saved.decodeIfPresent([SideBySide.Item].self, forKey: .artists) ?? artists
        albums = try saved.decodeIfPresent([SideBySide.Item].self, forKey: .albums) ?? albums
        tracks = try saved.decodeIfPresent([SideBySide.Item].self, forKey: .tracks) ?? tracks
        showing = try saved.decodeIfPresent(SideBySideView.Showing.self, forKey: .showing) ?? showing
        alignment = try saved.decodeIfPresent(SideBySide.Alignment.self, forKey: .alignment) ?? alignment
        smoothing = try saved.decodeIfPresent(SideBySide.Smoothing.self, forKey: .smoothing) ?? smoothing
        separateRows = try saved.decodeIfPresent(Bool.self, forKey: .separateRows) ?? separateRows
        highlightsSwaps = try saved.decodeIfPresent(Bool.self, forKey: .highlightsSwaps) ?? highlightsSwaps
        showsLibrary = try saved.decodeIfPresent(Bool.self, forKey: .showsLibrary) ?? showsLibrary
    }
}

/// The ways to get started when nothing is chosen.
struct SideBySideStarters: View {
    let kind: SideBySide.Kind
    let onSearch: () -> Void
    let onTop: () -> Void
    let onRandom: () -> Void
    let onSurprise: () -> Void
    let onClosest: () -> Void

    var body: some View {
        VStack(spacing: 8) { buttons }
    }

    @ViewBuilder
    private var buttons: some View {
        let one = kind.rawValue, many = kind.plural.lowercased()
        Button("Search…", action: onSearch).help("Choose the \(many) yourself")
        Button("My Top \(SideBySide.starters)", action: onTop).help("Your most played \(many)")
        Button("Random \(SideBySide.starters)", action: onRandom).help("Any \(SideBySide.starters) \(many) you have played at least \(SideBySide.enoughPlays) times")
        Button("Surprise Me", action: onSurprise).help("Two of your most played \(many) with a story: a close finish, one just past the other, or two that took turns")
        Button("Closest Matches…", action: onClosest).help("Choose one \(one), and the \(many) in your history most like it are added, by Last.fm’s similar \(kind == .track ? "tracks" : "artists")")
    }
}

struct SideBySideControls: View {
    @Binding var options: SideBySideView.Options

    var body: some View {
        ToolControlsFlow {
            Picker("Compare", selection: $options.kind) { ForEach(SideBySide.Kind.allCases) { Text($0.plural).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("What to compare. Each kind keeps its own list.")
            Picker("Show", selection: $options.showing) { ForEach(SideBySideView.Showing.allCases) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Running total: every play so far. Each month: how much you played them in each month.")
            Picker("Line up", selection: $options.alignment) { ForEach(SideBySide.Alignment.allCases) { Text($0.label).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("By date: on the calendar. Since first play: every line starts at its own first play, to see which caught on fastest.")
            if options.showing == .months {
                Picker("Layout", selection: $options.separateRows) {
                    Text("Overlaid").tag(false)
                    Text("Separate rows").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("All on one chart, or a row for each on the same scale.")
                Picker("Smoothing", selection: $options.smoothing) { ForEach(SideBySide.Smoothing.allCases) { Text($0.label).tag($0) } }
                    .fixedSize()
                    .help("An average of the last few whole months makes the rises and falls easier to follow. Exact months shows every month as it was.")
                Toggle("Highlight swaps", isOn: $options.highlightsSwaps)
                    .toggleStyle(.checkbox).fixedSize()
                    .help("Tints the stretches where one rose while another fell, in the color of the one that rose. Lines the chart up by date.")
            }
            Toggle(SideBySide.libraryName, isOn: $options.showsLibrary)
                .toggleStyle(.checkbox).fixedSize()
                .help("Adds everything you played as a dashed grey line, made smaller to fit. Lines the chart up by date.")
        }
    }
}

/// The chosen items in their colours. Clicking a name brings its line forward.
struct SideBySideItemsBar: View {
    let items: [SideBySide.Item]
    let comparison: SideBySide.Comparison?
    let kind: SideBySide.Kind
    @Binding var focus: String?
    let onAdd: () -> Void
    let onRemove: (SideBySide.Item) -> Void
    let onStartOver: () -> Void
    var canShare = false
    var shareCard: @MainActor () -> ShareCard? = { nil }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if !items.isEmpty {
            AskFlowLayout(spacing: 8) {
                ForEach(items) { chip($0) }
                Button(action: onAdd) { Label("Add \(kind.searchKind.label)", systemImage: "plus") }
                    .controlSize(.large)
                    .disabled(items.count >= SideBySide.most)
                    .help(items.count >= SideBySide.most ? "Five is the most that can be compared at once." : "Add another to the chart")
                Button("Start Over", action: onStartOver)
                    .controlSize(.large)
                    .help("Clear these \(kind.plural.lowercased()) and choose again")
                ShareButton(card: shareCard, isEnabled: canShare)
                    .controlSize(.large)
            }
        }
    }

    private func chip(_ item: SideBySide.Item) -> some View {
        let isFocused = focus == item.id
        let color = SideBySideColors.color(item.slot, scheme: colorScheme)
        return HStack(spacing: 6) {
            Button { focus = isFocused ? nil : item.id } label: {
                HStack(spacing: 6) {
                    EntityThumbnail(url: comparison?.series.first { $0.id == item.id }?.imageURL, entity: item.kind.searchKind.entity).frame(width: 24, height: 24)
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.name).font(AppTypography.metadata).lineLimit(1)
                        if item.kind != .artist { Text(item.artist).font(AppTypography.supportingDense).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .frame(maxWidth: 220, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isFocused ? "Show every line in its color again" : "Bring this line forward")
            .accessibilityAddTraits(isFocused ? .isSelected : [])
            Button { onRemove(item) } label: { Image(systemName: "xmark").font(AppTypography.denseBadge).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Remove from the comparison").accessibilityLabel("Remove \(item.name)")
        }
        .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 4)
        .background(isFocused ? color.opacity(0.18) : Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(isFocused ? color : Color.secondary.opacity(0.25), lineWidth: 1) }
    }
}

/// The chart, what is worth saying under it, and the table.
struct SideBySideResults: View {
    let comparison: SideBySide.Comparison
    @Binding var options: SideBySideView.Options
    let focus: String?
    let needsAnother: Bool
    /// nil while the closest matches are being found.
    var onClosest: (() -> Void)?
    let onOpen: (SideBySide.Item) -> Void
    @State var replay: SideBySideReplay?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A replay is of what was on the chart when it began.
    private struct Shown: Equatable {
        let options: SideBySideView.Options
        let items: [String]
        let now: Date
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if needsAnother {
                HStack(spacing: 10) {
                    Text("Add at least one more to compare.").font(AppTypography.metadata).foregroundStyle(.secondary)
                    if let onClosest, let kind = comparison.series.first?.item.kind {
                        Button("Add Closest Matches", action: onClosest).help("Adds up to \(SideBySide.starters) \(kind.plural.lowercased()) from your history that are most like this one, by Last.fm’s similar \(kind == .track ? "tracks" : "artists")")
                    }
                }
            }
            if !comparison.missing.isEmpty {
                Text("No plays in your history: \(comparison.missing.map(\.name).formatted(.list(type: .and))).").font(AppTypography.metadata).foregroundStyle(.secondary)
            }
            if !comparison.series.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    scoreboard
                    chart
                    ForEach(SideBySide.notes(comparison, options: options, focus: focus), id: \.self) { Text($0).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                .modifier(SideBySideCard())
                SideBySideTable(comparison: comparison, library: options.library(in: comparison), onOpen: onOpen).modifier(SideBySideCard())
                let changes = SideBySide.leadChanges(comparison.series)
                if !changes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Who passed whom").font(AppTypography.sectionTitle)
                        ForEach(changes, id: \.self.text) { Text($0.text).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true) }
                    }
                    .modifier(SideBySideCard())
                }
                let shared = SideBySide.sharedToShow(comparison, focus: focus)
                if !shared.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Shared days").font(AppTypography.sectionTitle)
                        ForEach(shared, id: \.ids) { Text($0.text).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true) }
                    }
                    .modifier(SideBySideCard())
                }
                let chases = SideBySide.catchUps(comparison)
                if !chases.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Who’s catching whom").font(AppTypography.sectionTitle)
                        ForEach(chases, id: \.self.text) { Text($0.text).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true) }
                        Text("If each keeps up its recent pace, which often changes. Only those gaining over both the last 3 and the last 12 months are listed.")
                            .font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .modifier(SideBySideCard())
                }
            }
        }
    }

    /// The chart's main plot, or nil with too little for a line.
    private var plot: SideBySideChart.Plot? {
        if options.showing == .total { return SideBySide.totalsPlot(comparison, alignment: options.alignment) }
        let plot = SideBySide.monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing, bars: options.separateRows)
        return (plot.lines.map(\.points.count).max() ?? 0) < 2 ? nil : plot
    }

    private func when(_ x: Double) -> String { SideBySide.whenText(x, comparison, showing: options.showing, alignment: options.alignment) }

    @ViewBuilder
    private var scoreboard: some View {
        if let plot {
            SideBySideScoreboard(
                comparison: comparison, score: options.showing == .months ? SideBySide.score(comparison, alignment: options.alignment) : nil, domain: plot.domain, replay: replay, when: when,
                onReplay: { replay = SideBySideReplay(isStepped: reduceMotion) }, onStop: { replay = nil }
            )
            .task(id: replay) {
                guard let replay, replay.frozen == nil else { return }
                try? await Task.sleep(for: .seconds(SideBySideReplay.seconds + SideBySideReplay.rest))
                if !Task.isCancelled { self.replay = nil }
            }
            .onChange(of: Shown(options: options, items: comparison.series.map(\.id), now: comparison.now)) { replay = nil }
        }
    }

    private var showsSwaps: Bool { options.showsSwaps(comparison) }
    private var showsLibrary: Bool { options.library(in: comparison) != nil }

    @ViewBuilder
    private var chart: some View {
        let swaps = showsSwaps ? SideBySide.mostSwaps(comparison, focus: focus) : nil
        if options.showing == .total {
            let plot = SideBySide.totalsPlot(comparison, alignment: options.alignment, library: showsLibrary)
            SideBySideChart(plot: plot, focus: focus, replay: replay, leads: replay == nil ? [] : SideBySide.totalsLeads(comparison, alignment: options.alignment, plot: plot), isTotal: true, when: when, describe: describe) { x, tolerance in
                SideBySide.totalsReading(comparison, alignment: options.alignment, library: showsLibrary, x: x, tolerance: tolerance)
            }
            .frame(height: 360)
        } else {
            let plot = SideBySide.monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing, swaps: swaps, library: showsLibrary)
            if (plot.lines.map(\.points.count).max() ?? 0) < 2 {
                ContentUnavailableView {
                    Label("Not enough months yet", systemImage: SideBySide.symbol)
                } description: {
                    Text(options.smoothing == .none ? "This needs plays from at least two months." : "A \(options.smoothing.label) needs a longer history.")
                } actions: {
                    if options.smoothing != .none { Button("Show Exact Months") { options.smoothing = .none } }
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else if options.separateRows {
                ForEach(comparison.series) { series in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(series.item.name).font(AppTypography.compactTitle).foregroundStyle(swaps?.ids.contains(series.id) ?? (focus == nil || focus == series.id) ? .primary : .secondary).lineLimit(1)
                        SideBySideChart(
                            plot: SideBySide.monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing, only: series.id, bars: true, swaps: swaps, library: showsLibrary), focus: focus, paired: swaps?.ids, namesLines: false, replay: replay,
                            describe: describe
                        ) { x, _ in SideBySide.monthsReading(comparison, alignment: options.alignment, smoothing: options.smoothing, only: series.id, swaps: swaps, library: showsLibrary, x: x) }
                        .frame(height: 102)
                    }
                }
            } else {
                SideBySideChart(plot: plot, focus: focus, paired: swaps?.ids, replay: replay, leads: replay == nil ? [] : SideBySide.leads(plot), when: when, describe: describe) { x, _ in
                    SideBySide.monthsReading(comparison, alignment: options.alignment, smoothing: options.smoothing, swaps: swaps, library: showsLibrary, x: x)
                }
                .frame(height: 360)
            }
            if showsSwaps {
                Text(swaps?.text(months: comparison.monthStarts) ?? noSwaps).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var noSwaps: String {
        let only = focus.flatMap { id in comparison.series.first { $0.id == id } }
        return only.map { "\($0.item.name) never clearly rose while another of these fell, or the other way round." } ?? "None of these clearly rose while another fell."
    }

    private func describe(_ id: String) -> String {
        guard let series = comparison.series.first(where: { $0.id == id }) else { return "" }
        return "\(series.item.name): \(SideBySide.counted(series.times.count, "play")) since \(SideBySide.dayText(series.first)), most in \(SideBySide.monthText(comparison.monthStarts[series.busiestMonth]))"
    }
}

extension SideBySide {
    /// What the chart needs explained under it. `onScreen` is off for a share card, where there is nothing to click.
    static func notes(_ comparison: Comparison, options: SideBySideView.Options, focus: String?, onScreen: Bool = true) -> [String] {
        var notes: [String] = []
        if onScreen, let library = libraryNote(comparison, options: options) { notes.append(library) }
        if onScreen, options.showing == .months, let score = score(comparison, alignment: options.alignment), !score.cells.isEmpty {
            notes.append("The strip under the chart shows who won each month: the one you played most\(score.ties() > 0 ? ", or grey for a tie" : "").")
        }
        if options.showsSwaps(comparison) {
            let which = comparison.series.count > 2 && focus == nil ? " It shows the pair that swapped most\(onScreen ? "; click a name above to see that one’s swaps" : "")." : ""
            notes.append("A tint marks a swap, in the color of the one that rose, judged by 3-month averages." + which)
        }
        if options.showing == .total, comparison.series.contains(where: { !$0.milestones.isEmpty }) { notes.append("Dots mark milestones, such as the 100th and 1,000th play.") }
        if options.showing == .months, options.smoothing != .none {
            notes.append("Each point is the average of the last \(options.smoothing.rawValue) whole months, which flattens short bursts.")
        }
        let known = knownFromTheStart(comparison)
        if options.alignment == .firstPlay, !known.isEmpty {
            let names = known.map(\.name).formatted(.list(type: .and)), start = dayText(comparison.historyStart)
            notes.append(onScreen ? "Your history starts on \(start). You played \(names) within a month of that, so the real first play may be older."
                : "My history starts on \(start). I played \(names) within a month of that, so the real first play may be older.")
        }
        return notes
    }

    /// The moment at a place on the chart, short enough to run while a replay plays.
    static func whenText(_ x: Double, _ comparison: Comparison, showing: SideBySideView.Showing, alignment: Alignment) -> String {
        switch (showing, alignment) {
        case (.total, .date): return monthText(Date(timeIntervalSinceReferenceDate: x))
        case (.months, .date): return comparison.monthStarts[safe: Int(x.rounded())].map(monthText) ?? ""
        case (.total, .firstPlay), (.months, .firstPlay):
            let months = showing == .total ? Int(x / 86400 / 30.44) : Int(x.rounded())
            return months < 12 ? "month \(months + 1)" : "year \(months / 12 + 1), month \(months % 12 + 1)"
        }
    }

    /// The full library as it is drawn, with how much smaller; nil when it isn't on the chart.
    static func libraryLine(_ comparison: Comparison, options: SideBySideView.Options) -> SideBySideChart.Library? {
        guard options.library(in: comparison) != nil else { return nil }
        let plot = options.showing == .total ? totalsPlot(comparison, alignment: options.alignment, library: true)
            : monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing, library: true)
        return plot.library.flatMap { $0.points.isEmpty ? nil : $0 }
    }

    /// A share card says it in the key under its chart.
    static func libraryNote(_ comparison: Comparison, options: SideBySideView.Options) -> String? {
        guard let line = libraryLine(comparison, options: options) else { return nil }
        guard line.divisor > 1 else { return "The dashed line is everything you played." }
        return "The dashed line is everything you played, drawn at 1/\(line.divisor.formatted()) of its height to fit: compare its shape, not its height. Point at the chart for the real numbers."
    }
}

extension SideBySide.LeadChange {
    var text: String { "\(leader.name) passed \(passed.name) on \(SideBySide.dayText(date)), and has stayed ahead or level since." }
}

extension SideBySide.SwapPair {
    func text(months: [Date]) -> String {
        guard let biggest else { return "" }
        let when = "\(SideBySide.monthText(months[biggest.from])) to \(SideBySide.monthText(months[biggest.through]))"
        let change = "\(biggest.riser.name) rose from \(SideBySide.rateText(biggest.rose.lowerBound)) to \(SideBySide.rateText(biggest.rose.upperBound)) a month while \(biggest.faller.name) fell from \(SideBySide.rateText(biggest.fell.upperBound)) to \(SideBySide.rateText(biggest.fell.lowerBound))."
        return "\(a.name) and \(b.name) swapped \(swaps.count == 1 ? "once. From" : "\(swaps.count) times. The biggest: from") \(when), \(change)"
    }
}

extension SideBySide.CatchUp {
    var text: String {
        "\(chaser.name) would pass \(leader.name) around \(SideBySide.monthText(date)): \(SideBySide.counted(behind, "play")) behind, gaining about \(SideBySide.rateText(gain)) a month."
    }
}

private struct SideBySideCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.45), lineWidth: 1) }
    }
}

struct SideBySideTable: View {
    let comparison: SideBySide.Comparison
    /// A last row for everything played, when it is on the chart.
    var library: SideBySide.Series?
    let onOpen: (SideBySide.Item) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var rows: [SideBySide.Series] { comparison.series + [library].compactMap(\.self) }

    private static let headings = ["Plays", "Last 12 months", "Pace a month", "First play", "Busiest month", "Latest milestone"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                GridRow {
                    Text(comparison.series.first?.item.kind.searchKind.label ?? "")
                    ForEach(Self.headings, id: \.self) { Text($0).fixedSize().gridColumnAlignment(.trailing).help($0 == "Pace a month" ? Self.paceHelp : "") }
                }
                .font(AppTypography.tableHeading).foregroundStyle(.secondary)
                ForEach(rows) { series in
                    Divider()
                    GridRow {
                        name(series).frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(values(series).enumerated()), id: \.offset) { value in
                            VStack(alignment: .trailing, spacing: 0) {
                                Text(value.element.main).font(AppTypography.tableValue)
                                if let detail = value.element.detail { Text(detail).font(AppTypography.compactMetadata).foregroundStyle(.secondary) }
                            }
                            .fixedSize()
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rows) { series in
                    VStack(alignment: .leading, spacing: 4) {
                        name(series)
                        ForEach(Array(zip(Self.headings, values(series))), id: \.0) { heading, value in
                            HStack { Text(heading).foregroundStyle(.secondary); Spacer(minLength: 12); Text([value.main, value.detail].compactMap(\.self).joined(separator: ", ")).monospacedDigit() }.font(AppTypography.metadata)
                        }
                    }
                    if series.id != rows.last?.id { Divider() }
                }
            }
        }
    }

    private static let paceHelp = "Plays a month over the last 3 whole months, against the 3 before them"

    private struct Value {
        let main: String
        var detail: String?
    }

    private func values(_ series: SideBySide.Series) -> [Value] {
        let pace = SideBySide.pace(series, in: comparison)
        return [
            Value(main: series.times.count.formatted()), Value(main: series.playsLastYear.formatted()),
            Value(main: pace?.nowText ?? "Too early", detail: pace?.changeText), Value(main: SideBySide.dayText(series.first)),
            Value(main: "\(SideBySide.monthText(comparison.monthStarts[series.busiestMonth])) (\(series.months[series.busiestMonth].formatted()))"),
            Value(main: series.milestones.last.map { "\($0.plays.formatted()), \(SideBySide.monthText($0.date))" } ?? "None yet"),
        ]
    }

    @ViewBuilder
    private func name(_ series: SideBySide.Series) -> some View {
        if series.id == library?.id {
            HStack(spacing: 8) {
                SideBySideDash(width: 10)
                Text(series.item.name).font(AppTypography.contentTitle).foregroundStyle(.secondary)
            }
        } else {
            link(series)
        }
    }

    private func link(_ series: SideBySide.Series) -> some View {
        let item = series.item
        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(SideBySideColors.color(item.slot, scheme: colorScheme)).frame(width: 10, height: 10)
            Button { onOpen(item) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).font(AppTypography.contentTitle).lineLimit(2).multilineTextAlignment(.leading)
                    if item.kind != .artist { Text(item.artist).font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(1) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .entityContextMenu(target: item.target, currentImageURL: series.imageURL, onOpen: { onOpen(item) })
    }
}

/// "‹ Library › Artist Map": the way back to the tab or page a tool was asked for from, as the Query page shows its way back.
struct ToolReturnBreadcrumb: View {
    let title: String
    let page: String
    let help: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: action) {
                Image(systemName: "chevron.left")
                    .font(AppTypography.navigationIcon)
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(.separator.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(help)
            Button(title, action: action)
                .buttonStyle(.plain)
                .font(AppTypography.metadata)
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(AppTypography.denseBadge)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(page).font(AppTypography.compactTitle)
            Spacer()
        }
    }
}
