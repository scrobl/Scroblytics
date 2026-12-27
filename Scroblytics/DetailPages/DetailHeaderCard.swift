import SwiftData
import SwiftUI

/// The top of the new Artist, Album and Track pages: artwork and identity, the trend line, the headline numbers, the page's own
/// facts, then (when given) tags, all in one card. The pages differ only in what they pass in.
struct DetailHeaderCard<Tags: View>: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(PlaysQueryRouter.self) private var playsQuery: PlaysQueryRouter?
    @State private var effectiveImageURL: String?
    @State private var artworkRefreshID = UUID()
    @State private var isShowingArtwork = false

    let entity: TopChartsEntity
    let name: String
    /// The artist under an album or track title; nil on an artist page.
    let subtitle: String?
    /// The album under a track's artist, when the track was reached through one.
    let tertiary: String?
    let imageURL: String?
    let stats: EntityStats?
    let errorMessage: String?
    let metric: TopChartsMetric
    var timeListenedSeconds: Int? = nil
    var yearlyTopRanks: [TopChartsEngine.YearlyRank] = []
    /// Tracks only: how its plays are spread over all of its history; the label and its numbers show when there is a clear pattern.
    var playPattern: PlayPatternStats? = nil
    /// Tracks only: makes the loved heart interactive.
    var onToggleLoved: (() -> Void)? = nil
    var isTogglingLoved = false
    /// Albums only: adds "Fix album match…" to the artwork's right-click menu.
    var onFixAlbumMatch: (() -> Void)? = nil
    /// Adds a pencil beside the title that opens "Correct Name…" (capitalization and spacing, shown on this Mac only).
    var onCorrectName: (() -> Void)? = nil
    /// The page's own facts, under the headline numbers.
    var facts: [DetailFact] = []
    /// A weather fact the page does not show but the Share card can include (a track's).
    var shareWeather: DetailFact? = nil
    /// The page's chosen period ("Last 12 months", "All time"); when given, the card carries a Share button that makes a card of this page.
    var sharePeriodLabel: String? = nil
    /// Whose plays the trend line counts; when given, a click on one of its points opens those plays in Query.
    var trendSubject: SparklineDrill.Subject? = nil
    @ViewBuilder var tags: () -> Tags

    var body: some View {
        #if DEBUG
        let _ = RedrawCounter.tick("Page header card")
        let _ = Self._logChanges()
        #endif
        VStack(alignment: .leading, spacing: 14) {
            header
            headlineFacts
            if facts.count > 1 { DetailFactGrid(facts: facts, reservesDetailLine: DetailFactGrid.reservesDetailLine(for: facts)) }
            milestones
            tagsArea
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                if sharePeriodLabel != nil {
                    ShareButton(card: { makeShareCard() }, isEnabled: stats != nil)
                }
                actionsButton
            }
            .padding(14)
        }
        .background {
            ColorWashView(imageURLs: [effectiveImageURL ?? imageURL].compactMap { $0 }, strength: 0.78)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.separator.opacity(0.45), lineWidth: 1)
        }
        .sheet(isPresented: $isShowingArtwork) {
            DetailArtworkPreviewSheet(
                name: name, imageURL: effectiveImageURL ?? imageURL,
                placeholderSystemName: imageTarget.kind == .artist ? "person.fill" : "music.note"
            )
        }
        .task(id: imageTarget) { reloadImage() }
        .onReceive(NotificationCenter.default.publisher(for: .imageDidChange)) { notification in
            guard let changedTarget = notification.object as? ImageTarget,
                  changedTarget == imageTarget || imageTarget.kind == .track else { return }
            reloadImage()
        }
    }

    // MARK: - Header

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            // The title takes the width it needs (up to a cap, then it wraps) and the trend takes all the rest.
            DetailHeaderRowLayout {
                artwork
                // No room kept for the corner buttons here: the trend line, never narrower than they are, is what lies under them.
                identity(cornerReserve: 0)
                sparkline
            }
            // Narrower: the trend goes under the title and takes the whole width left beside the artwork, however short the title is.
            HStack(alignment: .top, spacing: 14) {
                artwork
                VStack(alignment: .leading, spacing: 10) {
                    identity(cornerReserve: Self.cornerButtonsReserve(sharing: sharePeriodLabel != nil))
                    sparkline.frame(height: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 12) {
                artwork
                // Under the artwork, so well below the corner buttons: nothing to keep free.
                identity(cornerReserve: 0)
                sparkline.frame(height: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var sparkline: some View {
        if let stats, !stats.trend.isEmpty {
            if let range = stats.trendRange, let trendSubject, let playsQuery {
                let container = modelContext.container
                TrendSparkline(
                    buckets: stats.trend,
                    title: { SparklineDrill.label(bucketStart: $0.start, range: range) },
                    onSelect: { bucket in
                        Task {
                            if let drill = await SparklineDrill.load(trendSubject, bucketStart: bucket.start, range: range, container: container) {
                                playsQuery.show(drill)
                            }
                        }
                    }
                )
            } else {
                TrendSparkline(buckets: stats.trend)
            }
        } else {
            Color.clear
        }
    }

    /// `cornerReserve` is the width the title row leaves free on its right, for the layouts where it reaches the corner buttons.
    private func identity(cornerReserve: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The flag and the person's icons stand beside the name where all of it fits on one line with them; otherwise they get a
            // line of their own under it, so a long name never leaves them only a "…".
            ViewThatFits(in: .horizontal) {
                titleRow(marksBeside: true)
                VStack(alignment: .leading, spacing: 4) {
                    titleRow(marksBeside: false)
                    HStack(spacing: 8) { marks }
                }
            }
            .padding(.trailing, cornerReserve)
            if let subtitle {
                Text(subtitle).font(AppTypography.entitySubtitle).foregroundStyle(.secondary).lineLimit(2)
            }
            if let tertiary {
                Text(tertiary).font(AppTypography.entityTertiary).foregroundStyle(.tertiary).lineLimit(2)
            }
            let pattern = playPattern?.pattern
            if !yearlyTopRanks.isEmpty || pattern != nil {
                TagFlowLayout(spacing: 6) {
                    ForEach(yearlyTopRanks) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Image(systemName: "medal.fill").font(AppTypography.badge)
                            Text("#\(entry.rank)").font(AppTypography.badge)
                            Text("· \(String(entry.year))").font(AppTypography.supporting).opacity(0.75)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(Color.purple)
                        .background(Color.purple.opacity(0.15), in: Capsule())
                    }
                    if let pattern { PlayPatternChip(pattern: pattern) }
                }
                .padding(.top, 4)
            }
            if let playPattern, let pattern {
                Text(playPattern.explanation(for: pattern))
                    .font(AppTypography.supporting).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // Asks for a short line and wraps, so it neither narrows the trend nor changes which header layout fits.
                    .frame(idealWidth: 270, maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func titleRow(marksBeside: Bool) -> some View {
        HStack(spacing: 8) {
            Text(name).font(AppTypography.entityTitle).lineLimit(marksBeside ? 1 : 3)
            if let onCorrectName {
                Button(action: onCorrectName) { Image(systemName: "pencil").font(.system(size: 12)) }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Correct this name’s capitalization or spacing…")
                    .accessibilityLabel("Correct name")
            }
            PopularityMarker(entity: entity, name: name, artist: subtitle, font: .system(size: 13))
            if let onToggleLoved, let stats {
                lovedHeartButton(loved: stats.loved, action: onToggleLoved)
            }
            if marksBeside { marks }
        }
    }

    @ViewBuilder
    private var marks: some View {
        CustomItemIcons(entity: entity, name: name, artist: subtitle, font: AppTypography.entitySubtitle)
        if entity == .track {
            TrackFlaggedIndicator(artist: subtitle ?? "", track: name, font: AppTypography.entitySubtitle)
            TrackLibraryGapBadge(artist: subtitle ?? "", track: name, font: AppTypography.entitySubtitle)
        }
    }

    /// A card of what this header shows. Nil until the page's numbers have loaded.
    private func makeShareCard() -> ShareCard? {
        guard let sharePeriodLabel else { return nil }
        return ShareCards.profile(
            entity: entity, name: name,
            artist: entity == .artist ? nil : subtitle, album: entity == .track ? tertiary : nil,
            imageURL: effectiveImageURL ?? imageURL, periodLabel: sharePeriodLabel, stats: stats, metric: metric,
            timeListenedSeconds: timeListenedSeconds, facts: facts + (shareWeather.map { [$0] } ?? []), yearlyTopRanks: yearlyTopRanks
        )
    }

    private func lovedHeartButton(loved: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: loved ? "heart.fill" : "heart")
                .font(AppTypography.entitySubtitle)
                .foregroundStyle(loved ? Color.red : Color.secondary)
        }
        .buttonStyle(.plain)
        .disabled(isTogglingLoved || Connectivity.shared.isOffline)
        .help(Connectivity.shared.isOffline ? "Offline mode is on" : (loved ? "Unlove track" : "Love track"))
        .contextMenu {
            Button(loved ? "Unlove track" : "Love track", action: action)
        }
    }

    // MARK: - Artwork

    private var artwork: some View {
        Group {
            if canShowLargerArtwork {
                Button { isShowingArtwork = true } label: { artworkThumbnail }
                    .buttonStyle(.plain)
                    .help("View larger artwork")
                    .accessibilityLabel("View larger artwork for \(name)")
            } else {
                artworkThumbnail
            }
        }
        .entityContextMenu(
            target: imageTarget,
            currentImageURL: effectiveImageURL ?? imageURL,
            onFixAlbumMatch: onFixAlbumMatch,
            onImageRefreshed: { refreshedURL in
                effectiveImageURL = refreshedURL
                artworkRefreshID = UUID()
            },
            affordance: .corner()
        )
    }

    /// "…" beside Share: the same menu as right-clicking the artwork, for anyone who doesn't know that menu is there.
    private var actionsButton: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 13, weight: .semibold))
            .frame(width: 22, height: 17)
            .entityContextMenu(
                target: imageTarget,
                currentImageURL: effectiveImageURL ?? imageURL,
                onFixAlbumMatch: onFixAlbumMatch,
                onImageRefreshed: { refreshedURL in
                    effectiveImageURL = refreshedURL
                    artworkRefreshID = UUID()
                },
                affordance: .menuButton
            )
    }

    private var artworkThumbnail: some View {
        ArtworkImage(urlString: effectiveImageURL ?? imageURL, contentMode: .fill) {
            Color.clear.overlay {
                Image(systemName: imageTarget.kind == .artist ? "person.fill" : "music.note")
                    .font(.system(size: 36))
                    .foregroundStyle(.tertiary)
            }
        }
        .id(artworkRefreshID)
        .frame(width: Self.artworkSize, height: Self.artworkSize)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    static var artworkSize: CGFloat { 128 }
    /// How much of the title row the corner buttons take: Share (when the page has one) and the Actions button.
    static func cornerButtonsReserve(sharing: Bool) -> CGFloat { (sharing ? 96 + 8 : 0) + 40 }

    private var canShowLargerArtwork: Bool { (effectiveImageURL ?? imageURL) != nil }

    private func reloadImage() {
        effectiveImageURL = try? ImageResolutionEngine.effectiveImageURL(for: imageTarget, context: modelContext, fallbackURL: imageURL)
    }

    private var imageTarget: ImageTarget {
        switch entity {
        case .artist: ImageTarget(kind: .artist, artist: name, album: nil, track: nil)
        case .album: ImageTarget(kind: .album, artist: subtitle ?? "", album: name, track: nil)
        case .track: ImageTarget(kind: .track, artist: subtitle ?? "", album: tertiary, track: name)
        }
    }

    // MARK: - Headline numbers

    /// The numbers every page has. While the stats load, the tiles are there already, so nothing jumps.
    private var headlineFacts: some View {
        Group {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.secondary)
            } else {
                // The same height as the facts below, so every box on the card matches.
                // A lone extra fact (an artist's Weather) joins this row instead of sitting by itself on the next one.
                DetailFactGrid(
                    facts: Self.headline(stats: stats, metric: metric, timeListenedSeconds: timeListenedSeconds) + (facts.count == 1 ? facts : []),
                    reservesDetailLine: DetailFactGrid.reservesDetailLine(for: facts)
                )
            }
        }
    }

    static func headline(stats: EntityStats?, metric: TopChartsMetric, timeListenedSeconds: Int?) -> [DetailFact] {
        func date(_ value: Date?) -> String {
            value.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "—"
        }
        guard let stats else {
            return [
                DetailFact(id: "plays", label: metric == .scrobbles ? "Scrobbles" : "Time Listened", value: .loading, loadingText: "—"),
                DetailFact(id: "first", label: "First scrobble", value: .loading, loadingText: "—"),
                DetailFact(id: "last", label: "Last scrobble", value: .loading, loadingText: "—"),
                DetailFact(id: "every", label: "Play frequency", value: .loading, loadingText: "—"),
            ]
        }
        let primary: DetailFact.Value = metric == .scrobbles
            ? .text(stats.plays.formatted())
            : (timeListenedSeconds.map { .text(DurationEngine.formatTimeListened($0)) } ?? .loading)
        return [
            DetailFact(id: "plays", label: metric == .scrobbles ? "Scrobbles" : "Time Listened", value: primary, loadingText: "—"),
            DetailFact(id: "first", label: "First scrobble", value: .text(date(stats.firstScrobble))),
            DetailFact(id: "last", label: "Last scrobble", value: .text(date(stats.lastScrobble))),
            DetailFact(id: "every", label: "Play frequency", value: .text(playFrequency(stats.averageDaysBetweenPlays))),
        ]
    }

    /// An average gap between plays, in words.
    static func playFrequency(_ averageDays: Double?) -> String {
        guard let averageDays else { return "—" }
        if averageDays < 1 { return "several a day" }
        let days = averageDays < 10 ? String(format: "%.1f", averageDays) : "\(Int(averageDays.rounded()))"
        return "every \(days) days"
    }

    // MARK: - Milestones

    @ViewBuilder
    private var milestones: some View {
        if let stats, !stats.milestones.achieved.isEmpty || stats.milestones.upcoming != nil {
            VStack(alignment: .leading, spacing: 6) {
                if !stats.milestones.achieved.isEmpty {
                    TagFlowLayout(spacing: 6) {
                        ForEach(Array(stats.milestones.achieved.enumerated()), id: \.offset) { _, milestone in
                            milestoneBadge(milestone)
                        }
                    }
                }
                if let upcoming = stats.milestones.upcoming {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Self.nextMilestoneText(remaining: upcoming.remaining, next: upcoming.next))
                            .font(AppTypography.supporting).foregroundStyle(.secondary)
                        if let eta = MilestoneFormatting.formatEtaDays(upcoming.etaDays) {
                            Text("· \(eta)").font(AppTypography.supporting).foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
    }

    private func milestoneBadge(_ m: (milestone: Int, achievedAt: Date, firstAt: Date)) -> some View {
        let color = MilestoneFormatting.milestoneColor(m.milestone)
        let elapsedDays = m.achievedAt.timeIntervalSince(m.firstAt) / 86400
        // One baseline for the number and the date, whatever their sizes, so the text sits level inside the pill.
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "trophy.fill").font(AppTypography.badge)
            Text(MilestoneFormatting.formatMilestone(m.milestone)).font(AppTypography.badge)
            Text("· \(m.achievedAt.formatted(date: .abbreviated, time: .omitted)) (\(MilestoneFormatting.formatElapsedDays(elapsedDays)))")
                .font(AppTypography.supporting).opacity(0.75)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.15), in: Capsule())
        .overlay(Capsule().stroke(MilestoneFormatting.isPrestigeMilestone(m.milestone) ? Color.accentColor : .clear, lineWidth: 1))
    }

    /// "Next milestone: 186 to 500": how many more plays reach the next round number.
    static func nextMilestoneText(remaining: Int, next: Int) -> String {
        "Next milestone: \(remaining) to \(MilestoneFormatting.formatMilestone(next))"
    }

    // MARK: - Tags

    @ViewBuilder
    private var tagsArea: some View {
        if Tags.self != EmptyView.self {
            Divider().opacity(0.6)
            tags()
        }
    }
}

