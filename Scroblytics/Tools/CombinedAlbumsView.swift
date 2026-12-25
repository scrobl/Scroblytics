import SwiftData
import SwiftUI

/// "Combined Albums": every group of album names counted as one album, with the plays of each, so a wrong join can be split and a right one
/// put aside. Splitting is the same choice as "Count this edition on its own" in Fix Album Match.
struct CombinedAlbumsView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator

    enum Listing: String, Codable, CaseIterable, Identifiable {
        case combined, kept
        var id: Self { self }
        var label: String { self == .combined ? "Combined" : "Kept Merged" }
    }

    enum Sort: String, Codable, CaseIterable, Identifiable {
        case similarFirst, mostPlayed, artist
        var id: Self { self }
        var label: String {
            switch self {
            case .similarFirst: "Similar names first"
            case .mostPlayed: "Most played"
            case .artist: "Artist"
            }
        }
    }

    struct Options: Codable, Equatable {
        var listing = Listing.combined
        /// nil lists both kinds.
        var reason: CombinedAlbums.Reason?
        var sort = Sort.similarFirst
    }

    static let toolId = "combinedalbums"

    /// The last choice, with what it takes to put it back: whether each name it touched had been reviewed before.
    private struct LastChange {
        let text: String
        let artist: String
        let before: [String: Bool]
    }

    @Environment(\.modelContext) private var modelContext
    @State private var options = Options()
    @State private var albums: [CombinedAlbums.Album] = []
    @State private var isLoading = true
    @State private var hasLoaded = false
    @State private var loadCount = 0
    @State private var errorMessage: String?
    @State private var lastChange: LastChange?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageSettingsHeader("Combined Albums") { ToolControlsFlow { controls } }
                Text("Album names that Scroblytics counts as one album, for turnover and for the album’s tracklist. Choose Count Separately for a name that is really another album, or Keep Merged when they belong together.")
                    .font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let errorMessage { Text(errorMessage).font(AppTypography.compactMetadata).foregroundStyle(.red) }
                if let lastChange {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(lastChange.text).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true)
                        Button("Undo", action: undo).controlSize(.small)
                    }
                }
                content
            }
            .padding(16)
        }
        .overlay(alignment: .top) {
            if hasLoaded, isLoading { ListUpdatingNote().padding(.top, 8).transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.15), value: hasLoaded && isLoading)
        .navigationTitle("Combined Albums")
        .task {
            options = ToolFilterSettingsStore.load(Options.self, toolId: Self.toolId, context: modelContext, default: Options())
            await reload()
        }
        // Undo is for the choice just made: after another page, the album may have been given a match of its own.
        .onDisappear { lastChange = nil }
        .onChange(of: options) { _, new in ToolFilterSettingsStore.save(new, toolId: Self.toolId, context: modelContext) }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in Task { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .albumTracklistsDidChange)) { _ in Task { await reload() } }
    }

    @ViewBuilder
    private var controls: some View {
        Picker("List", selection: $options.listing) {
            ForEach(Listing.allCases) { listing in
                Text(hasLoaded ? "\(listing.label) (\(albums.count { $0.isKept == (listing == .kept) }.formatted()))" : listing.label).tag(listing)
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Combined: names counted together that you haven’t reviewed. Kept Merged: the ones you said belong together.")
        Picker("Show", selection: $options.reason) {
            Text("All").tag(CombinedAlbums.Reason?.none)
            ForEach(CombinedAlbums.Reason.allCases, id: \.self) { Text($0.label).tag(CombinedAlbums.Reason?.some($0)) }
        }
        .fixedSize()
        Picker("Sort", selection: $options.sort) {
            ForEach(Sort.allCases) { Text($0.label).tag($0) }
        }
        .fixedSize()
    }

    static func shown(_ albums: [CombinedAlbums.Album], options: Options) -> [CombinedAlbums.Album] {
        albums.filter { $0.isKept == (options.listing == .kept) && (options.reason == nil || $0.reason == options.reason) }
            .sorted { a, b in
                if options.sort == .similarFirst, a.reason != b.reason { return a.reason == .similar }
                if options.sort != .artist, a.plays != b.plays { return a.plays > b.plays }
                let order = a.artist.localizedStandardCompare(b.artist)
                return order == .orderedSame ? a.names[0].title.localizedStandardCompare(b.names[0].title) == .orderedAscending : order == .orderedAscending
            }
    }

    @ViewBuilder
    private var content: some View {
        if hasLoaded {
            let list = Self.shown(albums, options: options)
            if list.isEmpty {
                ContentUnavailableView(
                    options.reason != nil ? "None of this kind" : (options.listing == .kept ? "Nothing kept merged" : "Nothing to review"), systemImage: "checkmark.circle",
                    description: Text(options.listing == .kept
                        ? "Albums you choose to keep merged are listed here, and can be reviewed again."
                        : "No other album names are counted together.")
                )
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(list) { album in
                        CombinedAlbumCard(
                            album: album,
                            onOpen: { navigation.goToAlbum(AlbumIdentity(artist: album.artist, name: $0.title)) },
                            onOpenArtist: { navigation.goToArtist(ArtistIdentity(name: album.artist)) },
                            onSeparate: { separate(album, $0) },
                            onKeep: { review(album, kept: !album.isKept) }
                        )
                    }
                }
            }
        } else if isLoading {
            ProgressView("Looking for albums counted together…").frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    // MARK: Work

    /// Each choice shows at once; saving it also makes the list read again.
    private func separate(_ album: CombinedAlbums.Album, _ name: CombinedAlbums.Name) {
        change(LastChange(text: "“\(name.title)” is now counted on its own.", artist: album.artist, before: [name.title: name.reviewed])) {
            try AlbumMatchFixEngine.separateEdition(context: modelContext, artist: album.artist, album: name.title)
            albums = albums.compactMap { other in
                guard other.id == album.id else { return other }
                var left = other
                left.names.removeAll { $0.id == name.id }
                return left.names.count > 1 ? left : nil
            }
        }
    }

    private func review(_ album: CombinedAlbums.Album, kept: Bool) {
        let before = Dictionary(uniqueKeysWithValues: album.names.map { ($0.title, $0.reviewed) })
        change(LastChange(text: kept ? "“\(album.names[0].title)” is kept merged." : "“\(album.names[0].title)” is back under Combined.", artist: album.artist, before: before)) {
            try AlbumMatchFixEngine.setReviewed(context: modelContext, artist: album.artist, albums: before.mapValues { _ in kept })
            albums = albums.map { other in
                guard other.id == album.id else { return other }
                var changed = other
                changed.names = other.names.map { CombinedAlbums.Name(id: $0.id, title: $0.title, plays: $0.plays, songs: $0.songs, reviewed: kept) }
                return changed
            }
        }
    }

    private func undo() {
        guard let last = lastChange else { return }
        change(nil) { try AlbumMatchFixEngine.setReviewed(context: modelContext, artist: last.artist, albums: last.before) }
    }

    private func change(_ made: LastChange?, _ work: () throws -> Void) {
        do {
            try work()
            lastChange = made
            errorMessage = nil
        } catch {
            errorMessage = "Couldn’t save that: \(error.localizedDescription)"
        }
    }

    private func reload() async {
        loadCount += 1
        let load = loadCount
        isLoading = true
        do {
            let found = try await CombinedAlbums.load(container: modelContainer)
            // A later change started another read; its answer is the one to show.
            guard load == loadCount else { return }
            albums = found
            errorMessage = nil
            hasLoaded = true
        } catch {
            guard load == loadCount else { return }
            errorMessage = "Couldn’t read your history: \(error.localizedDescription)"
        }
        isLoading = false
    }
}

struct CombinedAlbumCard: View {
    let album: CombinedAlbums.Album
    let onOpen: (CombinedAlbums.Name) -> Void
    let onOpenArtist: () -> Void
    let onSeparate: (CombinedAlbums.Name) -> Void
    let onKeep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                EntityThumbnail(url: album.imageURL, entity: .album).frame(width: AppArtworkSizing.thumbnail, height: AppArtworkSizing.thumbnail)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Button(action: onOpenArtist) { Text(album.artist).font(AppTypography.contentTitle).lineLimit(2).multilineTextAlignment(.leading) }.buttonStyle(.plain)
                        CustomItemIcons(artist: album.artist, font: AppTypography.metadata)
                    }
                    HStack(spacing: 8) {
                        Text(album.reason.label).font(AppTypography.compactMetadata)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(album.reason == .similar ? Color.orange.opacity(0.22) : Color.secondary.opacity(0.15), in: Capsule())
                            .help(album.reason.explanation)
                        Text("\(Self.count(album.plays, "play")) together").font(AppTypography.compactMetadata.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Button(album.isKept ? "Review Again" : "Keep Merged", action: onKeep)
                    .buttonStyle(.bordered).controlSize(.small).fixedSize()
                    .help(album.isKept ? "Put this album back under Combined" : "These names belong together: stop listing them here")
            }
            .padding(12)
            ForEach(album.names) { name in
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { title(name).frame(minWidth: 240, idealWidth: 240, maxWidth: .infinity, alignment: .leading); numbers(name, columns: true); action(name).frame(width: 128, alignment: .trailing) }
                    VStack(alignment: .leading, spacing: 6) { title(name); HStack(spacing: 12) { numbers(name, columns: false); Spacer(minLength: 0); action(name) } }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
    }

    private func title(_ name: CombinedAlbums.Name) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { onOpen(name) } label: { Text(name.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).contentShape(Rectangle()) }
                .buttonStyle(.plain)
            CustomItemIcons(album: name.title, artist: album.artist, font: AppTypography.metadata)
        }
        .entityContextMenu(target: ImageTarget(kind: .album, artist: album.artist, album: name.title, track: nil), currentImageURL: album.imageURL, onOpen: { onOpen(name) })
    }

    @ViewBuilder
    private func numbers(_ name: CombinedAlbums.Name, columns: Bool) -> some View {
        Text(Self.count(name.plays, "play")).frame(width: columns ? 84 : nil, alignment: .trailing).font(AppTypography.metadata.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        Text(Self.count(name.songs, "song")).frame(width: columns ? 72 : nil, alignment: .trailing).font(AppTypography.metadata.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
    }

    @ViewBuilder
    private func action(_ name: CombinedAlbums.Name) -> some View {
        if name.id == album.names[0].id {
            Text("Most played").font(AppTypography.compactMetadata).foregroundStyle(.secondary)
        } else if !album.isKept {
            Button("Count Separately") { onSeparate(name) }
                .buttonStyle(.bordered).controlSize(.small).fixedSize()
                .help("Count this name as an album of its own, with its own turnover and tracklist")
                .accessibilityLabel("Count \(name.title) separately")
        } else {
            // Holds the column, so the numbers stay in line with the row above.
            Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
        }
    }

    static func count(_ n: Int, _ word: String) -> String { "\(n.formatted()) \(word)\(n == 1 ? "" : "s")" }
}
