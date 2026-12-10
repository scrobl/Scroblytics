import SwiftData
import SwiftUI

/// Tools › Custom Icons: the person's own marks. Each has a symbol, a colour and a rule made of Query conditions, for songs, albums or
/// artists, and shows beside every matching one: a song's wherever the heart and flag show, an album's or artist's beside its name.
struct CustomIconsView: View {
    let modelContainer: ModelContainer
    let openQuery: (QuerySpec, String, String?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(CustomIconStore.self) private var store
    @State private var editing: CustomIconDefinition?
    @State private var deleting: CustomIconDefinition?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageSettingsHeader("Custom Icons") {
                    Button("New Icon…", systemImage: "plus") { editing = newIcon() }
                }
                ToolHeadlineCard("YOUR OWN MARKS") {
                    Text("Define an icon with a rule, such as a tag, and it shows beside every matching song, album or artist, in the order listed below.")
                }
                if store.definitions.isEmpty {
                    ContentUnavailableView(
                        "No icons yet", systemImage: "star.circle",
                        description: Text("Choose New Icon to make one, for example a microphone on everything you’ve tagged “live”.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    list
                    if !playlistNames.isEmpty { playlistFooter }
                    if store.isUpdating {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking your library…").font(AppTypography.metadata).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("Custom Icons")
        .sheet(item: $editing) { definition in
            CustomIconEditor(modelContainer: modelContainer, definition: definition, isNew: !store.definitions.contains { $0.id == definition.id })
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { definition in
            Button("Delete", role: .destructive) { change { try CustomIconLibrary.delete(id: definition.id, context: modelContext) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The icon and its rule are removed. Your music, tags and plays are not changed.")
        }
        .alert("Couldn’t save your icons", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var playlists: ApplePlaylistStore { .shared }

    private var playlistNames: [String] { store.definitions.flatMap(Self.playlistNames) }

    static func playlistNames(of definition: CustomIconDefinition) -> [String] {
        (definition.rule?.groups ?? []).flatMap { $0 }.compactMap { condition in
            if condition.field.id == "inPlaylist", case .text(let name)? = condition.field.parameters[QueryFieldRegistry.playlistParameterID], !name.isEmpty { name } else { nil }
        }
    }

    private var playlistFooter: some View {
        HStack(spacing: 8) {
            Button("Read Playlists Again", systemImage: "arrow.clockwise") { Task { await playlists.read(playlistNames) } }
                .disabled(playlists.isReading)
            if playlists.isReading { ProgressView().controlSize(.small) }
            Group {
                if let problem = playlists.problem {
                    Text(problem)
                } else if let readAt = playlists.file.readAt {
                    Text("Last read from Music \(readAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .font(AppTypography.metadata).foregroundStyle(.secondary)
        }
    }

    private func playlistWarning(_ definition: CustomIconDefinition) -> String? {
        for name in Self.playlistNames(of: definition) {
            switch playlists.status(of: name) {
            case .read: continue
            case .missing: return "Music has no playlist named “\(name)”."
            case .unread: return "“\(name)” hasn’t been read from Music yet. Open Music, then choose Read Playlists Again."
            }
        }
        return nil
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.definitions.enumerated()), id: \.element.id) { index, definition in
                if index > 0 { Divider() }
                row(definition, at: index)
                    .draggable(definition.id.uuidString)
                    .dropDestination(for: String.self) { dropped, _ in
                        guard let id = dropped.first.flatMap(UUID.init(uuidString:)) else { return false }
                        move(id, to: index)
                        return true
                    }
            }
        }
        .padding(.horizontal, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
    }

    private func row(_ definition: CustomIconDefinition, at index: Int) -> some View {
        HStack(spacing: 12) {
            Toggle("Show \(definition.name)", isOn: enabled(definition))
                .toggleStyle(.checkbox).labelsHidden()
                .help(definition.isEnabled ? "Hide this icon, keeping its rule." : "Show this icon.")
            CustomIconImage(symbol: definition.symbol, colorHex: definition.colorHex)
                .font(.title3)
                .frame(width: 28)
                .help(definition.name)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(definition.name).font(AppTypography.contentTitle).lineLimit(1)
                Text(ruleText(definition)).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(2)
                if let warning = playlistWarning(definition) {
                    Label(warning, systemImage: "exclamationmark.triangle").font(AppTypography.metadata).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(definition.isEnabled ? 1 : 0.5)
            Spacer(minLength: 8)
            Text(countText(definition))
                .font(AppTypography.metadata.monospacedDigit()).foregroundStyle(.secondary)
            Button("Move Up", systemImage: "arrow.up") { move(definition.id, to: index - 1) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(index == 0)
            Button("Move Down", systemImage: "arrow.down") { move(definition.id, to: index + 1) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(index == store.definitions.count - 1)
            Button("Edit…") { editing = definition }.disabled(definition.rule == nil)
            Menu {
                Button("Open in Query") { open(definition) }.disabled(definition.rule == nil)
                Button("Duplicate") { duplicate(definition) }.disabled(definition.rule == nil)
                Divider()
                Button("Delete…", role: .destructive) { deleting = definition }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More for \(definition.name)")
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func ruleText(_ definition: CustomIconDefinition) -> String {
        guard let rule = definition.rule, !store.broken.contains(definition.id) else {
            return "This rule was made by a newer version of Scroblytics and can’t be used here."
        }
        let conditions = rule.groups.map { group in
            group.map { AskChips.describe($0, target: rule.target, registry: .standard) }.joined(separator: " and ")
        }.joined(separator: ", or ")
        return rule.target == .track ? conditions : "\(rule.target.iconNoun(2).capitalized) · \(conditions)"
    }

    private func countText(_ definition: CustomIconDefinition) -> String {
        guard definition.isEnabled else { return "Off" }
        guard let matches = store.marks.matches[definition.id] else { return "…" }
        let target = definition.rule?.target ?? .track
        return "\(matches.count.formatted()) \(target.iconNoun(matches.count))"
    }

    // MARK: - Changes

    private func newIcon() -> CustomIconDefinition {
        // The next colour round, so new icons don't all look alike.
        CustomIconDefinition(
            name: "", symbol: CustomIconSymbols.offered[0], colorHex: CustomIconSymbols.colors[store.definitions.count % CustomIconSymbols.colors.count],
            rule: CustomIconDefinition.rule(target: .track, groups: [])
        )
    }

    private func enabled(_ definition: CustomIconDefinition) -> Binding<Bool> {
        Binding(
            get: { definition.isEnabled },
            set: { on in
                var changed = definition
                changed.isEnabled = on
                change { try CustomIconLibrary.save(changed, context: modelContext) }
            }
        )
    }

    private func move(_ id: UUID, to index: Int) {
        var ids = store.definitions.map(\.id)
        guard let from = ids.firstIndex(of: id), ids.indices.contains(index), from != index else { return }
        ids.remove(at: from)
        ids.insert(id, at: index)
        change { try CustomIconLibrary.reorder(ids, context: modelContext) }
    }

    private func duplicate(_ definition: CustomIconDefinition) {
        var copy = definition
        copy.id = UUID()
        copy.name = "\(definition.name) copy"
        change { try CustomIconLibrary.save(copy, context: modelContext) }
    }

    private func change(_ work: () throws -> Void) {
        do { try work() } catch { errorMessage = error.localizedDescription }
    }

    private func open(_ definition: CustomIconDefinition) {
        guard var spec = definition.rule else { return }
        spec.sorts = [QuerySort(key: .field(QueryFieldRef("plays")), direction: .descending)]
        openQuery(spec, "\(spec.target.iconNoun(2).capitalized) marked “\(definition.name)”", definition.name)
    }
}

// MARK: - Editor

struct CustomIconEditor: View {
    let modelContainer: ModelContainer
    let isNew: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(PopularityStore.self) private var popularity: PopularityStore?
    @State private var draft: CustomIconDefinition
    @State private var target: QueryTarget
    @State private var groups: [[QueryCondition]]
    /// The conditions as last written, and for what, so changing "Applies to" and back loses nothing.
    @State private var written: (target: QueryTarget, groups: [[QueryCondition]])?
    @State private var leftOut = 0
    @State private var symbolSearch: String
    @State private var symbolResults: [String] = []
    @State private var suggestedSymbols: [String] = []
    @State private var catalog = SymbolCatalog()
    @FocusState private var isSearchingSymbols: Bool
    @State private var vocabulary: [QueryTagSuggestion] = []
    @State private var preview: CustomIconEngine.Preview?
    @State private var previewProblem: String?
    @State private var isChecking = false
    @State private var errorMessage: String?
    /// Counts re-reads of Apple Music playlists, so the match count follows.
    @State private var playlistReads = 0

    init(modelContainer: ModelContainer, definition: CustomIconDefinition, isNew: Bool, symbolSearch: String = "") {
        self.modelContainer = modelContainer
        self.isNew = isNew
        _draft = State(initialValue: definition)
        _target = State(initialValue: definition.rule?.target ?? .track)
        _groups = State(initialValue: definition.rule?.groups ?? [])
        _symbolSearch = State(initialValue: symbolSearch)
    }

    private var rule: QuerySpec { CustomIconDefinition.rule(target: target, groups: groups) }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && !rule.groups.isEmpty && previewProblem == nil
    }

    private var usesCommunityTags: Bool { groups.flatMap { $0 }.contains { $0.field.id == "tags" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(isNew ? "New Icon" : "Edit Icon").font(.title2.bold())
                    TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
                    symbolPicker
                    colorPicker
                    targetPicker
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Show it when").font(AppTypography.sectionTitle)
                        QueryConditionsEditor(
                            groups: $groups, registry: CustomIconEngine.registry, target: target, tagVocabulary: vocabulary,
                            emptyText: "Add a condition. An icon without one marks nothing.", startsExpanded: true
                        )
                        .id(target)
                        if leftOut > 0 {
                            Text("\(leftOut == 1 ? "1 condition doesn’t" : "\(leftOut) conditions don’t") apply to \(target.iconNoun(2)) and \(leftOut == 1 ? "was" : "were") left out.")
                                .font(AppTypography.metadata).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if usesCommunityTags {
                            Label(communityTagsWarning, systemImage: "exclamationmark.triangle")
                                .font(AppTypography.metadata).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    matchSummary
                }
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                // Return picks the first symbol found while the search is being typed in, rather than saving.
                Button("Save", action: save).keyboardShortcut(isSearchingSymbols ? nil : .defaultAction).disabled(!canSave)
            }
            .padding(14)
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 520, idealHeight: 640)
        .task {
            let container = modelContainer
            let snapshot = await QuerySnapshotReader.load(.tags, container: container)
            vocabulary = snapshot.entityTags.vocabulary.map { QueryTagSuggestion(tag: $0.tag, items: $0.items) }
        }
        .task(id: CheckKey(target: target, groups: groups, playlistReads: playlistReads)) { await check() }
        .task {
            catalog = await offMain { SymbolCatalog.system }
            symbolResults = found(symbolSearch)
            suggestedSymbols = suggestions(for: draft.name)
        }
        .onChange(of: symbolSearch) { _, text in symbolResults = found(text) }
        .onChange(of: draft.name) { _, name in suggestedSymbols = suggestions(for: name) }
        .onReceive(NotificationCenter.default.publisher(for: .applePlaylistsDidChange)) { _ in playlistReads += 1 }
        .alert("Couldn’t save the icon", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var targetPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Applies to").font(AppTypography.sectionTitle)
            Picker("Applies to", selection: Binding(get: { target }, set: { apply(to: $0) })) {
                Text("Songs").tag(QueryTarget.track)
                Text("Albums").tag(QueryTarget.album)
                Text("Artists").tag(QueryTarget.artist)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            if target != .track {
                Text(target == .album ? "Shows beside the album’s name, not beside its songs." : "Shows beside the artist’s name, not beside their albums or songs.")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
            }
        }
    }

    private func apply(to new: QueryTarget) {
        guard new != target else { return }
        // Conditions untouched since the last change carry over from what was written, not from what survived that change.
        if written.map({ CustomIconEngine.conditions($0.groups, for: target).groups != groups }) ?? true { written = (target, groups) }
        let carried = CustomIconEngine.conditions(written?.groups ?? groups, for: new)
        target = new
        groups = carried.groups
        leftOut = carried.leftOut
        preview = nil
    }

    private var communityTagsWarning: String {
        let borrowed = switch target {
        case .artist: "which"
        case .album: "An album without its own borrows its artist’s, which"
        case .track, .scrobble, .session: "A song without its own borrows its artist’s, which"
        }
        let lead = target == .artist ? "“Tags” includes community tags, " : "“Tags” includes community tags. "
        return lead + "\(borrowed) can mark far more \(target.iconNoun(2)) than you expect. “My tags” uses only yours."
    }

    private struct CheckKey: Equatable {
        let target: QueryTarget
        let groups: [[QueryCondition]]
        let playlistReads: Int
    }

    private var symbolPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Symbol").font(AppTypography.sectionTitle)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search symbols, such as run or sleep", text: $symbolSearch)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($isSearchingSymbols)
                    .onSubmit { if let first = symbolResults.first { draft.symbol = first } }
                if !symbolSearch.isEmpty {
                    Button("Clear Search", systemImage: "xmark.circle.fill") { symbolSearch = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            let typed = symbolSearch.trimmingCharacters(in: .whitespaces)
            if typed.isEmpty {
                if !suggestedSymbols.isEmpty {
                    Text("For this name").font(AppTypography.metadata).foregroundStyle(.secondary)
                    symbolGrid(suggestedSymbols)
                    Text("Common").font(AppTypography.metadata).foregroundStyle(.secondary)
                }
                symbolGrid(CustomIconSymbols.offered)
            } else {
                if symbolResults.isEmpty {
                    Text("No symbol found. Try another word.").font(AppTypography.metadata).foregroundStyle(.secondary)
                } else if symbolResults.count <= 45 {
                    // A few rows are shown in full; more scroll, so the rest of the form stays in view.
                    symbolGrid(symbolResults)
                } else {
                    ScrollView { symbolGrid(symbolResults) }
                        .frame(height: 140)
                }
            }
            HStack(spacing: 6) {
                CustomIconImage(symbol: draft.symbol, colorHex: draft.colorHex)
                Text(draft.symbol).font(AppTypography.metadata).foregroundStyle(.secondary).textSelection(.enabled)
            }
            ForEach(notes(for: draft.symbol), id: \.self) { note in
                Label(note, systemImage: "info.circle")
                    .font(AppTypography.metadata).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func symbolGrid(_ symbols: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 4)], spacing: 4) {
            ForEach(symbols, id: \.self) { symbol in
                Button { draft.symbol = symbol } label: {
                    CustomIconImage(symbol: symbol, colorHex: draft.colorHex)
                        .font(.title3)
                        .frame(width: 32, height: 28)
                        .background(draft.symbol == symbol ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).stroke(draft.symbol == symbol ? Color.accentColor : .clear) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(([symbol] + notes(for: symbol)).joined(separator: "\n"))
                .accessibilityLabel(symbol)
                .accessibilityAddTraits(draft.symbol == symbol ? .isSelected : [])
            }
        }
    }

    /// What to know before choosing a symbol: that the app uses it itself, or what Apple limits it to.
    private func notes(for symbol: String) -> [String] {
        [CustomIconSymbols.appUse(of: symbol), catalog.note(for: symbol).map { "Apple: \($0)" }].compactMap { $0 }
    }

    /// What the search finds. An exact symbol name comes first, and still works if the list of symbols couldn't be read.
    private func found(_ text: String) -> [String] {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return [] }
        var names = catalog.search(typed)
        if CustomIconSymbols.problem(with: typed, exists: CustomIconImage.exists) == nil {
            names.removeAll { $0 == typed }
            names.insert(typed, at: 0)
        }
        return names.filter(CustomIconImage.exists)
    }

    private func suggestions(for name: String) -> [String] {
        catalog.suggestions(for: name).filter(CustomIconImage.exists)
    }

    private var colorPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Colour").font(AppTypography.sectionTitle)
            HStack(spacing: 8) {
                ForEach(CustomIconSymbols.colors, id: \.self) { hex in
                    Button { draft.colorHex = hex } label: {
                        Circle().fill(ShareColor(hex: hex)?.color ?? .gray)
                            .frame(width: 20, height: 20)
                            .overlay { Circle().stroke(Color.primary, lineWidth: draft.colorHex == hex ? 2 : 0).padding(-2) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour \(hex)")
                    .accessibilityAddTraits(draft.colorHex == hex ? .isSelected : [])
                }
                ColorPicker("Custom colour", selection: customColor, supportsOpacity: false).labelsHidden()
                Spacer(minLength: 8)
                sample(.light, background: .white)
                sample(.dark, background: Color(white: 0.13))
            }
        }
    }

    private func sample(_ scheme: ColorScheme, background: Color) -> some View {
        HStack(spacing: 5) {
            Text(target.iconNoun().capitalized).font(AppTypography.contentTitle)
            CustomIconImage(symbol: draft.symbol, colorHex: draft.colorHex).font(AppTypography.metadata)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(background, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).stroke(.separator) }
        .environment(\.colorScheme, scheme)
        .accessibilityHidden(true)
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { ShareColor(hex: draft.colorHex)?.color ?? .gray },
            set: { if let hex = ShareColor($0)?.hex { draft.colorHex = hex } }
        )
    }

    @ViewBuilder private var matchSummary: some View {
        HStack(spacing: 8) {
            if isChecking { ProgressView().controlSize(.small) }
            Text(matchText).font(AppTypography.metadata).foregroundStyle(previewProblem == nil ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var matchText: String {
        if let previewProblem { return previewProblem }
        if rule.groups.isEmpty { return "No \(target.iconNoun(2)) match yet." }
        guard let preview else { return "Checking your \(target.iconNoun(2))…" }
        var text: String
        if preview.count == 0 {
            text = "No \(target.iconNoun(2)) match."
        } else {
            text = preview.count == 1 ? "1 \(target.iconNoun()) matches: " : "\(preview.count.formatted()) \(target.iconNoun(2)) match, including "
            text += preview.examples.joined(separator: ", ")
        }
        if let pending = preview.pending { text += " · \(pending)" }
        return text
    }

    /// Counts what the rule marks, a moment after it stops changing.
    private func check() async {
        previewProblem = nil
        let rule = rule
        guard !rule.groups.isEmpty else { preview = nil; return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let result = try await CustomIconEngine.preview(rule, container: modelContainer, popularity: popularity?.snapshot ?? .empty)
            guard !Task.isCancelled else { return }
            preview = result
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            previewProblem = error.localizedDescription
        }
    }

    private func save() {
        var saved = draft
        saved.rule = rule
        do {
            try CustomIconLibrary.save(saved, context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
