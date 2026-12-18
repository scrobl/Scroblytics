import SwiftData
import SwiftUI

/// Artist detail page: one header card (identity, trend, headline numbers, tags), then the artist's albums or tracks.
struct ArtistDetailView: View {
    let identity: ArtistIdentity
    let settings: ChartDateSettings
    let navigation: DetailNavigationCoordinator

    @Environment(\.modelContext) private var modelContext
    /// Bumped when the person's name corrections change, so the page shows and loads under the new spelling.
    @State private var nameRevision = 0
    @State private var renamedTo: String?
    @State private var correctingName = false
    private var shown: ArtistIdentity {
        _ = nameRevision
        var current = NameCorrections.current.corrected(identity)
        if let renamedTo { current = ArtistIdentity(name: renamedTo, imageURL: current.imageURL) }
        return current
    }
    @State private var model = ArtistDetailModel()
    @State private var subListEntity: TopChartsEntity = .album
    @State private var showingOriginEdit = false

    private var rangeOptions: [DateRangeOption] {
        DateRangePresets.build(oldestScrobbleDate: model.oldestScrobbleDate)
    }

    private var range: DateRange {
        (rangeOptions.first { $0.id == settings.selectedRangeId } ?? rangeOptions[0]).range()
    }

    private var compareRange: DateRange? { settings.resolveCompareRange(for: range) }

    /// The period the page is showing, as its picker words it; shared cards say it.
    private var periodLabel: String {
        (rangeOptions.first { $0.id == settings.selectedRangeId } ?? rangeOptions[0]).label
    }

    var body: some View {
        #if DEBUG
        let _ = RedrawCounter.tick("Artist page")
        let _ = Self._logChanges()
        #endif
        // "Various Artists" is no one's own page: it lists the compilations.
        if TextNormalization.isCompilationArtist(identity.name) {
            VariousArtistsView(settings: settings, navigation: navigation)
        } else {
            artistPage
        }
    }

    private var artistPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                DetailBreadcrumbBar(navigation: navigation, artist: nil, album: nil, current: shown.name)

                ChartControlsPanel(settings: settings, rangeOptions: rangeOptions, currentRange: range) {
                    EntityPresentationRow(selectorWidth: 200, isGridView: settings.binding(for: subListEntity, context: .detail)) {
                        Picker("Content type", selection: $subListEntity) {
                            Text("Albums").tag(TopChartsEntity.album)
                            Text("Tracks").tag(TopChartsEntity.track)
                        }
                    }
                }

                DetailHeaderCard(
                    entity: .artist, name: shown.name, subtitle: nil, tertiary: nil,
                    imageURL: shown.imageURL, stats: model.stats, errorMessage: model.errorMessage, metric: settings.metric,
                    timeListenedSeconds: model.timeListenedSeconds, yearlyTopRanks: model.yearlyTopRanks,
                    onCorrectName: { correctingName = true },
                    facts: [ArtistOriginFact.tile(model.origin, lookupsOn: ArtistOriginStore.shared.enabled, onEdit: { showingOriginEdit = true })]
                        + AppleMusicDetailsLookup.facts(model.appleMusic, entity: "artist") + (EntityWeatherLean.fact(for: model.weatherLean).map { [$0] } ?? []),
                    sharePeriodLabel: periodLabel,
                    trendSubject: .artist(shown.name)
                ) {
                    EntityTagsSectionView(
                        communityTags: model.communityTags, yourTags: model.yourTags, entity: .artist,
                        artist: shown.name, album: nil, track: nil,
                        modelContext: modelContext,
                        onTagsUpdated: { model.tagsWereUpdated($0) }
                    )
                }

                EntitySubListView(
                    entity: subListEntity, artist: shown.name, album: nil,
                    range: range, compareRange: compareRange, metric: settings.metric,
                    isGridView: settings.isGridView(for: subListEntity, context: .detail), origin: navigation.origin,
                    rangeID: settings.selectedRangeId
                )
                .id(subListEntity)
            }
            .padding()
        }
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .navigationTitle(shown.name)
        .onReceive(NotificationCenter.default.publisher(for: .nameCorrectionsDidChange)) { _ in nameRevision += 1 }
        .sheet(isPresented: $correctingName) {
            NameCorrectionSheet(subject: NameCorrectionSubject(kind: .artist, artist: shown.name, name: shown.name)) { renamedTo = $0; nameRevision += 1 }
        }
        .task(id: "\(identity.id)#\(nameRevision)") {
            let loadID = "\(identity.id)#\(nameRevision)"
            // Reappearing (a tab switched back to) is not a reason to blank the page and load it all again.
            if model.isLoaded(for: loadID) { await model.loadAppleMusic(); await model.loadOrigin(); return }
            model.bind(identity: shown, context: modelContext)
            model.loadOldestScrobbleDate()
            model.loadStats(range: range)
            async let ranks: Void = model.loadYearlyTopRanks()
            async let tags: Void = model.loadTags()
            async let time: Void = model.loadTimeListened(range: range)
            async let lean: Void = model.loadWeatherLean(range: range)
            async let music: Void = model.loadAppleMusic()
            async let origin: Void = model.loadOrigin()
            _ = await (ranks, tags, time, lean, music, origin)
            if !Task.isCancelled { model.markLoaded(loadID) }
        }
        .onChange(of: settings.selectedRangeId) { reloadForRange() }
        .onChange(of: settings.compareMode) { reloadForRange() }
        .onChange(of: settings.compareCustomDate) { reloadForRange() }
        .onChange(of: settings.metric) { reloadForRange() }
        .onReceive(NotificationCenter.default.publisher(for: .scrobbleSyncDidComplete)) { _ in
            Task { await refreshAfterSync() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appleMusicDetailsDidUpdate)) { _ in
            #if DEBUG
            RedrawCounter.trigger("Artist page: Apple Music details")
            #endif
            Task { await model.loadAppleMusic() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .artistOriginDidUpdate)) { _ in
            #if DEBUG
            RedrawCounter.trigger("Artist page: artist origin update")
            #endif
            Task { await model.loadOrigin() }
        }
        .sheet(isPresented: $showingOriginEdit) {
            ArtistOriginEditView(artist: shown.name, container: modelContext.container, onChanged: { Task { await model.loadOrigin() } })
        }
        .onReceive(NotificationCenter.default.publisher(for: DurationEngine.progressNotification)) { _ in
            #if DEBUG
            RedrawCounter.trigger("Artist page: track lengths progress")
            #endif
            Task { await model.loadTimeListened(range: range) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .weatherDidUpdate)) { _ in
            #if DEBUG
            RedrawCounter.trigger("Artist page: weather update")
            #endif
            Task { await model.loadWeatherLean(range: range) }
        }
    }

    private func reloadForRange() {
        let current = range
        model.loadStats(range: current)
        Task { await model.loadTimeListened(range: current) }
        Task { await model.loadWeatherLean(range: current) }
    }

    private func refreshAfterSync() async {
        model.loadOldestScrobbleDate()
        let current = range
        model.loadStats(range: current)
        await model.loadYearlyTopRanks()
        await model.loadTimeListened(range: current)
    }
}
