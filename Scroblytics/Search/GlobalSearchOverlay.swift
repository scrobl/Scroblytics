import SwiftUI
import SwiftData
import AppKit

/// App-wide ⌘F search: a grouped command palette with native keyboard
/// navigation and navigation destinations.
struct GlobalSearchOverlay: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var isPresented: Bool
    let onSelect: (SearchResult) -> Void
    var allowedKinds: Set<SearchResultKind>? = nil
    #if DEBUG
    /// For offscreen layout pictures only: what the overlay opens with.
    var debugStart: (query: String, scope: SearchResultKind?)? = nil
    #endif

    @State private var query = ""
    @State private var candidates: GlobalSearchEngine.Candidates?
    @State private var results: [SearchResult] = []
    @State private var totals: [SearchResultKind: Int] = [:]
    /// The one kind being searched, or nil for every kind the overlay allows.
    @State private var scope: SearchResultKind?
    @State private var selectedIndex = 0
    @FocusState private var isFieldFocused: Bool
    @State private var keyMonitor: Any?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The kinds this overlay can show, in display order.
    private var availableKinds: [SearchResultKind] {
        SearchResultKind.allCases.filter { allowedKinds?.contains($0) ?? true }
    }

    /// Whether the All / Artists / Albums / Tracks buttons are offered (only when more than one kind can be shown).
    private var offersScopes: Bool { availableKinds.count > 1 }

    /// The kinds searched right now.
    private var searchedKinds: [SearchResultKind] {
        if let scope { return [scope] }
        return availableKinds
    }

    private var placeholder: String {
        switch searchedKinds {
        case [.artist]: "Search artists…"
        case [.album]: "Search albums…"
        case [.track]: "Search tracks…"
        default: "Search artists, albums, tracks…"
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.opacity(0.40)
                    .ignoresSafeArea()
                    .onTapGesture { isPresented = false }

                VStack(alignment: .leading, spacing: 0) {
                    searchField
                    if offersScopes { scopeBar }
                    Divider()
                    searchContent
                }
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(.separator.opacity(0.5), lineWidth: 1)
                }
                .frame(width: min(640, max(0, proxy.size.width - 32)))
                .frame(maxHeight: max(0, proxy.size.height - 32))
                .shadow(radius: 24)
            }
        }
        .task { await loadCandidates() }
        .onChange(of: query) { _, _ in updateResults() }
        .onChange(of: scope) { _, _ in updateResults() }
        .onAppear {
            // The field takes the keyboard at once; what is typed while the library loads is kept and searched when it arrives.
            isFieldFocused = true
            #if DEBUG
            if let debugStart { query = debugStart.query; scope = debugStart.scope }
            #endif
            Task { @MainActor in
                await Task.yield()
                isFieldFocused = true
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                switch event.keyCode {
                case 125: moveSelection(1); return nil
                case 126: moveSelection(-1); return nil
                case 36: commitSelection(); return nil
                case 53: isPresented = false; return nil
                case 48 where offersScopes:
                    moveScope(event.modifierFlags.contains(.shift) ? -1 : 1)
                    return nil
                default: return event
                }
            }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($isFieldFocused)
                .frame(minWidth: 0)
            Button {
                isPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("Close Search")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    /// All / Artists / Albums / Tracks, with how many of each match once something is typed. Tab and Shift-Tab move between them.
    private var scopeBar: some View {
        HStack(spacing: 6) {
            scopeButton(nil, label: "All", count: trimmedQuery.isEmpty || candidates == nil ? nil : availableKinds.reduce(0) { $0 + (totals[$1] ?? 0) })
            ForEach(availableKinds, id: \.self) { kind in
                scopeButton(kind, label: kind.pluralLabel, count: trimmedQuery.isEmpty || candidates == nil ? nil : totals[kind] ?? 0)
            }
            Spacer(minLength: 8)
            Text("Tab to switch")
                .font(AppTypography.compactMetadata)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .layoutPriority(-1)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func scopeButton(_ kind: SearchResultKind?, label: String, count: Int?) -> some View {
        let selected = scope == kind
        return Button {
            scope = kind
        } label: {
            HStack(spacing: 4) {
                Text(label)
                if let count {
                    Text(count.formatted())
                        .monospacedDigit()
                        .foregroundStyle(selected ? Color.primary.opacity(0.75) : Color.secondary)
                }
            }
            .font(AppTypography.compactMetadata.weight(selected ? .semibold : .regular))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(selected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(kind.map { "Search only \($0.pluralLabel.lowercased())" } ?? "Search artists, albums and tracks together")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var searchContent: some View {
        if candidates == nil {
            ProgressView("Loading your library…")
                .frame(maxWidth: .infinity, minHeight: 96)
        } else if trimmedQuery.isEmpty {
            Text("Start typing to search your scrobble history.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 96)
        } else if results.isEmpty {
            Text("No results for “\(trimmedQuery)”.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 96)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(SearchResultKind.allCases.enumerated()), id: \.element) { kindIndex, kind in
                            let sectionResults = results.filter { $0.kind == kind }
                            if !sectionResults.isEmpty {
                                if hasVisibleSection(before: kindIndex) {
                                    Divider().padding(.vertical, 4)
                                }
                                HStack(alignment: .firstTextBaseline) {
                                    Text(kind.pluralLabel)
                                        .font(AppTypography.tableHeading.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer(minLength: 8)
                                    if let total = totals[kind], total > sectionResults.count {
                                        if scope == nil, offersScopes {
                                            Button("Show all \(total.formatted())") { scope = kind }
                                                .buttonStyle(.link)
                                                .font(AppTypography.compactMetadata)
                                                .help("Search only \(kind.pluralLabel.lowercased())")
                                        } else {
                                            Text("Top \(sectionResults.count.formatted()) of \(total.formatted())")
                                                .font(AppTypography.compactMetadata)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                                .padding(.bottom, 4)
                                ForEach(sectionResults) { result in
                                    let index = results.firstIndex(of: result) ?? 0
                                    Button {
                                        selectedIndex = index
                                        commitSelection()
                                    } label: {
                                        resultRow(result, isSelected: index == selectedIndex)
                                    }
                                    .buttonStyle(.plain)
                                    .entityContextMenu(target: imageTarget(for: result))
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 520)
                .onChange(of: selectedIndex) { _, newValue in
                    guard results.indices.contains(newValue) else { return }
                    proxy.scrollTo(results[newValue].id, anchor: .center)
                }
            }
        }
    }

    private func hasVisibleSection(before kindIndex: Int) -> Bool {
        SearchResultKind.allCases.prefix(kindIndex).contains { kind in
            results.contains { $0.kind == kind }
        }
    }

    /// Shows the list kept from the last search at once, then the current one (the same list unless plays, names or pictures changed).
    private func loadCandidates() async {
        let container = modelContext.container
        if let kept = await GlobalSearchIndex.shared.latest {
            candidates = kept
            updateResults()
        }
        let fresh = await GlobalSearchIndex.shared.current(container: container)
        candidates = fresh
        updateResults(keepingSelection: true)
    }

    private func updateResults(keepingSelection: Bool = false) {
        guard let candidates else { return }
        let kinds = searchedKinds
        let outcome = GlobalSearchEngine.search(
            candidates: candidates, query: query, kinds: Set(kinds),
            limitPerKind: kinds.count == 1 ? GlobalSearchEngine.rowsForOneKind : GlobalSearchEngine.rowsPerKindMixed
        )
        let previous = results.indices.contains(selectedIndex) ? results[selectedIndex].id : nil
        results = outcome.results
        totals = outcome.totals
        if keepingSelection, let previous, let index = results.firstIndex(where: { $0.id == previous }) {
            selectedIndex = index
        } else {
            selectedIndex = 0
        }
    }

    /// Tab / Shift-Tab: All, then each kind, round and round.
    private func moveScope(_ delta: Int) {
        let order: [SearchResultKind?] = [nil] + availableKinds.map(Optional.some)
        let current = order.firstIndex(of: scope) ?? 0
        scope = order[(current + delta + order.count) % order.count]
    }

    private func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        selectedIndex = max(0, min(results.count - 1, selectedIndex + delta))
    }

    private func commitSelection() {
        guard results.indices.contains(selectedIndex) else { return }
        let result = results[selectedIndex]
        isPresented = false
        onSelect(result)
    }

    private func resultRow(_ result: SearchResult, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            EntityThumbnail(url: result.imageURL, entity: result.kind.entity)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(result.title)
                        .font(AppTypography.contentTitle)
                        .lineLimit(1)
                    CustomItemIcons(
                        entity: result.kind.entity, name: result.title, artist: result.album?.artist,
                        font: AppTypography.metadata
                    )
                }
                if let subtitle = result.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppTypography.compactMetadata)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12).layoutPriority(-2)
            Text("\(result.playCount.formatted()) plays")
                .font(AppTypography.compactMetadata.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if result.kind == .track, let track = result.track {
                TrackLovedIndicator(
                    artist: track.artist, track: track.name,
                    initialValue: false, font: AppTypography.metadata
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
        .contentShape(Rectangle())
    }

    private func imageTarget(for result: SearchResult) -> ImageTarget {
        switch result.kind {
        case .artist:
            return ImageTarget(kind: .artist, artist: result.artist?.name ?? result.title, album: nil, track: nil)
        case .album:
            return ImageTarget(
                kind: .album, artist: result.album?.artist ?? "",
                album: result.album?.name ?? result.title, track: nil
            )
        case .track:
            return ImageTarget(
                kind: .track, artist: result.track?.artist ?? "",
                album: result.track?.album, track: result.track?.name ?? result.title
            )
        }
    }
}
