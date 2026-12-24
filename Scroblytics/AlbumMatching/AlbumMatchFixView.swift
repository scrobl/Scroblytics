import SwiftUI
import SwiftData

enum PastedTracklistParser {
    /// `keeping`: titles on the album's current tracklist. A line that still reads exactly like one of them is left alone, so
    /// reopening that list never trims a title that itself starts with a number or ends like a duration.
    static func parse(_ text: String, keeping: Set<String> = []) -> [String] {
        text
            .components(separatedBy: .newlines)
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return keeping.contains(trimmed) ? trimmed : parseLine(line)
            }
            .filter { !$0.isEmpty }
    }

    /// Parses a pasted tracklist line. Track numbers
    /// and trailing durations are presentation metadata, not part of a title.
    private static func parseLine(_ raw: String) -> String {
        var line = raw
        if let range = line.range(
            of: #"[\s(–-]*\(?\d{1,2}:\d{2}(?::\d{2})?\)?\s*$"#,
            options: .regularExpression
        ) {
            line.removeSubrange(range)
        }
        if let range = line.range(
            of: #"^\s*(?:\(?\d{1,2}(?!\d|[,/:]\d)\)?[.):-]?|track\s+\d+:?)\s*[-–]?\s*"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            line.removeSubrange(range)
        }
        return line.trimmingCharacters(in: .whitespaces)
    }
}

/// "Fix album match…" — reached via right-click on the album art (always
/// available, not gated on match status), with one point that matters a lot in
/// practice: **tapping a candidate only stages it** (a highlight + checkmark)
/// and previewing its tracklist is a fully separate tap target (the chevron)
/// — neither one writes anything. Only the single footer "Save" button
/// commits the currently-staged selection. This two-step shape is
/// deliberate, not incidental: it's what lets someone expand a candidate to
/// check its tracklist without risking applying the wrong one by accident.
struct AlbumMatchFixView: View {
    let group: AlbumGroup
    /// The exact album name the sheet was opened from (a page's or a row's own name), for "Count this edition on its
    /// own". Defaults to the group's display name.
    var openedFrom: String? = nil
    let modelContext: ModelContext
    let client: LastfmAPIClient?
    let onResolved: () -> Void

    @Environment(\.dismiss) private var dismiss

    private enum LoadState<T> {
        case idle, loading, loaded(T), failed(String)
    }

    /// One Last.fm candidate, fully resolved (tracklist fetched, coverage
    /// computed) BEFORE display. `isAutoMatch` marks the
    /// group's own current identity (always present, even with no tracklist);
    /// `isBestFit` marks the single best-coverage candidate whose tracklist is
    /// at least as long as what the user has actually played.
    private struct LastfmCandidate: Identifiable {
        let id = UUID()
        let queryArtist: String
        let queryAlbum: String
        let isAutoMatch: Bool
        var canonicalArtist: String
        var canonicalAlbum: String
        var tracks: [String]
        /// nil = no catalog tracklist found at all ("Tracklist unavailable");
        /// only ever nil for the auto-match candidate — every other candidate
        /// with no tracklist is dropped entirely before display.
        var trackCount: Int?
        var matchedCount: Int
        var coverage: Double
        var isBestFit = false
    }

    /// What's currently highlighted/checked, staged for the next Save — never
    /// applied until Save is pressed. `nil` means nothing staged yet.
    private enum Selection: Equatable {
        case canonical(candidateID: UUID)
        case appleMusicEdition(index: Int)
        case manualPaste
        case observed
        case resetToAutomatic
    }

    @State private var selection: Selection?
    @State private var hasExistingResolution = false
    /// Staged like everything else here: only Save applies it.
    @State private var countOnItsOwn = false
    @State private var editionStateLoaded = false

    @State private var lastfmAlternates: LoadState<[LastfmCandidate]> = .idle
    @State private var expandedLastfmID: UUID?

    @State private var appleMusicEditions: LoadState<[AppleMusicMatcher.Edition]> = .idle
    @State private var expandedAppleMusicIndex: Int?