extension DetailHeaderCard where Tags == EmptyView {
    init(
        entity: TopChartsEntity, name: String, subtitle: String?, tertiary: String?, imageURL: String?, stats: EntityStats?,
        errorMessage: String?, metric: TopChartsMetric, timeListenedSeconds: Int? = nil, yearlyTopRanks: [TopChartsEngine.YearlyRank] = [],
        onToggleLoved: (() -> Void)? = nil, isTogglingLoved: Bool = false, onFixAlbumMatch: (() -> Void)? = nil, facts: [DetailFact] = [],
        sharePeriodLabel: String? = nil
    ) {
        self.init(
            entity: entity, name: name, subtitle: subtitle, tertiary: tertiary, imageURL: imageURL, stats: stats, errorMessage: errorMessage,
            metric: metric, timeListenedSeconds: timeListenedSeconds, yearlyTopRanks: yearlyTopRanks, onToggleLoved: onToggleLoved,
            isTogglingLoved: isTogglingLoved, onFixAlbumMatch: onFixAlbumMatch, facts: facts, sharePeriodLabel: sharePeriodLabel, tags: { EmptyView() }
        )
    }
}

/// The larger artwork, opened from the header.
struct DetailArtworkPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let name: String
    let imageURL: String?
    let placeholderSystemName: String

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(name).font(.headline).lineLimit(1)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ArtworkImage(urlString: imageURL, contentMode: .fit) {
                Color.clear.overlay {
                    Image(systemName: placeholderSystemName).font(.system(size: 72)).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 560, height: 560)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("Artwork for \(name)")
        }
        .padding(20)
    }
}


