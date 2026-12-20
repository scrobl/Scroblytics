import SwiftUI

extension CalendarEngine {
    /// The Query that lists one local day's plays: the same as clicking that day on Overview's streak strip.
    static func queryDrill(for day: Date, calendar: Calendar = AppCalendars.listening) -> (spec: QuerySpec, detail: String)? {
        guard let drill = OverviewDrill.day(key: ListeningStreakEngine.dayKey(day, calendar: calendar), calendar: calendar) else { return nil }
        return (drill.spec, drill.detail)
    }

    /// "8:02 PM – 9:14 PM, 1 h 12 min, 18 plays".
    static func sessionText(_ session: CalendarSession) -> String {
        let times = "\(session.start.formatted(date: .omitted, time: .shortened)) – \(session.end.formatted(date: .omitted, time: .shortened))"
        return "\(times), \(durationText(session.seconds)), \(session.plays.formatted()) \(session.plays == 1 ? "play" : "plays")"
    }
}

/// The selected day of the calendar: its totals, what made it stand out, its most played artists, albums and tracks (each opens its
/// page), and a button that opens the day in Query.
struct CalendarDayPanel: View {
    let date: Date?
    let day: CalendarDay?
    let metric: TopChartsMetric
    let openQuery: ((QuerySpec, String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let date {
                header(date)
                if let day {
                    stats(day)
                    if !day.highlights.isEmpty { highlights(day) }
                    topSection("Top artists", day.topArtists)
                    topSection("Top albums", day.topAlbums)
                    if (day.topTracks.first?.playcount ?? 0) > 1 || metric == .timeListened {
                        topSection("Top tracks", day.topTracks)
                    } else if !day.topTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Top tracks").font(AppTypography.metadata.weight(.semibold)).foregroundStyle(.secondary)
                            Text("Every track was played once.").font(AppTypography.metadata).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No plays on this day.").font(AppTypography.metadata).foregroundStyle(.secondary)
                }
            } else {
                Text("Click a day to see what you played.")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func header(_ date: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(date.formatted(.dateTime.weekday(.wide))).font(AppTypography.metadata).foregroundStyle(.secondary)
                Text(date.formatted(.dateTime.month(.wide).day().year())).font(AppTypography.sectionTitle)
            }
            Spacer(minLength: 8)
            if day != nil, let openQuery, let drill = CalendarEngine.queryDrill(for: date) {
                Button("Open in Query", systemImage: "magnifyingglass") { openQuery(drill.spec, drill.detail) }
                    .controlSize(.small)
                    .help("List this day's plays in Query")
            }
        }
    }

    private func stats(_ day: CalendarDay) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            statRow("Plays", day.plays.formatted())
            if metric == .timeListened { statRow("Time listened", DurationEngine.formatTimeListened(day.value)) }
            statRow("Artists", day.artists.formatted())
            statRow("Albums", day.albums.formatted())
            statRow("Tracks", day.tracks.formatted())
            statRow("First play", day.firstPlay.formatted(date: .omitted, time: .shortened))
            statRow("Last play", day.lastPlay.formatted(date: .omitted, time: .shortened))
            if let session = day.longestSession, session.plays > 1 {
                statRow("Longest session", CalendarEngine.sessionText(session))
            }
        }
        .font(AppTypography.metadata)
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func highlights(_ day: CalendarDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Highlights").font(AppTypography.metadata.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Array(day.highlights.enumerated()), id: \.offset) { _, highlight in
                link(for: highlight) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: highlight.kind.symbol)
                            .frame(width: 16)
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(highlight.title).font(AppTypography.metadata).foregroundStyle(.primary).lineLimit(2)
                            Text(highlight.detail).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func link<Content: View>(for highlight: CalendarHighlight, @ViewBuilder content: () -> Content) -> some View {
        switch (highlight.entity, highlight.artist) {
        case (.artist?, let artist?):
            NavigationLink(value: ArtistIdentity(name: artist, imageURL: nil)) { content() }.buttonStyle(.plain).drillDownHighlight()
        case (.album?, let artist?):
            NavigationLink(value: AlbumIdentity(artist: artist, name: highlight.name ?? "", imageURL: nil)) { content() }.buttonStyle(.plain).drillDownHighlight()
        case (.track?, let artist?):
            NavigationLink(value: TrackIdentity(artist: artist, name: highlight.name ?? "", album: nil, imageURL: nil)) { content() }.buttonStyle(.plain).drillDownHighlight()
        default:
            content()
        }
    }

    @ViewBuilder
    private func topSection(_ title: String, _ items: [TimelineTopItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(AppTypography.metadata.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    CalendarTopRow(item: item, metric: metric)
                }
            }
        }
    }
}

/// One of a day's most played artists, albums or tracks: opens its page, with the usual right-click menu.
private struct CalendarTopRow: View {
    let item: TimelineTopItem
    let metric: TopChartsMetric

    private var valueText: String {
        if metric == .timeListened { return DurationEngine.formatTimeListened(item.timeListenedSeconds ?? 0) }
        return "\(item.playcount.formatted()) \(item.playcount == 1 ? "play" : "plays")"
    }

    private var imageTarget: ImageTarget {
        switch item.entity {
        case .artist: ImageTarget(kind: .artist, artist: item.name, album: nil, track: nil)
        case .album: ImageTarget(kind: .album, artist: item.artist ?? "", album: item.name, track: nil)
        case .track: ImageTarget(kind: .track, artist: item.artist ?? "", album: item.album, track: item.name)
        }
    }

    var body: some View {
        link {
            HStack(spacing: 8) {
                EntityThumbnail(url: item.imageURL, entity: item.entity)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 3) {
                        Text(item.name).font(AppTypography.metadata).lineLimit(1)
                        TrackLovedIndicator(artist: item.artist ?? "", track: item.name, initialValue: item.loved,
                                            font: AppTypography.denseBadge, enabled: item.entity == .track)
                        CustomItemIcons(entity: item.entity, name: item.name, artist: item.artist, font: AppTypography.denseBadge)
                    }
                    if let artist = item.artist {
                        Text(artist).font(AppTypography.denseBadge).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text(valueText).font(AppTypography.metadata.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .drillDownHighlight()
        .entityContextMenu(target: imageTarget, currentImageURL: item.imageURL)
    }

    @ViewBuilder
    private func link<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        switch item.entity {
        case .artist: NavigationLink(value: ArtistIdentity(name: item.name, imageURL: item.imageURL)) { content() }
        case .album: NavigationLink(value: AlbumIdentity(artist: item.artist ?? "", name: item.name, imageURL: item.imageURL)) { content() }
        case .track: NavigationLink(value: TrackIdentity(artist: item.artist ?? "", name: item.name, album: item.album, imageURL: item.imageURL)) { content() }
        }
    }
}