    @State private var manualText = ""
    @State private var manualTracks: [String] = []
    /// The person's own tracklist already saved for the album being decided (pasted, or taken from the Music library). Empty when
    /// the album uses another kind of match.
    @State private var savedTracks: [String] = []
    /// The tracklist the album has now, whether the person's own or Last.fm's: what the editor opens with, so a line can be
    /// corrected instead of pasting the whole list.
    @State private var currentTracks: [String] = []
    @State private var showingPasteDialog = false
    @State private var expandedManual = false
    @State private var expandedObserved = false

    @State private var errorMessage: String?
    @State private var isSaving = false

    /// Caps how many identities (auto-match + search hits) get their
    /// tracklist enriched; the rest are never fetched or shown.
    private static let candidateMax = 8
    /// The album search limit — wider than the unrelated
    /// automatic-classifier path might otherwise imply.
    private static let searchLimit = 12

    private var observedTitles: [String] { AlbumTurnoverEngine.distinctObserved(effectiveGroup).titles }

    /// "15 tracks · you've played 2 of them", like the Last.fm candidates, so a pasted list shows its matches.
    private var pastedSubtitle: String {
        let count = "\(manualTracks.count) track\(manualTracks.count == 1 ? "" : "s")"
        let observedNorm = Set(observedTitles.map(TextNormalization.normalizeTrackTitleFolded))
        let matched = manualTracks.filter { observedNorm.contains(TextNormalization.normalizeTrackTitleFolded($0)) }.count
        return (isSavedListInUse ? "In use now · " : "") + count + " · you've played \(matched) of them"
    }

    private var isSavedListInUse: Bool { !savedTracks.isEmpty && manualTracks == savedTracks }

    /// Puts the album's current tracklist in the editor, unless the person has already typed or pasted something else here.
    private func loadCurrentTracklist() {
        let untouched = manualTracks == savedTracks && manualText == currentTracks.joined(separator: "\n")
        currentTracks = AlbumTurnoverEngine.savedTracklist(context: modelContext, group: effectiveGroup)
        if case .manual(let tracks)? = AlbumTurnoverEngine.storedResolution(context: modelContext, group: effectiveGroup) {
            savedTracks = tracks
        } else {
            savedTracks = []
        }
        guard untouched else { return }
        manualTracks = savedTracks
        manualText = currentTracks.joined(separator: "\n")
    }

    // MARK: - Counting an edition on its own

    private var openedName: String { openedFrom ?? group.displayName }
    private var isSeparateNow: Bool { group.editionKey != nil }

    /// Offered when the album has more than one edition name (so there is something to set apart), or when this
    /// edition is already counted on its own (so it can be merged back).
    private var canChooseEdition: Bool {
        if isSeparateNow { return true }
        return Set(group.variants.map { TextNormalization.editionIdentityKey(artist: group.artist, album: $0) }).count > 1
    }

    /// The group this sheet decides for: the whole album, or — with the choice staged — just the opened edition.
    private var effectiveGroup: AlbumGroup {
        guard !isSeparateNow, countOnItsOwn else { return group }
        let key = TextNormalization.editionIdentityKey(artist: group.artist, album: openedName)
        let variants = group.variants.filter { TextNormalization.editionIdentityKey(artist: group.artist, album: $0) == key }
        guard !variants.isEmpty else { return group }
        let name = variants.contains(openedName) ? openedName : variants[0]
        return AlbumGroup(
            artist: group.artist, displayName: name, normalizedName: TextNormalization.normalizeAlbumName(name), variants: variants,
            scrobbles: group.scrobbles.filter { variants.contains($0.albumName) }, editionKey: key
        )
    }

    /// With an edition set apart and then un-ticked, the rest of the album's plays aren't known to this sheet, so the
    /// match choices wait until it has been merged back.
    private var showsMatchChoices: Bool { !(isSeparateNow && !countOnItsOwn) }
    private var editionChoiceChanged: Bool { canChooseEdition && countOnItsOwn != isSeparateNow }

