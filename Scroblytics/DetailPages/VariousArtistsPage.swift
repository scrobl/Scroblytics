import SwiftData
import SwiftUI

/// The "Various Artists" page and the artist page's "Appears on" list: compilations seen from both sides.
enum VariousArtistsEngine {
    struct Contributor: Sendable, Equatable {
        let name: String
        let plays: Int
    }

    struct Summary: Sendable {
        /// Plays of the compilations in the period, every artist's together.
        var plays = 0
        /// Every artist with a song on one of them, most played first.
        var contributors: [Contributor] = []
        /// Per compilation (by normalized name), its artists, most played first.
        var artistsByAlbum: [String: [Contributor]] = [:]
    }

    /// Who is on the compilations named, from the plays in the period (the page's own figures, beside the ones Top Charts gives).
    static func summary(plays: [ScrobbleSnapshot], range: DateRange, compilations: Set<String>) -> Summary {
        guard !compilations.isEmpty else { return Summary() }
        var normalized: [String: String] = [:]
        var total = 0
        var byArtist: [String: Int] = [:]
        var byAlbum: [String: [String: Int]] = [:]
        for play in plays where play.playedAt >= range.from && play.playedAt <= range.to && !play.albumName.isEmpty {
            let norm = normalized[play.albumName] ?? {
                let n = TextNormalization.normalizeAlbumName(play.albumName)
                normalized[play.albumName] = n
                return n
            }()
            guard compilations.contains(norm) else { continue }
            total += 1
            byArtist[play.artistName, default: 0] += 1
            byAlbum[norm, default: [:]][play.artistName, default: 0] += 1
        }
        func ranked(_ counts: [String: Int]) -> [Contributor] {
            counts.map { Contributor(name: $0.key, plays: $0.value) }
                .sorted { $0.plays != $1.plays ? $0.plays > $1.plays : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return Summary(plays: total, contributors: ranked(byArtist), artistsByAlbum: byAlbum.mapValues(ranked))
    }

    /// An artist's album rows split into the artist's own albums and the compilations the artist appears on, each list keeping its order.
    static func splitAppearsOn(_ entries: [TopChartEntry], compilations: Set<String>) -> (own: [TopChartEntry], appearsOn: [TopChartEntry]) {
        guard !compilations.isEmpty else { return (entries, []) }
        var own: [TopChartEntry] = []
        var appearsOn: [TopChartEntry] = []
        for entry in entries {
            if compilations.contains(TextNormalization.normalizeAlbumName(entry.name)) { appearsOn.append(entry) } else { own.append(entry) }
        }
        return (own, appearsOn)
    }

    /// Each row's position within its own list, in most-played order (the rows' order as ranked).
    static func positions(_ entries: [TopChartEntry]) -> [UUID: Int] {
        Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($0.element.id, $0.offset + 1) })
    }
}

/// The albums that count as compilations over the whole history (the album page's rule), kept until the plays or the decisions change.
actor LibraryCompilations {
    static let shared = LibraryCompilations()

    private struct Stamp: Equatable {
        let count: Int
        let newest: Date?
        let compilationsVersion: Int
        let namesVersion: Int
    }
    private var cached: (stamp: Stamp, names: Set<String>)?

    func names(container: ModelContainer) async throws -> Set<String> {
        let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
        let stamp = Stamp(count: plays.count, newest: plays.last?.playedAt, compilationsVersion: Compilations.current.version, namesVersion: NameCorrections.current.version)
        if let cached, cached.stamp == stamp { return cached.names }
        let names = AlbumTurnoverEngine.compilationAlbums(in: plays)
        cached = (stamp, names)
        return names
    }
}

/// What opens for "Various Artists": no one's own page, but every compilation in the period, with who is on them.
struct VariousArtistsView: View {
    let settings: ChartDateSettings
    let navigation: DetailNavigationCoordinator

    @Environment(\.modelContext) private var modelContext
    @State private var oldestScrobbleDate: Date?
    @State private var entries: [TopChartEntry] = []
    @State private var summary = VariousArtistsEngine.Summary()
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let label = TextNormalization.variousArtistsLabel

    private var rangeOptions: [DateRangeOption] { DateRangePresets.build(oldestScrobbleDate: oldestScrobbleDate) }
    private var range: DateRange { (rangeOptions.first { $0.id == settings.selectedRangeId } ?? rangeOptions[0]).range() }
    private var compareRange: DateRange? { settings.resolveCompareRange(for: range) }