/// The wide header row: artwork, title block, trend. The title block gets its natural width, at most `identityCap`, and never so much
/// that the trend falls under `sparklineMinimum`; the trend takes everything left and sits on the artwork's bottom edge.
struct DetailHeaderRowLayout: Layout {
    var spacing: CGFloat = 18
    var identityCap: CGFloat = 460
    var sparklineMinimum: CGFloat = 160
    var sparklineHeight: CGFloat = 72
    /// How wide the row would like to be with nothing else to say: enough for a decent trend.
    private let sparklinePreferred: CGFloat = 220

    private func identityWidth(rowWidth: CGFloat, artWidth: CGFloat, ideal: CGFloat) -> CGFloat {
        max(0, min(ideal, rowWidth - artWidth - 2 * spacing - sparklineMinimum))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let art = subviews[0].sizeThatFits(.unspecified)
        let ideal = min(subviews[1].sizeThatFits(.unspecified).width, identityCap)
        let width = proposal.width ?? (art.width + spacing + ideal + spacing + sparklinePreferred)
        let identityHeight = subviews[1].sizeThatFits(ProposedViewSize(width: identityWidth(rowWidth: width, artWidth: art.width, ideal: ideal), height: nil)).height
        return CGSize(width: width, height: max(art.height, identityHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let art = subviews[0].sizeThatFits(.unspecified)
        let ideal = min(subviews[1].sizeThatFits(.unspecified).width, identityCap)
        let width = identityWidth(rowWidth: bounds.width, artWidth: art.width, ideal: ideal)
        let identityHeight = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let rowHeight = max(art.height, identityHeight)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(art))
        let identityX = bounds.minX + art.width + spacing
        subviews[1].place(at: CGPoint(x: identityX, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: identityHeight))
        let sparklineX = identityX + width + spacing
        subviews[2].place(
            at: CGPoint(x: sparklineX, y: bounds.minY + rowHeight - sparklineHeight), anchor: .topLeading,
            proposal: ProposedViewSize(width: max(0, bounds.maxX - sparklineX), height: sparklineHeight)
        )
    }
}