    private var editionNote: String {
        if isSeparateNow && !countOnItsOwn {
            return "Save to merge this edition back into its album. Its own match choice is dropped; choose the album's match again afterwards if you need to."
        }
        if countOnItsOwn {
            return isSeparateNow
                ? "“\(group.displayName)” is counted as its own album, with its own plays, Last.fm tracklist and turnover."
                : "“\(openedName)” will be counted as its own album, with its own plays, Last.fm tracklist and turnover. Last.fm’s album of that title is selected below when it has one; press Save to apply."
        }
        return "Use this when an edition has extra discs or different tracks, like an anniversary edition. Its plays and turnover are then counted separately from the other editions of this album."
    }

    @ViewBuilder
    private var editionSection: some View {
        Section("Edition") {
            Toggle("Count this edition on its own", isOn: $countOnItsOwn)
            Text(editionNote).font(AppTypography.supporting).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("\(effectiveGroup.artist) — \(effectiveGroup.displayName)").font(AppTypography.sectionTitle)
                    Text("Pick the edition whose tracklist best matches what you've played — a green check marks tracks you've scrobbled. Tap a row to select it, tap the chevron to preview its tracklist first — nothing is applied until you press Save.")
                        .font(AppTypography.supporting).foregroundStyle(.secondary)
                }

                if canChooseEdition { editionSection }

                if showsMatchChoices {
                Section("Last.fm alternates") {
                    lastfmSection
                }

                Section("Match from Apple Music library") {
                    appleMusicSection
                }

                Section("Manual tracklist") {
                    Button {
                        showingPasteDialog = true
                    } label: {
                        Label("Paste/Edit Tracklist…", systemImage: "clipboard")
                    }

                    if !manualTracks.isEmpty {
                        selectableRow(
                            icon: "music.note.list",
                            title: "Your tracklist",
                            subtitle: pastedSubtitle,
                            isSelected: selection == .manualPaste,
                            isEnabled: true,
                            expanded: expandedManual,
                            onToggleExpand: { expandedManual.toggle() }
                        ) {
                            selection = .manualPaste
                        }
                        if expandedManual {
                            let observedNorm = Set(observedTitles.map(TextNormalization.normalizeTrackTitleFolded))
                            trackList(manualTracks.map { ($0, observedNorm.contains(TextNormalization.normalizeTrackTitleFolded($0))) }, numbered: true)
                        }
                    }
                }

                Section {
                    selectableRow(
                        icon: "music.note.list", title: "Just use the tracks I've played",
                        subtitle: "\(observedTitles.count) track\(observedTitles.count == 1 ? "" : "s") played · ignores the full catalog tracklist",
                        isSelected: selection == .observed, isEnabled: true,
                        expanded: expandedObserved, onToggleExpand: observedTitles.isEmpty ? nil : { expandedObserved.toggle() }
                    ) { selection = .observed }
                    if expandedObserved {
                        trackList(observedTitles.map { ($0, true) })
                    }

                    if hasExistingResolution {
                        selectableRow(
                            icon: nil, title: "Reset to automatic matching", subtitle: nil,
                            isSelected: selection == .resetToAutomatic, isEnabled: true
                        ) { selection = .resetToAutomatic }
                    }
                }
                }

                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button(isSaving ? "Saving…" : "Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled((selection == nil && !editionChoiceChanged) || isSaving)
            }
            .padding()
        }
        .frame(minWidth: 560, minHeight: 520, maxHeight: 680)
        .onAppear {
            if !editionStateLoaded { countOnItsOwn = isSeparateNow; editionStateLoaded = true }
        }
        .task(id: countOnItsOwn) {
            // The choices belong to whichever album is being decided (the whole album, or the edition on its own),
            // so a staged change of it starts them again.
            selection = nil
            expandedLastfmID = nil
            lastfmAlternates = .idle
            hasExistingResolution = AlbumTurnoverEngine.storedResolution(context: modelContext, group: effectiveGroup) != nil
            loadCurrentTracklist()
            guard showsMatchChoices else { return }
            await loadLastfmAlternates()
            // The search may just have fetched the album's own tracklist for the first time.
            if !Task.isCancelled { loadCurrentTracklist() }
            // Setting an edition apart exists to use Last.fm's own album of that title, so it starts selected.
            if countOnItsOwn, !isSeparateNow, selection == nil, case .loaded(let candidates) = lastfmAlternates,
               let auto = candidates.first(where: { $0.isAutoMatch && $0.trackCount != nil }) {
                selection = .canonical(candidateID: auto.id)
            }
        }
        .sheet(isPresented: $showingPasteDialog) {
            PastedTracklistDialog(initialText: manualText, currentTitles: Set(currentTracks), playedTitles: Set(observedTitles.map(TextNormalization.normalizeTrackTitleFolded))) { acceptedText, acceptedTracks in
                manualText = acceptedText
                manualTracks = acceptedTracks
                selection = .manualPaste
                expandedManual = true
            }
        }
    }

    // MARK: - Shared row UI

    @ViewBuilder
    private func selectableRow(
        icon: String?, title: String, subtitle: String?, isSelected: Bool, isEnabled: Bool,
        expanded: Bool = false, onToggleExpand: (() -> Void)? = nil, onSelect: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                HStack(spacing: 8) {
                    if let icon {
                        Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                        if let subtitle {
                            Text(subtitle).font(AppTypography.supporting).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)

            Image(systemName: "checkmark").foregroundStyle(isSelected ? Color.accentColor : .clear)

            if let onToggleExpand {
                Button(action: onToggleExpand) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
    }

    /// A catalog/library
    /// tracklist is numbered in album order (`numbered: true`); the "tracks
    /// I've played" list isn't a tracklist at all, just titles, so it stays
    /// unnumbered (`number` is only ever passed for
    /// `CandidateCard`/`EditionCard`, never for the observed-tracks row).
    private func trackList(_ tracks: [(String, Bool)], numbered: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(tracks.enumerated()), id: \.offset) { index, entry in
                HStack(spacing: 6) {
                    if numbered {
                        Text("\(index + 1)")
                            .font(AppTypography.supportingDense).foregroundStyle(.tertiary)
                            .frame(width: 18, alignment: .trailing)
                    }
                    Image(systemName: entry.1 ? "checkmark.circle.fill" : "circle")
                        .font(AppTypography.supportingDense).foregroundStyle(entry.1 ? Color.green : .secondary)
                    Text(entry.0).font(AppTypography.supporting).foregroundStyle(entry.1 ? .primary : .secondary)
                }
            }
        }
        .padding(.leading, 26)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(AppTypography.denseBadge)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }

    // MARK: - Last.fm alternates

    @ViewBuilder
    private var lastfmSection: some View {
        switch lastfmAlternates {
        case .idle, .loading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Searching Last.fm…") }
                .font(AppTypography.supporting).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(AppTypography.supporting).foregroundStyle(.red)
        case .loaded(let candidates):
            if candidates.isEmpty {
                Text("No alternate candidates found.").font(AppTypography.supporting).foregroundStyle(.secondary)
            } else {
                ForEach(candidates) { candidate in
                    lastfmCandidateRow(candidate)
                    if expandedLastfmID == candidate.id, candidate.trackCount != nil {
                        let observedNorm = Set(observedTitles.map(TextNormalization.normalizeTrackTitleFolded))
                        trackList(candidate.tracks.map { ($0, observedNorm.contains(TextNormalization.normalizeTrackTitleFolded($0))) }, numbered: true)
                    }
                }
            }
        }
    }

    private func lastfmCandidateRow(_ candidate: LastfmCandidate) -> some View {
        let isSelected = selection == .canonical(candidateID: candidate.id)
        return HStack(spacing: 8) {
            Button {
                selection = .canonical(candidateID: candidate.id)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "opticaldisc").foregroundStyle(.secondary).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(candidate.queryAlbum)
                            if candidate.isAutoMatch { badge("Auto match", color: .secondary) }
                            if candidate.isBestFit { badge("Best fit", color: .green) }
                        }
                        Text(candidate.queryArtist).font(AppTypography.supporting).foregroundStyle(.secondary)
                        Text(statsLine(candidate)).font(AppTypography.supportingDense).foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Image(systemName: "checkmark").foregroundStyle(isSelected ? Color.accentColor : .clear)

            if candidate.trackCount != nil {
                Button {
                    expandedLastfmID = expandedLastfmID == candidate.id ? nil : candidate.id
                } label: {
                    Image(systemName: expandedLastfmID == candidate.id ? "chevron.down" : "chevron.right")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
    }

    private func statsLine(_ candidate: LastfmCandidate) -> String {
        guard let trackCount = candidate.trackCount else { return "Tracklist unavailable" }
        let pct = Int((candidate.coverage * 100).rounded())
        return "\(trackCount) track\(trackCount == 1 ? "" : "s") · you've played \(candidate.matchedCount) of them (\(pct)%)"
    }

    /// Gathers identities (auto-match first, then up to `searchLimit` search
    /// hits, deduped case-insensitively by artist+album), cap to
    /// `candidateMax`, fetch each candidate's tracklist SEQUENTIALLY (not in
    /// parallel — each live fetch already carries
    /// `getCachedTracklist`'s own 120ms politeness delay), drop any
    /// non-auto-match candidate with no tracklist, compute per-candidate
    /// coverage, mark the single best-fit candidate, then sort auto-match
    /// first / coverage desc / matchedCount desc.
    private func loadLastfmAlternates() async {
        if ConnectivityGate.isOffline {
            lastfmAlternates = .failed("Offline mode is on. Go online to see Last.fm candidates (Apple Music and pasted tracklists still work).")
            return
        }
        guard let client else {
            lastfmAlternates = .failed("Log in to Last.fm (Settings > Sync) to see alternate candidates.")
            return
        }
        lastfmAlternates = .loading

        let deciding = effectiveGroup
        // An edition on its own is its own Last.fm album, so it searches by its exact title.
        let strippedAlbum = deciding.editionKey == nil ? TextNormalization.stripEditionSuffix(deciding.displayName) : deciding.displayName
        var seenKeys = Set<String>()
        var identities: [(artist: String, album: String, isAutoMatch: Bool)] = []

        func addIdentity(_ artist: String, _ album: String, isAutoMatch: Bool) {
            let key = "\(artist.lowercased())\u{0}\(album.lowercased())"
            guard !seenKeys.contains(key) else { return }
            seenKeys.insert(key)
            identities.append((artist, album, isAutoMatch))
        }

        addIdentity(deciding.artist, strippedAlbum, isAutoMatch: true)
        let searchResults = await client.searchAlbums(album: strippedAlbum, limit: Self.searchLimit)
        for r in searchResults {
            addIdentity(r.artist, r.album, isAutoMatch: false)
        }

        let observed = AlbumTurnoverEngine.distinctObserved(deciding)
        let observedNorm = Set(observed.titles.map(TextNormalization.normalizeTrackTitleFolded).filter { !$0.isEmpty })

        var candidates: [LastfmCandidate] = []
        for identity in identities.prefix(Self.candidateMax) {
            let lookup = try? await AlbumTurnoverEngine.getCachedTracklist(context: modelContext, client: client, artist: identity.artist, album: identity.album)
            switch lookup {
            case .found(let tracklist):
                var seenTitleNorm = Set<String>()
                var tracks: [String] = []
                for t in tracklist.tracks {
                    let norm = TextNormalization.normalizeTrackTitleFolded(t)
                    guard !norm.isEmpty, !seenTitleNorm.contains(norm) else { continue }
                    seenTitleNorm.insert(norm)
                    tracks.append(t)
                }
                let matched = tracks.filter { observedNorm.contains(TextNormalization.normalizeTrackTitleFolded($0)) }.count
                let coverage = tracks.isEmpty ? 0 : Double(matched) / Double(tracks.count)
                candidates.append(LastfmCandidate(
                    queryArtist: identity.artist, queryAlbum: identity.album, isAutoMatch: identity.isAutoMatch,
                    canonicalArtist: tracklist.artist, canonicalAlbum: tracklist.album,
                    tracks: tracks, trackCount: tracks.count, matchedCount: matched, coverage: coverage
                ))
            case .noMatch, .none:
                if identity.isAutoMatch {
                    candidates.append(LastfmCandidate(
                        queryArtist: identity.artist, queryAlbum: identity.album, isAutoMatch: true,
                        canonicalArtist: identity.artist, canonicalAlbum: identity.album,
                        tracks: [], trackCount: nil, matchedCount: 0, coverage: 0
                    ))
                }
                // Non-auto-match candidates with no catalog tracklist carry no
                // signal and are dropped entirely.
            }
        }

        var bestIndex: Int?
        var bestCoverage = -1.0
        for (i, c) in candidates.enumerated() where c.trackCount != nil && c.trackCount! >= observed.count && c.coverage > bestCoverage {
            bestCoverage = c.coverage
            bestIndex = i
        }
        if let bestIndex { candidates[bestIndex].isBestFit = true }

        candidates.sort { a, b in
            if a.isAutoMatch != b.isAutoMatch { return a.isAutoMatch }
            if a.coverage != b.coverage { return a.coverage > b.coverage }
            return a.matchedCount > b.matchedCount
        }

        lastfmAlternates = .loaded(candidates)
    }

    // MARK: - Apple Music

    @ViewBuilder
    private var appleMusicSection: some View {
        switch appleMusicEditions {
        case .idle:
            Button("Search Apple Music Library") { Task { await searchAppleMusic() } }
        case .loading:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Searching Music.app…") }
                .font(AppTypography.supporting).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(AppTypography.supporting).foregroundStyle(.red)
            Button("Try Again") { Task { await searchAppleMusic() } }
        case .loaded(let editions):
            if editions.isEmpty {
                Text("No matching album found in your Apple Music library.").font(AppTypography.supporting).foregroundStyle(.secondary)
            } else {
                ForEach(Array(editions.enumerated()), id: \.offset) { index, edition in
                    selectableRow(
                        icon: "music.note", title: edition.album,
                        subtitle: "\(edition.tracks.count) tracks" + (edition.observedMatches > 0 ? " · \(edition.observedMatches) already played" : ""),
                        isSelected: selection == .appleMusicEdition(index: index), isEnabled: true,
                        expanded: expandedAppleMusicIndex == index, onToggleExpand: { expandedAppleMusicIndex = expandedAppleMusicIndex == index ? nil : index }
                    ) {
                        selection = .appleMusicEdition(index: index)
                    }
                    if expandedAppleMusicIndex == index {
                        trackList(edition.tracks.map { ($0.title, edition.playedTitles.contains(TextNormalization.normalizeTrackTitleFolded($0.title))) }, numbered: true)
                    }
                }
            }
        }
    }

    private func searchAppleMusic() async {
        appleMusicEditions = .loading
        do {
            let deciding = effectiveGroup
            let album = deciding.editionKey == nil ? TextNormalization.stripEditionSuffix(deciding.displayName) : deciding.displayName
            var playedByAlbumName: [String: [String]] = [:]
            for scrobble in deciding.scrobbles {
                playedByAlbumName[AppleMusicMatcher.exactAlbumKey(scrobble.albumName), default: []].append(scrobble.trackName)
            }
            let editions = try await AppleMusicMatcher.findAlbumEditions(
                artist: deciding.artist, album: album, observedTitles: observedTitles, playedByAlbumName: playedByAlbumName
            )
            appleMusicEditions = .loaded(editions)
        } catch {
            appleMusicEditions = .failed(error.localizedDescription)
        }
    }

    // MARK: - Save (the sole commit point)

    private func save() {
        guard selection != nil || editionChoiceChanged else { return }
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do {
                // Counting the edition on its own (or merging it back) comes first: a match chosen in the same sheet
                // belongs to whichever album that leaves.
                var target = group
                if editionChoiceChanged {
                    if countOnItsOwn {
                        let separated = effectiveGroup
                        try AlbumMatchFixEngine.separateEdition(context: modelContext, artist: separated.artist, album: separated.displayName)
                        target = separated
                    } else if let key = group.editionKey {
                        try AlbumMatchFixEngine.rejoinEdition(context: modelContext, key: key)
                    }
                }
                guard let selection else {
                    onResolved()
                    dismiss()
                    return
                }
                switch selection {
                case .canonical(let candidateID):
                    // Reuses the tracklist already fetched while building the
                    // candidate list (including its autocorrected canonical
                    // artist/album strings) — no redundant network call, and
                    // guaranteed to be the exact same cache entry the very
                    // next turnover refresh reads back.
                    guard case .loaded(let candidates) = lastfmAlternates,
                          let candidate = candidates.first(where: { $0.id == candidateID }) else {
                        errorMessage = "That candidate is no longer available — try again."
                        return
                    }
                    try AlbumMatchFixEngine.applyCanonical(context: modelContext, group: target, canonicalArtist: candidate.canonicalArtist, canonicalAlbum: candidate.canonicalAlbum)
                case .appleMusicEdition(let index):
                    guard case .loaded(let editions) = appleMusicEditions, editions.indices.contains(index) else {
                        errorMessage = "That Apple Music result is no longer available — try searching again."
                        return
                    }
                    try AlbumMatchFixEngine.applyManual(context: modelContext, group: target, tracks: editions[index].tracks.map(\.title))
                case .manualPaste:
                    try AlbumMatchFixEngine.applyManual(context: modelContext, group: target, tracks: manualTracks)
                case .observed:
                    try AlbumMatchFixEngine.applyObserved(context: modelContext, group: target)
                case .resetToAutomatic:
                    try AlbumMatchFixEngine.resetToAutomatic(context: modelContext, group: target)
                }
                onResolved()
                dismiss()
            } catch {
                errorMessage = "Couldn't save: \(error.localizedDescription)"
            }
        }
    }
}

private struct PastedTracklistDialog: View {
    /// Titles on the album's current tracklist, kept exactly as they are (see `PastedTracklistParser.parse`).
    var currentTitles: Set<String> = []
    /// Folded titles of the tracks played on this album, to mark them in the preview.
    var playedTitles: Set<String> = []
    let onAccept: (String, [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isEditorFocused: Bool

    init(initialText: String, currentTitles: Set<String> = [], playedTitles: Set<String> = [], onAccept: @escaping (String, [String]) -> Void) {
        self.currentTitles = currentTitles
        self.playedTitles = playedTitles
        self.onAccept = onAccept
        _text = State(initialValue: initialText)
    }

    private var parsedTracks: [String] {
        PastedTracklistParser.parse(text, keeping: currentTitles)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Paste/Edit Tracklist")
                    .font(AppTypography.sectionTitle)
                Text("One track per line. Track numbers and trailing durations are removed automatically.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $text)
                .font(AppTypography.codeInput)
                .focused($isEditorFocused)
                .frame(minHeight: 140)
                .padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(.separator, lineWidth: 1)
                }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Preview")
                        .font(AppTypography.contentTitle)
                    Spacer()
                    Text("\(parsedTracks.count) track\(parsedTracks.count == 1 ? "" : "s") detected · \(parsedTracks.filter { playedTitles.contains(TextNormalization.normalizeTrackTitleFolded($0)) }.count) played")
                        .font(AppTypography.supporting)
                        .foregroundStyle(.secondary)
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if parsedTracks.isEmpty {
                            Text("Paste a tracklist above to preview the cleaned titles.")
                                .font(AppTypography.supporting)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(Array(parsedTracks.enumerated()), id: \.offset) { index, track in
                                HStack(spacing: 10) {
                                    Text("\(index + 1)")
                                        .font(AppTypography.supportingDense)
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 24, alignment: .trailing)
                                    let played = playedTitles.contains(TextNormalization.normalizeTrackTitleFolded(track))
                                    Image(systemName: played ? "checkmark.circle.fill" : "circle")
                                        .font(AppTypography.supportingDense)
                                        .foregroundStyle(played ? Color.green : .secondary)
                                        .help(played ? "You've played this track" : "Not played under this album")
                                    Text(track)
                                        .font(AppTypography.supporting)
                                        .foregroundStyle(played ? .primary : .secondary)
                                        .textSelection(.enabled)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 5)
                                if index < parsedTracks.count - 1 {
                                    Divider()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(minHeight: 150)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Divider()

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                Spacer()
                Button("Use Tracklist") {
                    onAccept(text, parsedTracks)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(parsedTracks.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560, height: 560)
        .onAppear { isEditorFocused = true }
    }
}
