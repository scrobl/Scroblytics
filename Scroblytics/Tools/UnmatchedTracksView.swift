import AppKit
import SwiftData
import SwiftUI

extension UnmatchedTracks {
    /// Everything the tool and the library health check compare, read off the main thread. Never uses the network.
    static func load(container: ModelContainer, plays: [ScrobbleSnapshot]? = nil) async throws -> Result {
        let history: [ScrobbleSnapshot]
        if let plays { history = plays } else {
            history = try await offMain { try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container) }
        }
        let turnover = await offMain { await AlbumTurnoverDataReader(modelContainer: container).loadSnapshot() }
        return await Task.detached(priority: .userInitiated) {
            let groups = AlbumTurnoverEngine.filedGroups(history, separateEditions: turnover.separateEditions)
            return find(groups: groups, turnover: turnover, decisions: AlbumTrackDecisions.current, music: AppleMusicDetailsStorage.load()?.rows)
        }.value
    }
}

/// "Unmatched Tracks": songs played on an album that aren't on its tracklist, with the ways to put the data right. The fixing is done where
/// the data lives (the album's match here, the song's history on Last.fm, its title in Music); "Check Again" then reads the plays back.
struct UnmatchedTracksView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator

    enum Listing: String, Codable, CaseIterable, Identifiable {
        case review, decided
        var id: Self { self }
        var label: String { self == .review ? "To Review" : "Decisions" }
    }

    enum Sort: String, Codable, CaseIterable, Identifiable {
        case mostPlayed, artist, album
        var id: Self { self }
        var label: String {
            switch self {
            case .mostPlayed: "Most played"
            case .artist: "Artist"
            case .album: "Album"
            }
        }
    }

    struct Options: Codable, Equatable {
        var listing = Listing.review
        /// nil lists every song.
        var cause: UnmatchedTracks.Cause?
        var sort = Sort.mostPlayed
    }

    static let toolId = "unmatchedtracks"

    private struct FixContext: Identifiable {
        let id = UUID()
        let group: AlbumGroup
        let openedFrom: String
        let client: LastfmAPIClient?
    }

    @Environment(\.modelContext) private var modelContext
    @State private var options = Options()
    @State private var result = UnmatchedTracks.Result()
    @State private var decisions: [AlbumTrackDecisionSnapshot] = []
    @State private var isLoading = true
    @State private var loadCount = 0
    /// Whether the list has been read once; until then there is nothing to say about it, not even that it is empty.
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    /// What the last check of an album found, by album; shown on its card, or at the top once the album has left the list.
    @State private var notes: [String: String] = [:]
    @State private var notice: String?
    @State private var checking: Set<String> = []
    @State private var fixing: FixContext?

    private var username: String? { LastfmCredentialsStore.load()?.username }

    private var shown: [UnmatchedTracks.Album] {
        let albums = result.albums.compactMap { album -> UnmatchedTracks.Album? in
            guard let cause = options.cause else { return album }
            let tracks = album.tracks.filter { $0.cause == cause }
            return tracks.isEmpty ? nil : UnmatchedTracks.Album(group: album.group, imageURL: album.imageURL, tracks: tracks, sharedWords: album.sharedWords)
        }
        func ordered(_ a: String, _ b: String) -> ComparisonResult { a.localizedStandardCompare(b) }
        return switch options.sort {
        case .mostPlayed: albums.sorted { ($1.mostPlayed, $0.artist, $0.name) < ($0.mostPlayed, $1.artist, $1.name) }
        case .artist: albums.sorted { ordered($0.artist, $1.artist) == .orderedSame ? ordered($0.name, $1.name) == .orderedAscending : ordered($0.artist, $1.artist) == .orderedAscending }
        case .album: albums.sorted { ordered($0.name, $1.name) == .orderedSame ? ordered($0.artist, $1.artist) == .orderedAscending : ordered($0.name, $1.name) == .orderedAscending }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageSettingsHeader("Unmatched Tracks") { ToolControlsFlow { controls } }
                Text("Songs you played on an album that aren’t on its tracklist: a misspelling, another way of writing a number, a bonus track, or an album matched to the wrong tracklist. Fix the album’s match here, or the song’s title on Last.fm or in Apple Music, then choose Check Again.")
                    .font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let errorMessage { Text(errorMessage).font(AppTypography.compactMetadata).foregroundStyle(.red) }
                if let notice { Text(notice).font(AppTypography.compactMetadata).foregroundStyle(.secondary) }
                content
            }
            .padding(16)
        }
        // Over the page rather than in it, so it is seen wherever the list is scrolled to and moves nothing.
        .overlay(alignment: .top) {
            if Self.isUpdating(hasLoaded: hasLoaded, isLoading: isLoading) { UnmatchedUpdatingNote().padding(.top, 8).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.15), value: Self.isUpdating(hasLoaded: hasLoaded, isLoading: isLoading))
        .navigationTitle("Unmatched Tracks")
        .task {
            options = ToolFilterSettingsStore.load(Options.self, toolId: Self.toolId, context: modelContext, default: Options())
            await reload()
        }
        .onChange(of: options) { _, new in ToolFilterSettingsStore.save(new, toolId: Self.toolId, context: modelContext) }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in Task { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .albumTracklistsDidChange)) { _ in Task { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .appleMusicDetailsDidUpdate)) { _ in Task { await reload() } }
        .sheet(item: $fixing) { context in
            AlbumMatchFixView(group: context.group, openedFrom: context.openedFrom, modelContext: modelContext, client: context.client,
                              onResolved: { Task { await reload() } })
        }
    }

    @ViewBuilder
    private var controls: some View {
        Picker("List", selection: $options.listing) {
            ForEach(Listing.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("To Review: songs that aren’t on their album’s tracklist. Decisions: songs you treated as the same song or marked as not on the album.")
        if options.listing == .review {
            Picker("Show", selection: $options.cause) {
                Text("All").tag(UnmatchedTracks.Cause?.none)
                ForEach(UnmatchedTracks.Cause.allCases, id: \.self) { Text($0.label).tag(UnmatchedTracks.Cause?.some($0)) }
            }
            .fixedSize()
            Picker("Sort", selection: $options.sort) {
                ForEach(Sort.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch Self.phase(hasLoaded: hasLoaded, isLoading: isLoading) {
        case .loading: ProgressView("Comparing your songs with their albums’ tracklists…").frame(maxWidth: .infinity, minHeight: 240)
        case .failed: EmptyView()
        case .ready: lists
        }
    }

    enum Phase { case loading, failed, ready }

    /// A later read keeps the list on screen while it runs. A first read that failed shows only its error.
    static func phase(hasLoaded: Bool, isLoading: Bool) -> Phase {
        hasLoaded ? .ready : (isLoading ? .loading : .failed)
    }

    /// The list on screen is being read again, after a fix, a decision or a sync.
    static func isUpdating(hasLoaded: Bool, isLoading: Bool) -> Bool { hasLoaded && isLoading }

    @ViewBuilder
    private var lists: some View {
        if options.listing == .decided {
            decisionList
        } else {
            reviewList
        }
    }

    // MARK: To review

    @ViewBuilder
    private var reviewList: some View {
        let albums = shown
        let songs = albums.reduce(0) { $0 + $1.tracks.count }
        if albums.isEmpty {
            ContentUnavailableView(
                "Nothing to review", systemImage: "checkmark.circle",
                description: Text(result.albums.isEmpty
                    ? (result.judged == 0 ? "No album’s tracklist has been looked up yet." : "Every song you played is on its album’s tracklist.")
                    : "No song matches this filter. \(result.trackCount.formatted()) in all.")
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            Text("\(songs.formatted()) \(songs == 1 ? "song" : "songs") on \(albums.count.formatted()) \(albums.count == 1 ? "album" : "albums")")
                .font(AppTypography.metadata.monospacedDigit()).foregroundStyle(.secondary)
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(albums) { album in
                    UnmatchedAlbumCard(
                        album: album, musicRead: result.musicRead, note: notes[album.id], isChecking: checking.contains(album.id),
                        canCheck: checking.isEmpty && username != nil && !Connectivity.shared.isOffline, hasAccount: username != nil,
                        onFixMatch: { fix(album) }, onCheck: { check(album) },
                        onOpenAlbum: { navigation.goToAlbum(AlbumIdentity(artist: album.artist, name: album.openedFrom)) },
                        onOpenTrack: { navigation.goToTrack(TrackIdentity(artist: $0.artist, name: $0.title)) },
                        onLastfm: openLastfm, onDecide: { track, verdict in decide(album, track, verdict) }
                    )
                }
            }
        }
        if let text = Self.unjudged(result) {
            Text(text).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Which albums couldn't be compared, so an empty or short list isn't mistaken for a full answer.
    static func unjudged(_ result: UnmatchedTracks.Result) -> String? {
        var parts: [String] = []
        if result.withoutTracklist > 0 { parts.append("\(result.withoutTracklist.formatted()) with no tracklist on Last.fm or an uncertain match") }
        if result.waiting > 0 { parts.append("\(result.waiting.formatted()) not looked up yet") }
        guard !parts.isEmpty else { return nil }
        return "Compared \(result.judged.formatted()) \(result.judged == 1 ? "album" : "albums"). Not compared: \(parts.joined(separator: ", and ")). Missing Data › Album Match lists them."
    }

    // MARK: Decisions

    @ViewBuilder
    private var decisionList: some View {
        if decisions.isEmpty {
            ContentUnavailableView("No decisions", systemImage: "text.badge.xmark",
                                   description: Text("Songs you treat as the same song, or mark as not on the album, are kept here and can be put back."))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(decisions) { decision in
                    UnmatchedDecisionRow(decision: decision) { change { try AlbumTrackDecisions.undo(decision.key, container: modelContainer) } }
                    Divider()
                }
            }
            .padding(.horizontal, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
        }
    }

    // MARK: Work

    private func change(_ work: () throws -> Void) {
        do { try work(); errorMessage = nil } catch { errorMessage = error.localizedDescription }
    }

    private func decide(_ album: UnmatchedTracks.Album, _ track: UnmatchedTracks.Track, _ verdict: AlbumTrackVerdict) {
        change {
            try AlbumTrackDecisions.save(AlbumTrackDecisionSnapshot(
                artist: album.artist, album: album.name, separateEdition: album.group.editionKey != nil,
                playedTitle: track.title, tracklistTitle: track.similar, verdict: verdict
            ), container: modelContainer)
        }
    }

    private func fix(_ album: UnmatchedTracks.Album) {
        let client = LastfmCredentialsStore.load().map { LastfmAPIClient(apiKey: $0.apiKey, username: $0.username) }
        fixing = FixContext(group: album.group, openedFrom: album.openedFrom, client: client)
    }

    private func openLastfm(_ track: UnmatchedTracks.Track) {
        guard let username, let url = LastfmUserLinks.songHistoryURL(username: username, artist: track.artist, track: track.title) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Reads the unmatched songs' plays from Last.fm again: song by song when there are few, else the album's.
    private func check(_ shownAlbum: UnmatchedTracks.Album) {
        guard checking.isEmpty, let credentials = LastfmCredentialsStore.load(),
              let album = result.albums.first(where: { $0.id == shownAlbum.id }) else { return }
        checking.insert(album.id)
        notes[album.id] = nil
        notice = nil
        let activity = TargetedSyncActivity(id: UUID(), title: "Resyncing album “\(album.name)”…")
        NotificationCenter.default.post(name: .targetedSyncDidStart, object: activity)
        Task {
            defer {
                checking.remove(album.id)
                NotificationCenter.default.post(name: .targetedSyncDidFinish, object: activity)
            }
            do {
                let engine = SyncEngine(modelContainer: modelContainer)
                let targets = Self.targets(album)
                var changes = 0, complete = true
                for target in targets {
                    let summary = try await offMain(priority: .userInitiated) {
                        try await engine.resync(credentials: credentials, scope: target.track == nil ? .album : .track, artist: target.artist, album: target.album, track: target.track)
                    }
                    changes += summary.added + summary.updated + summary.removed
                    complete = complete && summary.isComplete
                    if changes > 0 { NotificationCenter.default.post(name: .scrobbleSyncDidComplete, object: summary) }
                }
                await ScrobbleHistoryCache.shared.invalidate()
                await reload()
                let left = result.albums.first { $0.id == album.id }?.tracks.count ?? 0
                let text = Self.outcome(before: album.tracks.count, after: left, changed: changes > 0, complete: complete)
                if left == 0 { notice = "\(album.name): \(text)" } else { notes[album.id] = text }
            } catch {
                notes[album.id] = "Couldn’t check: \(error.localizedDescription)"
            }
        }
    }

    struct Target: Hashable { let artist: String; let album: String?; let track: String? }

    static func targets(_ album: UnmatchedTracks.Album) -> [Target] {
        var seen = Set<Target>()
        let few = album.tracks.count <= 3
        return album.tracks.map { few ? Target(artist: $0.artist, album: nil, track: $0.title) : Target(artist: $0.artist, album: $0.album, track: nil) }
            .filter { seen.insert($0).inserted }
    }

    static func outcome(before: Int, after: Int, changed: Bool, complete: Bool) -> String {
        let limit = complete ? "" : " Only the most recent plays were checked."
        if after == 0 { return "Every song is on the tracklist now." + limit }
        if after < before { return "\((before - after).formatted()) fixed, \(after.formatted()) still not on the tracklist." + limit }
        return (changed ? "The plays were updated, but the songs still aren’t on the tracklist." : "Nothing has changed on Last.fm.") + limit
    }

    private func reload() async {
        loadCount += 1
        let load = loadCount
        isLoading = true
        do {
            let found = try await UnmatchedTracks.load(container: modelContainer)
            // A later change started another read; its answer is the one to show.
            guard load == loadCount else { return }
            result = found
            decisions = AlbumTrackDecisions.all(context: ModelContext(modelContainer)).sorted { $0.decidedAt > $1.decidedAt }
            errorMessage = nil
            hasLoaded = true
        } catch {
            guard load == loadCount else { return }
            errorMessage = "Couldn’t read your history: \(error.localizedDescription)"
        }
        isLoading = false
    }
}

/// Says that the list on screen is being brought up to date.
struct UnmatchedUpdatingNote: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Updating the list…").font(AppTypography.metadata)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().stroke(.separator, lineWidth: 1) }
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

struct UnmatchedAlbumCard: View {
    let album: UnmatchedTracks.Album
    let musicRead: Bool
    let note: String?
    let isChecking: Bool
    let canCheck: Bool
    let hasAccount: Bool
    let onFixMatch: () -> Void
    let onCheck: () -> Void
    let onOpenAlbum: () -> Void
    let onOpenTrack: (UnmatchedTracks.Track) -> Void
    let onLastfm: (UnmatchedTracks.Track) -> Void
    let onDecide: (UnmatchedTracks.Track, AlbumTrackVerdict) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { heading.frame(minWidth: 220, maxWidth: .infinity, alignment: .leading); actions }
                VStack(alignment: .leading, spacing: 8) { heading; actions }
            }
            .padding(12)
            if let words = album.sharedWords {
                Text("Several of these songs differ only by “\(words)”, so the tracklist itself may be the wrong one. Try Fix Album Match first.")
                    .font(AppTypography.compactMetadata).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.12), in: Rectangle())
            }
            if let note {
                Text(note).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            ForEach(album.tracks) { track in
                Divider()
                UnmatchedTrackRow(track: track, musicRead: musicRead, hasAccount: hasAccount,
                                  onOpen: { onOpenTrack(track) }, onLastfm: { onLastfm(track) }, onDecide: { onDecide(track, $0) })
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
    }

    private var heading: some View {
        Button(action: onOpenAlbum) {
            HStack(spacing: 12) {
                EntityThumbnail(url: album.imageURL, entity: .album).frame(width: AppArtworkSizing.thumbnail, height: AppArtworkSizing.thumbnail)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(album.name).font(AppTypography.contentTitle).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        CustomItemIcons(album: album.openedFrom, artist: album.artist, font: AppTypography.metadata)
                    }
                    Text("\(album.artist) · \(album.tracks.count.formatted()) unmatched").font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .entityContextMenu(target: ImageTarget(kind: .album, artist: album.artist, album: album.openedFrom, track: nil), currentImageURL: album.imageURL,
                           onFixAlbumMatch: onFixMatch, onOpen: onOpenAlbum)
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button("Fix Album Match…", action: onFixMatch)
                .help("Choose another Last.fm album or your own tracklist for this album")
            Button(isChecking ? "Checking…" : "Check Again", action: onCheck)
                .disabled(!canCheck || isChecking)
                .help("Read these songs’ plays from Last.fm again, after you have changed them there")
        }
        .buttonStyle(.bordered).controlSize(.small).fixedSize()
    }
}

struct UnmatchedTrackRow: View {
    let track: UnmatchedTracks.Track
    let musicRead: Bool
    let hasAccount: Bool
    let onOpen: () -> Void
    let onLastfm: () -> Void
    let onDecide: (AlbumTrackVerdict) -> Void

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 4) {
                line("You played") {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { playedTitle.lineLimit(1); playsAndCause }
                        VStack(alignment: .leading, spacing: 4) { playedTitle; HStack(alignment: .firstTextBaseline, spacing: 8) { playsAndCause } }
                    }
                }
                line("Tracklist") {
                    if let similar = track.similar { titleText(similar, against: track.title) } else { Text("Nothing similar").foregroundStyle(.secondary) }
                }
                if musicRead {
                    line("Apple Music") {
                        if let title = track.musicTitle { Text(title).textSelection(.enabled) } else { Text("Not found in your library").foregroundStyle(.secondary) }
                    }
                }
            }
            AskFlowLayout(spacing: 6) {
                if hasAccount {
                    Button("View in Last.fm", action: onLastfm).help("Open this song in your Last.fm library, where its plays can be edited")
                }
                Button("View in Apple Music") {
                    let track = track
                    Task { await AppleMusicLinks.open(kind: .track, artist: track.artist, album: track.album, track: track.title) }
                }
                .help("Open this song in the Music app")
                if let similar = track.similar {
                    Button(copied ? "Copied" : "Copy Tracklist Title") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(similar, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    .help("Copy “\(similar)” to paste into Last.fm or Music")
                }
                Menu("More") {
                    if let similar = track.similar { Button("Treat as Same Song as “\(similar)”") { onDecide(.sameSong) } }
                    Button("Not on This Album") { onDecide(.notOnAlbum) }
                }
                .fixedSize()
                .help("Settle it here without changing the data. Kept under Decisions, where it can be undone.")
            }
            .buttonStyle(.bordered).controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var playedTitle: some View {
        Button(action: onOpen) {
            titleText(track.title, against: track.similar).font(AppTypography.contentTitle).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var playsAndCause: some View {
        CustomTrackIcons(artist: track.artist, track: track.title, font: AppTypography.metadata)
        Text("\(track.plays.formatted()) \(track.plays == 1 ? "play" : "plays")")
            .font(AppTypography.compactMetadata.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
        Text(track.cause.label)
            .font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(.quaternary.opacity(0.6)))
            .help(track.cause.explanation)
    }

    private func line<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        GridRow {
            Text(label).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize()
            value().fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The title with what the other one doesn't have marked.
    private func titleText(_ title: String, against other: String?) -> Text {
        guard let other else { return Text(title) }
        var marked = AttributedString()
        for piece in UnmatchedTracks.pieces(of: title, comparedWith: other) {
            var part = AttributedString(piece.text)
            if piece.differs { part.backgroundColor = .orange.opacity(0.35) }
            marked += part
        }
        return Text(marked)
    }
}

struct UnmatchedDecisionRow: View {
    let decision: AlbumTrackDecisionSnapshot
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(decision.playedTitle).font(AppTypography.contentTitle)
                Text(decision.verdict == .sameSong ? "Same song as “\(decision.tracklistTitle ?? "")”" : "Not on this album").font(AppTypography.metadata)
                Text("\(decision.album) · \(decision.artist)").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Undo", action: onUndo).buttonStyle(.bordered).controlSize(.small).help("List this song for review again")
        }
        .padding(.vertical, 10)
    }
}
