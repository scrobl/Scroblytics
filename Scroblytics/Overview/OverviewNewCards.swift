import SwiftUI

/// A percentage of a card's total, "<1%" rather than "0%" for a part that is there.
enum OverviewShare {
    static func text(_ part: Int, of total: Int) -> String {
        guard total > 0, part > 0 else { return "0%" }
        let percent = Int((Double(part) / Double(total) * 100).rounded())
        return percent < 1 ? "<1%" : "\(min(percent, 100))%"
    }
}

// MARK: - Where your music is from

struct WhereFromCard: View {
    /// Nil until worked out.
    let result: OriginMapResult?
    let onOpen: () -> Void
    let onSelectCountry: (String) -> Void

    private static let rows = 5

    var body: some View {
        OverviewCardContainer(title: "Where Your Music Is From", systemImage: "globe", onOpen: onOpen) {
            if let result, !result.countries.isEmpty {
                VStack(spacing: 6) {
                    ForEach(result.countries.prefix(Self.rows)) { country in
                        Button { onSelectCountry(country.name) } label: {
                            HStack(spacing: 8) {
                                Text(CountryNames.flag(forCode: country.code))
                                Text(country.name).font(AppTypography.contentTitle).lineLimit(1)
                                Text("\(country.artists) \(country.artists == 1 ? "artist" : "artists")")
                                    .font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 4)
                                OverviewValueChip(text: OverviewShare.text(country.weight, of: result.total))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .drillDownHighlight()
                        .help("Open the artists from \(country.name) in Query")
                    }
                    if result.unmapped > 0 {
                        Text("\(OverviewShare.text(result.unmapped, of: result.total)) of the period isn’t placed")
                            .font(AppTypography.metadata).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                OverviewEmptyText(Self.emptyMessage(result))
            }
        }
    }

    /// Why there is no country to show.
    nonisolated static func emptyMessage(_ result: OriginMapResult?) -> String {
        guard let result, result.total > 0 else { return "No plays in this period." }
        if (result.notOnMap[.lookupsOff] ?? 0) > 0 { return "Looking up artist origins is switched off in Settings." }
        return "No origins known yet for this period’s artists."
    }
}

// MARK: - Passport

struct PassportCard: View {
    /// Nil until worked out.
    let result: CountryPassportResult?
    let onOpen: () -> Void
    let onSelectCountry: (String) -> Void

    private static let rows = 3

    var body: some View {
        OverviewCardContainer(title: "Passport", systemImage: "book.closed.fill", onOpen: onOpen) {
            if let result, result.countryCount > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(result.countryCount.formatted()).font(.system(size: 28, weight: .bold)).monospacedDigit()
                        Text(result.countryCount == 1 ? "country" : "countries").font(AppTypography.contentTitle)
                        Spacer(minLength: 4)
                        if let next = result.nextStep {
                            OverviewValueChip(text: "\(next - result.countryCount) more for \(next)")
                        }
                    }
                    ForEach(result.stamps.suffix(Self.rows).reversed()) { stamp in
                        Button { onSelectCountry(stamp.name) } label: {
                            HStack(spacing: 8) {
                                Text(CountryNames.flag(forCode: stamp.code))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(stamp.name).font(AppTypography.contentTitle).lineLimit(1)
                                    // A long name is cut short, never the date after it.
                                    HStack(spacing: 0) {
                                        Text(stamp.firstArtist).lineLimit(1)
                                        Text(" · \(stamp.firstHeard.formatted(.dateTime.month(.abbreviated).year()))").lineLimit(1).fixedSize()
                                    }
                                    .font(AppTypography.metadata).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .drillDownHighlight()
                        .help("Open the artists from \(stamp.name) in Query")
                    }
                }
            } else {
                OverviewEmptyText("No countries yet: they appear as artist origins are looked up.")
            }
        }
    }
}

// MARK: - Release anniversaries

struct ReleaseAnniversariesCard: View {
    /// The ones shown, already drawn from this week's.
    let entries: [ReleaseAnniversary]
    /// How many there are this week in all.
    let total: Int
    let onOpen: () -> Void

    var body: some View {
        OverviewCardContainer(title: "Release Anniversaries", systemImage: "birthday.cake", onOpen: onOpen) {
            if entries.isEmpty {
                OverviewEmptyText("No album you play came out this week, going by the release dates known so far.")
            } else {
                VStack(spacing: 8) {
                    ForEach(entries) { entry in
                        NavigationLink(value: AlbumIdentity(artist: entry.artist, name: entry.album, imageURL: entry.imageURL)) {
                            HStack(spacing: 10) {
                                OverviewThumbnail(url: entry.imageURL)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(entry.album).font(AppTypography.contentTitle).lineLimit(1)
                                        CustomItemIcons(album: entry.album, artist: entry.artist, font: AppTypography.metadata)
                                    }
                                    Text(entry.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                                    Text(entry.isToday ? "Today" : entry.day.formatted(.dateTime.weekday(.wide)))
                                        .font(AppTypography.metadata).foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 4)
                                OverviewValueChip(text: "\(entry.years) \(entry.years == 1 ? "year" : "years")")
                            }
                            .drillDownLabel()
                        }
                        .drillDownHighlight()
                        .entityContextMenu(
                            target: ImageTarget(kind: .album, artist: entry.artist, album: entry.album, track: nil),
                            currentImageURL: entry.imageURL
                        )
                    }
                    if total > entries.count {
                        Text("\(total - entries.count) more this week")
                            .font(AppTypography.metadata).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

// MARK: - New in your library

struct NewInLibraryCard: View {
    let entries: [NewLibraryAlbum]
    /// When the Apple Music library was read; nil when it never has been.
    let readAt: Date?
    let onOpen: () -> Void

    private static let rows = 3

    var body: some View {
        OverviewCardContainer(title: "New in Your Library", systemImage: "tray.and.arrow.down.fill", onOpen: onOpen) {
            if let readAt {
                if entries.isEmpty {
                    OverviewEmptyText("No barely played album was added in the last \(NewInLibraryEngine.days) days.")
                } else {
                    VStack(spacing: 8) {
                        ForEach(entries.prefix(Self.rows)) { entry in row(entry) }
                        Text(footnote(readAt))
                            .font(AppTypography.metadata).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                OverviewEmptyText("Turn on Apple Music library details in Settings › Sync to see this.")
            }
        }
    }

    private func footnote(_ readAt: Date) -> String {
        let read = "Library read \(readAt.formatted(date: .abbreviated, time: .omitted))"
        return entries.count > Self.rows ? "\(entries.count - Self.rows) more · \(read)" : read
    }

    /// A played album opens its page; one never played has none to show yet, so it opens in the Music app.
    @ViewBuilder
    private func row(_ entry: NewLibraryAlbum) -> some View {
        if let played = entry.played {
            NavigationLink(value: AlbumIdentity(artist: played.artist, name: played.album, imageURL: entry.imageURL)) { label(entry) }
                .drillDownHighlight()
                .entityContextMenu(
                    target: ImageTarget(kind: .album, artist: played.artist, album: played.album, track: nil),
                    currentImageURL: entry.imageURL
                )
        } else {
            Button { NewLibraryAlbumActions.openInMusic(entry) } label: { label(entry, help: NewLibraryAlbumActions.musicHelp) }
                .buttonStyle(.plain)
                .disabled(Connectivity.shared.isOffline)
                .drillDownHighlight()
                .contextMenu { NewLibraryAlbumActions.musicButton(entry) }
        }
    }

    /// `help` goes on the texts, not on the whole row: a tooltip on the row would replace those of the album's icons.
    private func label(_ entry: NewLibraryAlbum, help: String = "") -> some View {
        HStack(spacing: 10) {
            OverviewThumbnail(url: entry.imageURL)
                .frame(width: 48, height: 48)
                .help(help)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.album).font(AppTypography.contentTitle).lineLimit(1).help(help)
                    CustomItemIcons(album: entry.album, artist: entry.artist, font: AppTypography.metadata)
                }
                Text(entry.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1).help(help)
                Text("Added \(entry.added.formatted(date: .abbreviated, time: .omitted))")
                    .font(AppTypography.metadata).foregroundStyle(.tertiary).lineLimit(1).help(help)
            }
            Spacer(minLength: 4)
            OverviewValueChip(text: entry.plays == 0 ? "Not played" : "\(entry.plays) \(entry.plays == 1 ? "play" : "plays")")
        }
        .drillDownLabel()
    }
}

/// What can be done with an album that has no page yet: open it in the Music app.
@MainActor
enum NewLibraryAlbumActions {
    static var musicHelp: String {
        Connectivity.shared.isOffline ? "Offline mode is on. Go online to open this in Apple Music." : "Open this album in the Music app"
    }

    static func openInMusic(_ album: NewLibraryAlbum) {
        guard !Connectivity.shared.isOffline else { return }
        Task { await AppleMusicLinks.open(kind: .album, artist: album.artist, album: album.album, track: nil) }
    }

    static func musicButton(_ album: NewLibraryAlbum) -> some View {
        Button("View in Apple Music") { openInMusic(album) }
            .disabled(Connectivity.shared.isOffline)
    }
}
