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
        var showing = Showing.total
        var alignment = SideBySide.Alignment.date
        var smoothing = SideBySide.Smoothing.six
        var separateRows = false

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
                    onAdd: { isChoosing = true }, onRemove: remove
                )
                if let errorMessage { Text(errorMessage).font(AppTypography.compactMetadata).foregroundStyle(.red) }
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
                Button("Add…") { isChoosing = true }
                Button("Start With My Top 3") { startWithTop() }
            }
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if let comparison {
            SideBySideResults(
                comparison: comparison, options: $options, focus: focus,
                needsAnother: options.items.count < SideBySide.fewest,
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

    private func choose(_ result: SearchResult) {
        guard let item = SideBySide.Item(result) else { return }
        options.items = SideBySide.adding(item, to: options.items)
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
        isChoosing = true
    }

    private func startWithTop() {
        let kind = options.kind
        Task {
            let top = await SideBySide.topItems(kind, count: 3, container: modelContainer)
            // Something may have been chosen, or another kind picked, while the list was read.
            guard options.kind == kind, options.items.isEmpty else { return }
            options.items = top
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
            }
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if !items.isEmpty {
            AskFlowLayout(spacing: 8) {
                ForEach(items) { chip($0) }
                Button(action: onAdd) { Label("Add \(kind.searchKind.label)", systemImage: "plus") }
                    .controlSize(.large)
                    .disabled(items.count >= SideBySide.most)
                    .help(items.count >= SideBySide.most ? "Five is the most that can be compared at once." : "Add another to the chart")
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
            .help(isFocused ? "Show every line in its colour again" : "Bring this line forward")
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
    let onOpen: (SideBySide.Item) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if needsAnother {
                Text("Add at least one more to compare.").font(AppTypography.metadata).foregroundStyle(.secondary)
            }
            if !comparison.missing.isEmpty {
                Text("No plays in your history: \(comparison.missing.map(\.name).formatted(.list(type: .and))).").font(AppTypography.metadata).foregroundStyle(.secondary)
            }
            if !comparison.series.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    chart
                    ForEach(notes, id: \.self) { Text($0).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                .modifier(SideBySideCard())
                SideBySideTable(comparison: comparison, onOpen: onOpen).modifier(SideBySideCard())
                let changes = SideBySide.leadChanges(comparison.series)
                if !changes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Who passed whom").font(AppTypography.sectionTitle)
                        ForEach(changes, id: \.self.text) { Text($0.text).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true) }
                    }
                    .modifier(SideBySideCard())
                }
            }
        }
    }

    @ViewBuilder
    private var chart: some View {
        if options.showing == .total {
            SideBySideChart(plot: SideBySide.totalsPlot(comparison, alignment: options.alignment), focus: focus, describe: describe) { x, tolerance in
                SideBySide.totalsReading(comparison, alignment: options.alignment, x: x, tolerance: tolerance)
            }
            .frame(height: 340)
        } else {
            let plot = SideBySide.monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing)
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
                        Text(series.item.name).font(AppTypography.compactTitle).foregroundStyle(focus == nil || focus == series.id ? .primary : .secondary).lineLimit(1)
                        SideBySideChart(
                            plot: SideBySide.monthsPlot(comparison, alignment: options.alignment, smoothing: options.smoothing, only: series.id, bars: true), focus: focus, namesLines: false,
                            describe: describe
                        ) { x, _ in SideBySide.monthsReading(comparison, alignment: options.alignment, smoothing: options.smoothing, only: series.id, x: x) }
                        .frame(height: 92)
                    }
                }
            } else {
                SideBySideChart(plot: plot, focus: focus, describe: describe) { x, _ in
                    SideBySide.monthsReading(comparison, alignment: options.alignment, smoothing: options.smoothing, x: x)
                }
                .frame(height: 340)
            }
        }
    }

    private var notes: [String] {
        var notes: [String] = []
        if options.showing == .total, comparison.series.contains(where: { !$0.milestones.isEmpty }) { notes.append("Dots mark milestones, such as the 100th and 1,000th play.") }
        if options.showing == .months, options.smoothing != .none {
            notes.append("Each point is the average of the last \(options.smoothing.rawValue) whole months, which flattens short bursts.")
        }
        let known = SideBySide.knownFromTheStart(comparison)
        if options.alignment == .firstPlay, !known.isEmpty {
            notes.append("Your history starts on \(SideBySide.dayText(comparison.historyStart)). You played \(known.map(\.name).formatted(.list(type: .and))) within a month of that, so the real first play may be older.")
        }
        return notes
    }

    private func describe(_ id: String) -> String {
        guard let series = comparison.series.first(where: { $0.id == id }) else { return "" }
        return "\(series.item.name): \(SideBySide.counted(series.times.count, "play")) since \(SideBySide.dayText(series.first)), most in \(SideBySide.monthText(comparison.monthStarts[series.busiestMonth]))"
    }
}

extension SideBySide.LeadChange {
    var text: String { "\(leader.name) passed \(passed.name) on \(SideBySide.dayText(date)), and has stayed ahead or level since." }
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
    let onOpen: (SideBySide.Item) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private static let headings = ["Plays", "Last 12 months", "First play", "Busiest month", "Latest milestone"]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                GridRow {
                    Text(comparison.series.first?.item.kind.searchKind.label ?? "")
                    ForEach(Self.headings, id: \.self) { Text($0).fixedSize().gridColumnAlignment(.trailing) }
                }
                .font(AppTypography.tableHeading).foregroundStyle(.secondary)
                ForEach(comparison.series) { series in
                    Divider()
                    GridRow {
                        name(series).frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                        ForEach(Array(values(series).enumerated()), id: \.offset) { Text($0.element).font(AppTypography.tableValue).fixedSize() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(comparison.series) { series in
                    VStack(alignment: .leading, spacing: 4) {
                        name(series)
                        ForEach(Array(zip(Self.headings, values(series))), id: \.0) { heading, value in
                            HStack { Text(heading).foregroundStyle(.secondary); Spacer(minLength: 12); Text(value).monospacedDigit() }.font(AppTypography.metadata)
                        }
                    }
                    if series.id != comparison.series.last?.id { Divider() }
                }
            }
        }
    }

    private func values(_ series: SideBySide.Series) -> [String] {
        [
            series.times.count.formatted(), series.playsLastYear.formatted(), SideBySide.dayText(series.first),
            "\(SideBySide.monthText(comparison.monthStarts[series.busiestMonth])) (\(series.months[series.busiestMonth].formatted()))",
            series.milestones.last.map { "\($0.plays.formatted()), \(SideBySide.monthText($0.date))" } ?? "None yet",
        ]
    }

    private func name(_ series: SideBySide.Series) -> some View {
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