    private var loadID: String {
        [settings.selectedRangeId, settings.metric.rawValue, String(Int(range.from.timeIntervalSinceReferenceDate)),
         String(Int((compareRange?.from.timeIntervalSinceReferenceDate ?? 0)))].joined(separator: "|")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DetailBreadcrumbBar(navigation: navigation, artist: nil, album: nil, current: label)
                ChartControlsPanel(settings: settings, rangeOptions: rangeOptions, currentRange: range) { EmptyView() }
                header
                compilationList
            }
            .padding()
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .navigationTitle(label)
        .task(id: loadID) { await load() }
        .onReceive(NotificationCenter.historyOrNamesChanged) { _ in Task { await load() } }
        .onReceive(NotificationCenter.default.publisher(for: .compilationsDidChange)) { _ in Task { await load() } }
    }

    private var facts: [DetailFact] {
        let top = summary.contributors.first
        return [
            DetailFact(id: "plays", label: "Plays", value: isLoading ? .loading : .text(summary.plays.formatted()), loadingText: "—"),
            DetailFact(id: "compilations", label: "Compilations", value: isLoading ? .loading : .text(entries.count.formatted()), loadingText: "—"),
            DetailFact(id: "artists", label: "Artists on them", value: isLoading ? .loading : .text(summary.contributors.count.formatted()), loadingText: "—"),
            DetailFact(id: "top", label: "Most played artist", value: isLoading ? .loading : (top.map { .text($0.name) } ?? .unknown),
                       detail: top.map { "\($0.plays.formatted()) \($0.plays == 1 ? "play" : "plays")" }, mayHaveDetail: true, loadingText: "—"),
        ]
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                EntityThumbnail(url: nil, entity: .artist)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).font(AppTypography.entityTitle)
                    Text("Compilations: albums with songs by several artists. Each counts as one album here and in Top Charts; an artist's own songs on one are listed under “Appears on” on that artist's page.")
                        .font(AppTypography.metadata)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            DetailFactGrid(facts: facts, reservesDetailLine: DetailFactGrid.reservesDetailLine(for: facts))
            if let errorMessage { Text(errorMessage).foregroundStyle(.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private var compilationList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Compilations").font(AppTypography.sectionTitle)
            if isLoading && entries.isEmpty {
                ProgressView().frame(maxWidth: .infinity, alignment: .center).padding()
            } else if entries.isEmpty {
                Text("No compilations played in this period.").foregroundStyle(.secondary)
            } else {
                let maxValue = entries.map { $0.metricValue(for: settings.metric) }.max() ?? 1
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        NavigationLink(value: AlbumIdentity(artist: label, name: entry.name, imageURL: entry.imageURL)) {
                            row(entry, position: index + 1, maxValue: maxValue)
                        }
                        .drillDownHighlight()
                        .entityContextMenu(target: ImageTarget(kind: .album, artist: label, album: entry.name, track: nil), currentImageURL: entry.imageURL)
                        if index < entries.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func row(_ entry: TopChartEntry, position: Int, maxValue: Int) -> some View {
        let artists = summary.artistsByAlbum[TextNormalization.normalizeAlbumName(entry.name)] ?? []
        return HStack(spacing: 12) {
            Text(String(position))
                .font(AppTypography.tableRank)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 40, alignment: .trailing)
            EntityThumbnail(url: entry.imageURL, entity: .album)
                .frame(width: AppArtworkSizing.thumbnail, height: AppArtworkSizing.thumbnail)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.name).font(AppTypography.contentTitle).lineLimit(1)
                    CustomItemIcons(entity: .album, name: entry.name, artist: label, font: AppTypography.metadata)
                }
                Text(artistLine(artists))
                    .font(AppTypography.compactMetadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                GeometryReader { geometry in
                    Capsule()
                        .fill(Color.accentColor.opacity(0.75))
                        .frame(width: geometry.size.width * CGFloat(entry.metricValue(for: settings.metric)) / CGFloat(max(maxValue, 1)), height: 3)
                }
                .frame(height: 3)
            }
            Spacer()
            Text(settings.metric == .scrobbles ? entry.playcount.formatted() : DurationEngine.formatTimeListened(entry.timeListenedSeconds ?? 0))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if entry.hasCompareRange {
                RankChangeBadge(rank: entry.rank, previousRank: entry.previousRank, hasCompareRange: true, showDelta: false, newLabel: "New", newColor: .purple)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    /// "Artist A, Artist B and 3 more", most played first.
    private func artistLine(_ artists: [VariousArtistsEngine.Contributor]) -> String {
        guard !artists.isEmpty else { return "" }
        let shown = artists.prefix(3).map(\.name)
        let rest = artists.count - shown.count
        let names = shown.joined(separator: ", ")
        return rest > 0 ? "\(names) and \(rest) more" : names
    }

    private func load() async {
        let requested = loadID
        isLoading = true
        errorMessage = nil
        let container = modelContext.container
        if oldestScrobbleDate == nil {
            oldestScrobbleDate = try? await TopChartsEngine.fetchOldestScrobbleDate(container: container)
        }
        do {
            // Top Charts' own album ranking, so this page's rows are exactly the "Various Artists" rows Top Charts shows for the period.
            let ranked = try await TopChartsEngine.fetchRankings(
                container: container, durationContext: modelContext, entity: .album, range: range, compareRange: compareRange,
                limit: Int.max, includePeak: false, metric: settings.metric
            )
            let compilations = ranked.filter { TextNormalization.isCompilationArtist($0.artist ?? "") }
            let names = Set(compilations.map { TextNormalization.normalizeAlbumName($0.name) })
            let currentRange = range
            let summary = try await offMain {
                let plays = try await ScrobbleHistoryCache.shared.displaySnapshots(container: container)
                return VariousArtistsEngine.summary(plays: plays, range: currentRange, compilations: names)
            }
            guard requested == loadID, !Task.isCancelled else { return }
            entries = compilations
            self.summary = summary
        } catch {
            guard requested == loadID else { return }
            errorMessage = "Couldn't load the compilations: \(error.localizedDescription)"
        }
        isLoading = false
    }
}
