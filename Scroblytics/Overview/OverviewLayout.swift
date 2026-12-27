import Foundation

/// A part of the Overview page that runs its full width. The header, the sync banners and any message stay where they are.
enum OverviewSectionID: String, CaseIterable, Sendable {
    case almostThere, totals, topPicks, rhythm, cards, goals, recent

    var title: String {
        switch self {
        case .almostThere: "Almost There"
        case .totals: "Listening Totals"
        case .topPicks: "Top Picks"
        case .rhythm: "Last 24 Hours and Streak"
        case .cards: "Cards"
        case .goals: "Goals"
        case .recent: "Most Recent"
        }
    }

    var detail: String {
        switch self {
        case .almostThere: "Items one play from a milestone"
        case .totals: "Scrobbles or time, artists, albums and tracks"
        case .topPicks: "Your top artist, album and track"
        case .rhythm: "The hour-by-hour and day-by-day strips"
        case .cards: "The grid of small cards chosen below"
        case .goals: "The goals you chose for Overview"
        case .recent: "Your latest scrobbles"
        }
    }
}

/// One of the small cards in the Overview's grid.
enum OverviewCardID: String, CaseIterable, Sendable {
    case onThisDay, milestones, albumTurnovers, recentMostOften, climbing, fadingFavorites, similarSounds, longTail, topTags
    case whereFrom, passport, releaseAnniversaries, newInLibrary
    case listeningPatterns, patternObsession, patternNewFavorite, patternRediscovered, patternSteady, patternInRotation, patternFaded

    /// The listening pattern the card shows songs of, for the six cards that each show one.
    var pattern: PlayPattern? {
        switch self {
        case .patternObsession: .obsession
        case .patternNewFavorite: .newFavorite
        case .patternRediscovered: .rediscovered
        case .patternSteady: .steady
        case .patternInRotation: .inRotation
        case .patternFaded: .faded
        default: nil
        }
    }

    var title: String {
        switch self {
        case .onThisDay: "On This Day"
        case .milestones: "Milestones"
        case .albumTurnovers: "Album Turnovers"
        case .recentMostOften: "Most Recent, Most Often"
        case .climbing: "Climbing"
        case .fadingFavorites: "Fading Favorites"
        case .similarSounds: "Similar Sounds"
        case .longTail: "The Long Tail"
        case .topTags: "Top Tags"
        case .whereFrom: "Where Your Music Is From"
        case .passport: "Passport"
        case .releaseAnniversaries: "Release Anniversaries"
        case .newInLibrary: "New in Your Library"
        case .listeningPatterns: "Listening Patterns"
        case .patternObsession, .patternNewFavorite, .patternRediscovered, .patternSteady, .patternInRotation, .patternFaded: pattern?.label ?? ""
        }
    }

    var detail: String {
        switch self {
        case .onThisDay: "Played on this date in earlier years"
        case .milestones: "Milestones coming up"
        case .albumTurnovers: "Albums close to a full cycle"
        case .recentMostOften: "New discoveries you play a lot"
        case .climbing: "Songs moving up your chart"
        case .fadingFavorites: "Former favorites that went quiet"
        case .similarSounds: "From your library, like what you played lately"
        case .longTail: "How concentrated your listening is"
        case .topTags: "Your most-played tags"
        case .whereFrom: "The countries behind the period’s plays"
        case .passport: "Countries you have heard an artist from"
        case .releaseAnniversaries: "Albums you play that came out this week"
        case .newInLibrary: "Added to Apple Music and barely played"
        case .listeningPatterns: "How many songs have each listening pattern"
        case .patternObsession: "Songs you are playing heavily right now"
        case .patternNewFavorite: "Found in the last year, past the first rush"
        case .patternRediscovered: "Old songs you came back to"
        case .patternSteady: "Regulars you haven’t heard in a while"
        case .patternInRotation: "Songs that keep coming back, and are due"
        case .patternFaded: "Once huge, now quiet, over your whole history"
        }
    }

    /// The cards added after layouts could be chosen start switched off, so nobody's Overview changes unasked.
    var shownByDefault: Bool {
        switch self {
        case .whereFrom, .passport, .releaseAnniversaries, .newInLibrary, .listeningPatterns, .patternObsession, .patternNewFavorite,
             .patternRediscovered, .patternSteady, .patternInRotation, .patternFaded: false
        default: true
        }
    }
}

