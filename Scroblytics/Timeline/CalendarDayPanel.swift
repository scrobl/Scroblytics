import CoreImage
import ImageIO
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

/// The selected day of the calendar: where it was spent and its weather, its totals, what made it stand out, its most played artists,
/// albums and tracks (each opens its page), the same date in earlier years, and buttons that open the day in Query and share it.
struct CalendarDayPanel: View {
    /// The Query tool's own symbol (the magnifying glass means Search).
    static let querySymbol = ToolDescriptor.all.first { $0.id == .query }?.systemImage ?? "line.3.horizontal.decrease.circle"

    @Environment(\.colorScheme) private var colorScheme
    let date: Date?
    let day: CalendarDay?
    var context: CalendarDayContext = .empty
    var unit: TemperatureUnit = .celsius
    let metric: TopChartsMetric
    let openQuery: ((QuerySpec, String) -> Void)?
    /// Selects another day (an earlier year's date under "On this day").
    var selectDay: ((Date) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let date {
                hero(date)
                VStack(alignment: .leading, spacing: 22) {
                    if let day {
                        throughTheDay(day)
                        if !day.highlights.isEmpty { highlights(day) }
                        // Anything with one play is left out: it would only be the first of many tied.
                        topSection("Top artists", symbol: "music.mic", day.repeatedArtists,
                                   ifEmpty: day.topArtists.isEmpty ? nil : "Every artist was played once.")
                        topSection("Top albums", symbol: "square.stack", day.repeatedAlbums,
                                   ifEmpty: day.topAlbums.isEmpty ? nil : "Every album was played once.")
                        topSection("Top tracks", symbol: "music.note", day.repeatedTracks,
                                   ifEmpty: day.topTracks.isEmpty ? nil : "Every track was played once.")
                    } else {
                        Text("No plays on this day.").font(AppTypography.metadata).foregroundStyle(.secondary)
                    }
                    if !context.pastYears.isEmpty { pastYears }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
            } else {
                Text("Click a day to see what you played.")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .padding(date == nil ? 14 : 0)
        .padding(.bottom, date == nil ? 0 : 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// The top of the panel: the day's top album as a large cover over a blurred copy of itself, the date in large type, where it was
    /// spent and its weather, the totals as labelled figures, and the buttons.
    private func hero(_ date: Date) -> some View {
        let album = day?.topAlbums.first
        let onArt = album?.imageURL != nil
        // Its cover is always shown, but it is only called the most played when it had more than one play.
        let isMostPlayed = (album?.playcount ?? 0) > 1
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let album {
                    NavigationLink(value: AlbumIdentity(artist: album.artist ?? "", name: album.name, imageURL: album.imageURL)) {
                        EntityThumbnail(url: album.imageURL, entity: .album)
                            .frame(width: 92, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                    }
                    .buttonStyle(.plain)
                    .help("\(isMostPlayed ? "Most played album: " : "")\(album.name)\(album.artist.map { " by \($0)" } ?? "")")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.weekday(.wide)).uppercased())
                        .font(.system(size: 11, weight: .semibold)).tracking(1.2)
                        .foregroundStyle(onArt ? Color.white.opacity(0.75) : Color.secondary)
                    Text(date.formatted(.dateTime.month(.wide).day()))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(onArt ? Color.white : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(date.formatted(.dateTime.year()))
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(onArt ? Color.white.opacity(0.75) : Color.secondary)
                    if let album, isMostPlayed {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Most played: \(album.name)")
                                .foregroundStyle(onArt ? Color.white.opacity(0.7) : Color.secondary)
                                .lineLimit(1)
                            Text(metric == .timeListened ? "\(album.amountText(metric: metric)) · \(album.playsText)" : album.playsText)
                                .fontWeight(.semibold).monospacedDigit()
                                .foregroundStyle(onArt ? Color.white.opacity(0.9) : Color.primary)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.top, 4)
                    }
                }
                Spacer(minLength: 0)
            }
            surroundings(onArt: onArt)
            if let day { totals(day, onArt: onArt) }
            if let day { buttons(date, day: day) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if let url = album?.imageURL {
                BlurredCoverBackdrop(url: url)
                    .overlay(LinearGradient(colors: [.black.opacity(0.3), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            } else {
                Color.accentColor.opacity(0.12)
            }
        }
        .clipped()
        // Text over a cover is always light; without one the header follows the window’s appearance.
        .environment(\.colorScheme, onArt ? .dark : colorScheme)
    }

    /// The day's totals, each a big number with what it counts under it.
    private func totals(_ day: CalendarDay, onArt: Bool) -> some View {
        var figures: [(String, String)] = [(day.plays.formatted(), day.plays == 1 ? "play" : "plays")]
        if metric == .timeListened { figures.insert((CalendarGridLayout.compactDuration(day.value), "listened"), at: 0) }
        figures += [(day.artists.formatted(), day.artists == 1 ? "artist" : "artists"), (day.albums.formatted(), day.albums == 1 ? "album" : "albums"),
                    (day.tracks.formatted(), day.tracks == 1 ? "track" : "tracks")]
        return HStack(spacing: 6) {
            ForEach(Array(figures.prefix(4).enumerated()), id: \.offset) { _, figure in
                VStack(spacing: 0) {
                    Text(figure.0).font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                    Text(figure.1).font(.system(size: 10, weight: .medium)).opacity(0.7)
                }
                .foregroundStyle(onArt ? Color.white : Color.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(.white.opacity(onArt ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .background(Color.primary.opacity(onArt ? 0 : 0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ date: Date, day: CalendarDay) -> some View {
        HStack(spacing: 6) {
            if let openQuery, let drill = CalendarEngine.queryDrill(for: date) {
                Button("Open in Query", systemImage: Self.querySymbol) { openQuery(drill.spec, drill.detail) }
                    .help("List this day's plays in Query")
            }
            ShareButton(card: { [context, unit, metric] in
                ShareCards.calendarDay(day, context: context, unit: unit, metric: metric)
            })
            Spacer(minLength: 0)
        }
        .controlSize(.small)
    }

    /// Where the day was spent and its weather, when known.
    @ViewBuilder
    private func surroundings(onArt: Bool) -> some View {
        if context.trip != nil || context.weather != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let trip = context.trip {
                    Label("\(trip.place) · \(trip.detail)", systemImage: CalendarDayContext.awaySymbol)
                }
                if let weather = context.weather {
                    Label(weather.text(unit: unit), systemImage: weather.condition?.symbolName ?? "thermometer.medium")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(onArt ? Color.white.opacity(0.85) : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The same date in earlier years: plays, the top artist, and the artists and albums first played that day. Each year opens that day.
    private var pastYears: some View {
        CalendarPanelSection("On this day", symbol: "calendar.badge.clock", spacing: 0) {
            ForEach(Array(context.pastYears.enumerated()), id: \.element.date) { index, past in
                if index > 0 { Divider().padding(.vertical, 8) }
                Button {
                    selectDay?(past.date)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(past.date.formatted(.dateTime.year()))
                                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                            Text(past.label).font(AppTypography.denseBadge).foregroundStyle(.secondary)
                        }
                        .frame(width: 70, alignment: .leading)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(past.plays.formatted()) \(past.plays == 1 ? "play" : "plays")")
                                .font(AppTypography.metadata.weight(.semibold).monospacedDigit())
                            if let top = past.topArtist {
                                Text("Top artist: \(top)").foregroundStyle(.secondary).lineLimit(1)
                            }
                            ForEach(Array(past.firsts.prefix(3).enumerated()), id: \.offset) { _, first in
                                Label(first.title, systemImage: first.kind.symbol).foregroundStyle(.secondary).lineLimit(1)
                            }
                            if past.firsts.count > 3 {
                                Text("and \(past.firsts.count - 3) more first plays").foregroundStyle(.secondary)
                            }
                        }
                        .font(AppTypography.metadata)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                            .padding(.top, 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .drillDownHighlight()
                .help("Show \(past.date.formatted(.dateTime.month(.wide).day().year()))")
            }
        }
    }

    /// When the day's listening happened: plays (or time) in each hour as bars, the busiest hour named, then the first and last
    /// play and the longest session as small labelled tiles.
    private func throughTheDay(_ day: CalendarDay) -> some View {
        let hours = day.hourly.count == 24 ? day.hourly : Array(repeating: 0, count: 24)
        let most = hours.max() ?? 0
        let peak = most > 0 ? hours.firstIndex(of: most) : nil
        return CalendarPanelSection("Through the day", symbol: "sun.horizon", spacing: 10) {
            if let peak {
                let amount = metric == .timeListened ? DurationEngine.formatTimeListened(most) : "\(most.formatted()) \(most == 1 ? "play" : "plays")"
                (Text("Busiest hour ").foregroundStyle(.secondary) + Text("\(ShareDayDetail.hourLabel(peak)) · \(amount)").fontWeight(.semibold))
                    .font(AppTypography.metadata)
            }
            VStack(spacing: 3) {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(0..<24, id: \.self) { hour in
                        let value = hours[hour]
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(value == 0 ? AnyShapeStyle(Color.primary.opacity(0.1))
                                  : AnyShapeStyle(HeatColorScale.hourColor(hour).opacity(hour == peak ? 1 : 0.55)))
                            .frame(height: value == 0 ? 2 : max(3, 46 * CGFloat(value) / CGFloat(max(most, 1))))
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 46, alignment: .bottom)
                HStack(spacing: 0) {
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(ShareDayDetail.hourLabel(hour)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 9, weight: .medium)).foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(peak.map { "Plays by hour. Busiest hour \(ShareDayDetail.hourLabel($0))." } ?? "Plays by hour")
            HStack(alignment: .top, spacing: 6) {
                timeTile("First play", symbol: "sunrise", value: day.firstPlay.formatted(date: .omitted, time: .shortened), caption: nil)
                timeTile("Last play", symbol: "moon.stars", value: day.lastPlay.formatted(date: .omitted, time: .shortened), caption: nil)
            }
            if let session = day.longestSession, session.plays > 1 {
                timeTile("Longest session", symbol: "headphones", value: CalendarEngine.durationText(session.seconds),
                         caption: "\(session.plays.formatted()) plays, \(session.start.formatted(date: .omitted, time: .shortened)) – \(session.end.formatted(date: .omitted, time: .shortened))")
                    .help(CalendarEngine.sessionText(session))
            }
            if metric == .timeListened {
                Label("\(DurationEngine.formatTimeListened(day.value)) listened", systemImage: "timer")
                    .font(AppTypography.metadata).foregroundStyle(.secondary)
            }
        }
    }

    private func timeTile(_ label: String, symbol: String, value: String, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(label, systemImage: symbol)
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
            if let caption {
                Text(caption).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func highlights(_ day: CalendarDay) -> some View {
        CalendarPanelSection("Highlights", symbol: "highlighter", spacing: 10) {
            ForEach(Array(day.highlights.enumerated()), id: \.offset) { _, highlight in
                link(for: highlight) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: highlight.kind.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Color.accentColor.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(highlight.title).font(AppTypography.metadata.weight(.semibold)).foregroundStyle(.primary).lineLimit(2)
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
    private func topSection(_ title: String, symbol: String, _ items: [TimelineTopItem], ifEmpty: String?) -> some View {
        if items.isEmpty {
            if let ifEmpty {
                CalendarPanelSection(title, symbol: symbol) {
                    Text(ifEmpty).font(AppTypography.metadata).foregroundStyle(.secondary)
                }
            }
        } else {
            let most = items.map { metric == .timeListened ? ($0.timeListenedSeconds ?? 0) : $0.playcount }.max() ?? 0
            CalendarPanelSection(title, symbol: symbol, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    CalendarTopRow(item: item, metric: metric, most: most)
                }
            }
        }
    }
}

/// One of a day's most played artists, albums or tracks: opens its page, with the usual right-click menu.
private struct CalendarTopRow: View {
    let item: TimelineTopItem
    let metric: TopChartsMetric
    /// The section's largest value, so the bar under each name reads against the day's leader.
    var most: Int = 0

    private var share: CGFloat {
        let value = metric == .timeListened ? (item.timeListenedSeconds ?? 0) : item.playcount
        return most > 0 ? CGFloat(value) / CGFloat(most) : 0
    }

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
            HStack(spacing: 10) {
                EntityThumbnail(url: item.imageURL, entity: item.entity)
                    .frame(width: 38, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: item.entity == .artist ? 19 : 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 3) {
                        Text(item.name).font(AppTypography.metadata).lineLimit(1)
                        TrackLovedIndicator(artist: item.artist ?? "", track: item.name, initialValue: item.loved,
                                            font: AppTypography.denseBadge, enabled: item.entity == .track)
                        CustomItemIcons(entity: item.entity, name: item.name, artist: item.artist, font: AppTypography.denseBadge)
                    }
                    if let artist = item.artist {
                        Text(artist).font(AppTypography.denseBadge).foregroundStyle(.secondary).lineLimit(1)
                    }
                    GeometryReader { proxy in
                        Capsule().fill(Color.accentColor.opacity(0.55))
                            .frame(width: max(3, proxy.size.width * share))
                    }
                    .frame(height: 3)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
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

/// A section of the day panel: an accent-coloured heading with its symbol, over a softly tinted card holding the content.
private struct CalendarPanelSection<Content: View>: View {
    let title: String
    let symbol: String
    var spacing: CGFloat = 6
    @ViewBuilder let content: Content

    init(_ title: String, symbol: String, spacing: CGFloat = 6, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(title.uppercased()).tracking(1.1)
            } icon: {
                Image(systemName: symbol)
            }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(Color.accentColor)
            .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: spacing) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// A cover softened into a wash of its colours, behind the day panel's header: made once as a small picture (a tiny copy of the cover,
/// blurred and a little more saturated), so it costs nothing to draw and looks the same in every kind of rendering.
struct BlurredCoverBackdrop: View {
    let url: String
    @State private var picture: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .clipped()
        .task(id: url) {
            let made = await Task.detached(priority: .utility) { [url] in Self.make(url) }.value
            withAnimation(.easeOut(duration: 0.2)) { picture = made }
        }
    }

    /// nil for a picture that isn't saved on this Mac (the header then stays dark).
    nonisolated static func make(_ string: String) -> CGImage? {
        guard let url = URL(string: string), url.isFileURL,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 64,
              ] as CFDictionary) else { return nil }
        let extent = CGRect(x: 0, y: 0, width: small.width, height: small.height)
        let softened = CIImage(cgImage: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 5)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35])
            .cropped(to: extent)
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(softened, from: extent)
    }
}
