import SwiftUI
import SwiftData

/// "New in Your Library": albums lately added to Apple Music, by how little (or how much) they have been played, from the library read
/// saved on this Mac.
struct NewInLibraryView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator

    struct Options: Codable, Equatable {
        var days = NewInLibraryEngine.days
        var maximumPlays = NewInLibraryEngine.maximumPlays
        var sort = NewLibrarySort.newest
    }
    private static let toolId = "newInLibrary"
    static let dayChoices = [30, 90, 365]
    /// Stands for no limit: every album added in the stretch, however much it has been played.
    static let anyPlays = Int.max
    static let maximumPlaysChoices = [0, 2, 5, 10, anyPlays]

    private static func playsLabel(_ maximum: Int) -> String {
        switch maximum {
        case 0: "Never played"
        case anyPlays: "Any number of plays"
        default: "Up to \(maximum) plays"
        }
    }

    /// What a computation depends on: a change to any of it computes again, and drops the one still running.
    private struct Request: Equatable {
        var days: Int
        var maximumPlays: Int
        var version: Int
        var ready: Bool
    }

    private struct Result: Sendable {
        var albums: [NewLibraryAlbum]
        var listening: [String: NewAlbumListening] = [:]
        /// When the library was read; nil when it never has been.
        var readAt: Date?
    }

    @Environment(\.modelContext) private var modelContext
    @State private var options = Options()
    @State private var optionsLoaded = false
    @State private var version = 0
    @State private var result: Result?
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageSettingsHeader("New in Your Library") { controls }
                if let result, let readAt = result.readAt, !result.albums.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(result.albums.count.formatted()) \(result.albums.count == 1 ? "album" : "albums") · Library read \(readAt.formatted(date: .abbreviated, time: .shortened))")
                        Text(NewLibraryListeningSummary(result.albums, listening: result.listening).text)
                    }
                    .font(AppTypography.metadata.monospacedDigit())
                    .foregroundStyle(.secondary)
                    list(NewInLibraryEngine.sorted(result.albums, by: options.sort), listening: result.listening)
                } else if let errorMessage {
                    ContentUnavailableView("Couldn’t load", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if let result {
                    if result.readAt == nil {
                        ContentUnavailableView {
                            Label("Your Apple Music library hasn’t been read", systemImage: "tray.and.arrow.down")
                        } description: {
                            Text("Turn on Apple Music library details in Settings › Sync.")
                        } actions: {
                            SettingsLink { Text("Open Settings") }
                        }
                        .frame(maxWidth: .infinity, minHeight: 240)
                    } else {
                        ContentUnavailableView(
                            "Nothing waiting", systemImage: "tray",
                            description: Text(options.maximumPlays == Self.anyPlays
                                ? "No album was added in this stretch. Try a longer one."
                                : "No album added in this stretch has been played so little. Try a longer stretch or allow more plays.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 240)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
                Text("Albums with at least \(NewInLibraryEngine.minimumSongs) songs in the library, dated by the first of them to be added. Each edition counts on its own.")
                    .font(AppTypography.compactMetadata)
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
        }
        .navigationTitle("New in Your Library")
        .task {
            options = ToolFilterSettingsStore.load(Options.self, toolId: Self.toolId, context: modelContext, default: Options())
            optionsLoaded = true
        }
        .task(id: Request(days: options.days, maximumPlays: options.maximumPlays, version: version, ready: optionsLoaded)) {
            guard optionsLoaded else { return }
            await compute()
        }
        .onChange(of: options) {
            ToolFilterSettingsStore.save(options, toolId: Self.toolId, context: modelContext)
        }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in version += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .appleMusicDetailsDidUpdate)) { _ in version += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .imageDidChange)) { _ in version += 1 }
    }

    private var controls: some View {
        ToolControlsFlow {
            Picker("Added in", selection: $options.days) {
                ForEach(Self.dayChoices, id: \.self) { Text("Last \($0) days").tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("Played", selection: $options.maximumPlays) {
                ForEach(Self.maximumPlaysChoices, id: \.self) { Text(Self.playsLabel($0)).tag($0) }
            }
            .fixedSize()
            Picker("Sort", selection: $options.sort) {
                ForEach(NewLibrarySort.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
        }
    }

    private func list(_ albums: [NewLibraryAlbum], listening: [String: NewAlbumListening]) -> some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(albums) { album in
                row(album, listening: listening[album.id])
                Divider()
            }
        }
        .padding(.horizontal, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
    }

    /// A played album opens its page; one never played has none to show yet, so the row opens it in the Music app, as its button does.
    @ViewBuilder
    private func row(_ album: NewLibraryAlbum, listening: NewAlbumListening?) -> some View {
        if let played = album.played {
            let open = { navigation.goToAlbum(AlbumIdentity(artist: played.artist, name: played.album, imageURL: album.imageURL)) }
            rowContent(album, listening: listening, open: open)
                .entityContextMenu(
                    target: ImageTarget(kind: .album, artist: played.artist, album: played.album, track: nil),
                    currentImageURL: album.imageURL, onOpen: open
                )
        } else {
            rowContent(album, listening: listening) { NewLibraryAlbumActions.openInMusic(album) }
                .contextMenu { NewLibraryAlbumActions.musicButton(album) }
        }
    }

    private func rowContent(_ album: NewLibraryAlbum, listening: NewAlbumListening?, open: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    EntityThumbnail(url: album.imageURL, entity: .album)
                        .frame(width: AppArtworkSizing.thumbnail, height: AppArtworkSizing.thumbnail)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(album.album).font(AppTypography.contentTitle).lineLimit(1)
                            CustomItemIcons(album: album.album, artist: album.artist, font: AppTypography.metadata)
                        }
                        Text(album.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                        if let listening {
                            Text(listening.text).font(AppTypography.compactMetadata.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                                .multilineTextAlignment(.leading).help(listening.text)
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(album.plays == 0 ? "Not played" : "\(album.plays) \(album.plays == 1 ? "play" : "plays")")
                            .font(AppTypography.metadata.monospacedDigit())
                        Text("Added \(album.added.formatted(date: .abbreviated, time: .omitted)) · \(album.songs) songs")
                            .font(AppTypography.compactMetadata.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .drillDownHighlight()
            NewLibraryAlbumActions.musicButton(album)
                .buttonStyle(.bordered)
                .help(NewLibraryAlbumActions.musicHelp)
        }
        .padding(.vertical, 10).padding(.horizontal, 4)
    }

    private func compute() async {
        errorMessage = nil
        let container = modelContainer
        let days = options.days
        let maximumPlays = options.maximumPlays
        let lookup = (try? ImageResolutionEngine.imageLookup(context: modelContext)) ?? [:]
        do {
            let found = try await offMain(priority: .userInitiated) { () -> Result in
                guard let file = AppleMusicDetailsStorage.load() else { return Result(albums: [], readAt: nil) }
                let history = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
                let found = NewInLibraryEngine.computeWithPlays(rows: file.rows, scrobbles: history, now: Date(), days: days, maximumPlays: maximumPlays)
                let turnover = await AlbumTurnoverDataReader(modelContainer: container).loadSnapshot()
                return Result(
                    albums: OverviewArtwork.filling(found.map(\.album), scrobbles: history, lookup: lookup),
                    listening: NewInLibraryEngine.listening(found, history: history, turnover: turnover), readAt: file.readAt
                )
            }
            guard !Task.isCancelled else { return }
            result = found
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
            result = nil
        }
    }
}
