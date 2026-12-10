import SwiftUI
import SwiftData

/// "Release Anniversaries": the albums you play that came out in a given week or month of earlier years, from the release dates already
/// looked up.
struct ReleaseAnniversariesView: View {
    let modelContainer: ModelContainer
    let navigation: DetailNavigationCoordinator

    struct Options: Codable, Equatable {
        var span = ReleaseAnniversarySpan.week
        var minimumPlays = ReleaseAnniversaryEngine.minimumPlays
        var sort = ReleaseAnniversarySort.plays

        init(span: ReleaseAnniversarySpan = .week, minimumPlays: Int = ReleaseAnniversaryEngine.minimumPlays, sort: ReleaseAnniversarySort = .plays) {
            self.span = span
            self.minimumPlays = minimumPlays
            self.sort = sort
        }

        /// Options saved without one of these keeps the rest.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                span: try values.decodeIfPresent(ReleaseAnniversarySpan.self, forKey: .span) ?? .week,
                minimumPlays: try values.decodeIfPresent(Int.self, forKey: .minimumPlays) ?? ReleaseAnniversaryEngine.minimumPlays,
                sort: try values.decodeIfPresent(ReleaseAnniversarySort.self, forKey: .sort) ?? .plays
            )
        }

        private enum CodingKeys: String, CodingKey { case span, minimumPlays, sort }
    }
    private static let toolId = "releaseAnniversaries"
    static let minimumPlaysChoices = [1, 3, 5, 10, 25, 50]

    /// What a computation depends on: a change to any of it computes again, and drops the one still running.
    private struct Request: Equatable {
        var span: ReleaseAnniversarySpan
        var fromNow: Int
        var minimumPlays: Int
        var version: Int
        var ready: Bool
    }

    @Environment(\.modelContext) private var modelContext
    @State private var options = Options()
    @State private var optionsLoaded = false
    /// The week or month shown: 0 is the current one. Not remembered, so the tool always opens on it.
    @State private var fromNow = 0
    @State private var version = 0
    @State private var entries: [ReleaseAnniversary]?
    @State private var errorMessage: String?

    private var shownDate: Date { AppCalendars.listening.date(byAdding: options.span.component, value: fromNow, to: Date()) ?? Date() }

    /// "Nov 30 – Dec 6, 2026", or "December 2026".
    private var periodLabel: String {
        if options.span == .month { return shownDate.formatted(.dateTime.month(.wide).year()) }
        guard let week = AppCalendars.listening.dateInterval(of: .weekOfYear, for: shownDate) else { return "" }
        let last = week.end.addingTimeInterval(-1)
        return "\(week.start.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    private var spanName: String { options.span == .week ? "week" : "month" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PageSettingsHeader("Release Anniversaries") { controls }
                if let entries, !entries.isEmpty {
                    Text("\(entries.count.formatted()) \(entries.count == 1 ? "album" : "albums")")
                        .font(AppTypography.metadata.monospacedDigit())
                        .foregroundStyle(.secondary)
                    list(ReleaseAnniversaryEngine.sorted(entries, by: options.sort))
                } else if let errorMessage {
                    ContentUnavailableView("Couldn’t load", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if entries == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ContentUnavailableView(
                        "No anniversaries in this \(spanName)", systemImage: "birthday.cake",
                        description: Text("Try another \(spanName) or a lower minimum. Only release dates already looked up, and known to the day, can appear.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 240)
                }
                Text("Release dates known to the day are used; 1 January is left out, because sources often give it when only the year is known.")
                    .font(AppTypography.compactMetadata)
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
        }
        .navigationTitle("Release Anniversaries")
        .task {
            options = ToolFilterSettingsStore.load(Options.self, toolId: Self.toolId, context: modelContext, default: Options())
            optionsLoaded = true
        }
        .task(id: Request(span: options.span, fromNow: fromNow, minimumPlays: options.minimumPlays, version: version, ready: optionsLoaded)) {
            guard optionsLoaded else { return }
            await compute()
        }
        .onChange(of: options) {
            ToolFilterSettingsStore.save(options, toolId: Self.toolId, context: modelContext)
        }
        // Three weeks ahead is not three months ahead: changing the stretch starts from the current one.
        .onChange(of: options.span) { fromNow = 0 }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in version += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .weekStartDidChange)) { _ in version += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .imageDidChange)) { _ in version += 1 }
    }

    private var controls: some View {
        ToolControlsFlow {
            Picker("Show", selection: $options.span) {
                ForEach(ReleaseAnniversarySpan.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            HStack(spacing: 8) {
                Button { fromNow -= 1 } label: { Image(systemName: "chevron.left") }
                    .help("The \(spanName) before")
                    .accessibilityLabel("Earlier \(spanName)")
                Text(periodLabel)
                    .font(AppTypography.compactTitle.monospacedDigit())
                    .frame(minWidth: 170)
                Button { fromNow += 1 } label: { Image(systemName: "chevron.right") }
                    .help("The \(spanName) after")
                    .accessibilityLabel("Later \(spanName)")
                Button(options.span == .week ? "This Week" : "This Month") { fromNow = 0 }
                    .disabled(fromNow == 0)
            }
            Picker("Sort", selection: $options.sort) {
                ForEach(ReleaseAnniversarySort.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("Minimum plays", selection: $options.minimumPlays) {
                ForEach(Self.minimumPlaysChoices, id: \.self) { Text($0 == 1 ? "Played at all" : "\($0)+ plays").tag($0) }
            }
            .fixedSize()
        }
    }

    private func list(_ entries: [ReleaseAnniversary]) -> some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(entries) { entry in
                row(entry)
                Divider()
            }
        }
        .padding(.horizontal, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
    }

    private func row(_ entry: ReleaseAnniversary) -> some View {
        let open = { navigation.goToAlbum(AlbumIdentity(artist: entry.artist, name: entry.album, imageURL: entry.imageURL)) }
        return Button(action: open) {
            HStack(spacing: 12) {
                EntityThumbnail(url: entry.imageURL, entity: .album)
                    .frame(width: AppArtworkSizing.thumbnail, height: AppArtworkSizing.thumbnail)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(entry.album).font(AppTypography.contentTitle).lineLimit(1)
                        CustomItemIcons(album: entry.album, artist: entry.artist, font: AppTypography.metadata)
                    }
                    Text(entry.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(entry.years) \(entry.years == 1 ? "year" : "years") \(entry.isToday ? "today" : "on \(dayLabel(entry.day))")")
                        .font(AppTypography.metadata.monospacedDigit())
                    Text("Released \(ReleaseDateEngine.formatDate(entry.released, abbreviated: true)) · \(entry.plays.formatted()) \(entry.plays == 1 ? "play" : "plays")")
                        .font(AppTypography.compactMetadata.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 10).padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .drillDownHighlight()
        .entityContextMenu(
            target: ImageTarget(kind: .album, artist: entry.artist, album: entry.album, track: nil),
            currentImageURL: entry.imageURL, onOpen: open
        )
    }

    /// The day of the week is enough within one week; within a month it needs the date too.
    private func dayLabel(_ day: Date) -> String {
        options.span == .week ? day.formatted(.dateTime.weekday(.wide)) : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func compute() async {
        errorMessage = nil
        let container = modelContainer
        let date = shownDate
        let span = options.span
        let minimumPlays = options.minimumPlays
        let lookup = (try? ImageResolutionEngine.imageLookup(context: modelContext)) ?? [:]
        do {
            let found = try await offMain(priority: .userInitiated) {
                let history = try await ScrobbleHistoryCache.shared.canonicalSnapshots(container: container)
                let releaseDates = ReleaseDateEngine.loadSnapshot(context: ModelContext(container))
                return OverviewArtwork.filling(
                    ReleaseAnniversaryEngine.compute(
                        scrobbles: history, releaseDates: releaseDates, now: date, minimumPlays: minimumPlays, today: Date(), span: span
                    ),
                    scrobbles: history, lookup: lookup
                )
            }
            guard !Task.isCancelled else { return }
            entries = found
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "\(error)"
            entries = nil
        }
    }
}