/// Which parts of the Overview show, and in what order, as the person arranged them. Items are kept by name so a layout saved by one
/// version still reads in the next: a name this version doesn't know is dropped, and a part it didn't know about is slotted in where it
/// sits by default.
struct OverviewLayout: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Hashable, Identifiable, Sendable {
        var id: String
        var shown: Bool
    }

    var sections: [Item]
    var cards: [Item]

    static let standard = OverviewLayout(
        sections: OverviewSectionID.allCases.map { Item(id: $0.rawValue, shown: true) },
        cards: OverviewCardID.allCases.map { Item(id: $0.rawValue, shown: $0.shownByDefault) }
    )

    /// This layout with exactly the parts this version has, each once.
    func normalized() -> OverviewLayout {
        OverviewLayout(sections: Self.merged(sections, standard: Self.standard.sections), cards: Self.merged(cards, standard: Self.standard.cards))
    }

    /// `saved` in its own order, without unknown or repeated names, and with every missing part of `standard` inserted after the part
    /// that comes before it by default (at the start when none does).
    static func merged(_ saved: [Item], standard: [Item]) -> [Item] {
        let known = Set(standard.map(\.id))
        var seen = Set<String>()
        var result = saved.filter { known.contains($0.id) && seen.insert($0.id).inserted }
        for (index, item) in standard.enumerated() where !seen.contains(item.id) {
            let before = standard[..<index].reversed().lazy.compactMap { earlier in result.firstIndex { $0.id == earlier.id } }.first
            result.insert(item, at: before.map { $0 + 1 } ?? 0)
            seen.insert(item.id)
        }
        return result
    }

    /// The sections to draw, in order.
    var shownSections: [OverviewSectionID] {
        sections.filter(\.shown).compactMap { OverviewSectionID(rawValue: $0.id) }
    }

    /// The cards to draw, in order: none when the grid itself is switched off.
    var shownCards: [OverviewCardID] {
        guard shownSections.contains(.cards) else { return [] }
        return cards.filter(\.shown).compactMap { OverviewCardID(rawValue: $0.id) }
    }

    /// Whether the page would show nothing of its own.
    var showsNothing: Bool { shownSections.allSatisfy { $0 == .cards } && shownCards.isEmpty }

    /// What has to be worked out for this layout. What isn't shown isn't computed or looked up.
    var needs: OverviewNeeds { OverviewNeeds(sections: Set(shownSections), cards: Set(shownCards)) }
}

struct OverviewNeeds: Equatable, Sendable {
    var sections: Set<OverviewSectionID>
    var cards: Set<OverviewCardID>

    static let everything = OverviewNeeds(sections: Set(OverviewSectionID.allCases), cards: Set(OverviewCardID.allCases))

    func section(_ id: OverviewSectionID) -> Bool { sections.contains(id) }
    func card(_ id: OverviewCardID) -> Bool { cards.contains(id) }

    /// Milestones are worked out for their card and for "Almost there".
    var milestones: Bool { card(.milestones) || section(.almostThere) }

    /// The patterns whose own card shows.
    var patterns: [PlayPattern] { OverviewCardID.allCases.filter { cards.contains($0) }.compactMap(\.pattern) }

    /// Whether everything `other` asks for is already part of this. When it isn't, the page has to be computed again.
    func covers(_ other: OverviewNeeds) -> Bool {
        other.sections.isSubset(of: sections) && other.cards.isSubset(of: cards)
    }
}

/// Where the layout is kept: a preference on this Mac, saved only when it differs from the standard one.
enum OverviewLayoutStore {
    static let key = "overview.layout"

    static func load(defaults: UserDefaults = .standard) -> OverviewLayout {
        saved(defaults: defaults) ?? .standard
    }

    /// The arrangement the person chose, or nil while it is the standard one (what a backup keeps).
    static func saved(defaults: UserDefaults = .standard) -> OverviewLayout? {
        guard let data = defaults.data(forKey: key), let layout = try? JSONDecoder().decode(OverviewLayout.self, from: data) else { return nil }
        return layout.normalized()
    }

    static func save(_ layout: OverviewLayout, defaults: UserDefaults = .standard) {
        let layout = layout.normalized()
        if layout == .standard {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(layout) {
            defaults.set(data, forKey: key)
        }
    }
}

extension Notification.Name {
    /// Posted when a backup puts a saved Overview layout back, so the page takes it up.
    static let overviewLayoutDidChange = Notification.Name("OverviewLayoutDidChange")
}
