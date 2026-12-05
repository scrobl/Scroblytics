import SwiftUI
import SwiftData
import Observation

enum DetailNavigationOrigin: String {
    case overview = "Overview"
    case library = "Library"
    case topCharts = "Top Charts"
    case timeline = "Timeline"
    case milestones = "Milestones"
    case query = "Query"
    case trends = "Trends"
    case tools = "Tools"
}

/// Where a drill-down came from in ANOTHER tab (a Trends chart that opened a Query), so the breadcrumb can
/// read "Trends › Query › Artist › Album › Track" and every crumb — including the first — goes back.
struct DetailPredecessor: Sendable {
    /// The tab's name ("Trends").
    let source: String
    /// What was clicked, shown in the crumb's tooltip and the Query header ("Scrobbles · Mar 4 – Mar 10, 2026").
    let detail: String
    /// Switches back to that tab.
    let onReturn: @MainActor @Sendable () -> Void
}

@MainActor
@Observable
final class DetailNavigationCoordinator {
    private(set) var origin: DetailNavigationOrigin
    /// The section this stack belongs to, which `goHome()` returns to (`origin` moves while a tool or Query is on top).
    private let homeOrigin: DetailNavigationOrigin
    /// Overrides the origin crumb's text — a tool names itself ("Loved Status Audit") rather than the whole
    /// "Tools" tab, because the tool is the page a drill-down returns to.
    private(set) var originLabel: String?
    var path = NavigationPath()
    private var originDepth = 0
    /// Set when this stack was opened from another tab's chart; cleared once the user returns or dismisses it.
    var predecessor: DetailPredecessor?

    init(origin: DetailNavigationOrigin) {
        self.origin = origin
        homeOrigin = origin
    }

    /// The section's landing page: nothing pushed, and nothing remembered about how the pages on top were reached. Used when the
    /// person picks the tab itself; Back, breadcrumbs and routes from other screens keep their own behaviour.
    func goHome() {
        path = NavigationPath()
        origin = homeOrigin
        originLabel = nil
        originDepth = 0
        predecessor = nil
        toolPageBeforeQuery = nil
        underneath = []
    }

    func setOrigin(_ origin: DetailNavigationOrigin, label: String? = nil) {
        // A page announcing itself again while something is open on top of it (SwiftUI can re-run its onAppear) must not move the
        // origin up to the page on top: Back and the first crumb would then have nothing to return to.
        if self.origin == origin, originLabel == label, path.count > originDepth { return }
        self.origin = origin
        originLabel = label
        originDepth = path.count
    }

    var originTitle: String { originLabel ?? origin.rawValue }

    func goBack() {
        guard path.count > originDepth else { return }
        path.removeLast()
    }

    func goToOrigin() {
        guard path.count > originDepth else { return }
        path.removeLast(path.count - originDepth)
    }

    /// Where a tool stood when it opened Query, so Back from Query lands on that tool's page rather than the Tools landing page.
    private var toolPageBeforeQuery: (depth: Int, origin: DetailNavigationOrigin, label: String?, predecessor: DetailPredecessor?)?

    /// Called just before Query is pushed onto the stack.
    func rememberToolPage() {
        toolPageBeforeQuery = (path.count, origin, originLabel, predecessor)
    }

    /// What the origin was under each page opened on top of another one (the Collage Generator over a query's results, the Artist Map
    /// over whatever page asked for it), so the breadcrumb and Back underneath are as they were once that page is closed.
    private var underneath: [(depth: Int, origin: DetailNavigationOrigin, label: String?, originDepth: Int, isQuery: Bool)] = []

    /// Whether a page now on the stack was opened from the Query page and returns to it.
    var isOverQuery: Bool { underneath.contains { $0.isQuery } }

    /// Whether a page now on the stack was opened on top of another page of this stack.
    var isOverAnotherPage: Bool { !underneath.isEmpty }

    /// Whether the page that is the origin now was itself opened on top of another page, which it then has to offer the way back to.
    var originWasOpenedOverAnotherPage: Bool { underneath.last.map { $0.depth == originDepth - 1 } ?? false }

    /// Closes the page opened on top of another, with anything opened from it, and shows what was underneath.
    func closePageOver() {
        guard let under = underneath.last, path.count > under.depth else { return }
        path.removeLast(path.count - under.depth)
        restoreOriginIfPopped()
    }

    /// Opens `destination` on top of the Query page; `returnToQuery()`, the page's own Back, or popping it by any means puts the query's origin back.
    func pushOverQuery<D: Hashable>(_ destination: D) {
        push(destination, overQuery: true)
    }

    /// Shows a tool's page, asked for from somewhere on this stack. When that tool is already underneath what is showing, goes back
    /// to it; otherwise opens it on top, so Back returns to the page that asked.
    func showToolPage<D: Hashable>(_ destination: D, named name: String) {
        if originLabel == name, originDepth > 0, path.count >= originDepth {
            goToOrigin()
        } else {
            push(destination, overQuery: false)
        }
    }

    /// Shows `destination` alone on this stack, asked for from another tab, with `predecessor` as the way back there.
    func open<D: Hashable>(_ destination: D, from predecessor: DetailPredecessor) {
        goHome()
        self.predecessor = predecessor
        path.append(destination)
    }

    /// Opens a Query page that arrives with its query (a click on a detail page's trend line) on top of what is showing. It becomes the
    /// origin, so pages opened from its results lead back to it, and popping it puts back what was underneath.
    func pushQueryPage<D: Hashable>(_ destination: D) {
        push(destination, overQuery: false)
        origin = .query
        originLabel = nil
        originDepth = path.count
    }

    private func push<D: Hashable>(_ destination: D, overQuery: Bool) {
        underneath.append((path.count, origin, originLabel, originDepth, overQuery))
        path.append(destination)
    }

    /// Closes what was opened over the query and shows the query again.
    func returnToQuery() {
        guard let under = underneath.last(where: { $0.isQuery }) else { return }
        if path.count > under.depth { path.removeLast(path.count - under.depth) }
        restoreOriginIfPopped()
    }

    /// Called whenever the stack changes: once a page opened over another is gone, the origin underneath is in force again.
    func restoreOriginIfPopped() {
        while let under = underneath.last, path.count <= under.depth {
            underneath.removeLast()
            origin = under.origin
            originLabel = under.label
            originDepth = under.originDepth
        }
    }

    /// Back to the tab that opened this one. A Query opened from a tool returns to that tool's page; otherwise the cross-tab stack is
    /// cleared so a later handoff starts cleanly.
    func returnToPredecessor() {
        guard let predecessor else { return }
        self.predecessor = nil
        if predecessor.source == "Tools", let page = toolPageBeforeQuery, page.depth > 0, path.count >= page.depth {
            toolPageBeforeQuery = nil
            path.removeLast(path.count - page.depth)
            origin = page.origin
            originLabel = page.label
            originDepth = page.depth
            // A tool that was itself opened from another tab keeps its way back there ("Tools" is the way back from Query, now used).
            if page.predecessor?.source != "Tools" { self.predecessor = page.predecessor }
        } else {
            toolPageBeforeQuery = nil
            underneath = []
            path = NavigationPath()
            originDepth = 0
        }
        predecessor.onReturn()
    }

    func goToArtist(_ artist: ArtistIdentity) {
        goToOrigin()
        path.append(artist)
    }

    func goToAlbum(_ album: AlbumIdentity) {
        goToOrigin()
        path.append(ArtistIdentity(name: album.artist))
        path.append(album)
    }

    func goToTrack(_ track: TrackIdentity) {
        goToOrigin()
        path.append(ArtistIdentity(name: track.artist))
        if let album = track.album {
            path.append(AlbumIdentity(artist: track.artist, name: album))
        }
        path.append(track)
    }
}

struct DetailBreadcrumbBar: View {
    let navigation: DetailNavigationCoordinator
    let artist: ArtistIdentity?
    let album: AlbumIdentity?
    let current: String

    var body: some View {
        HStack(spacing: 8) {
            Button(action: navigation.goBack) {
                Image(systemName: "chevron.left")
                    .font(AppTypography.navigationIcon)
                    .frame(width: 34, height: 34)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().stroke(.separator.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Back")

            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if let predecessor = navigation.predecessor {
                        breadcrumbButton(predecessor.source) { navigation.returnToPredecessor() }
                            .help("Back to \(predecessor.detail)")
                        separator
                    }
                    breadcrumbButton(navigation.originTitle, action: navigation.goToOrigin)
                    if let artist {
                        separator
                        breadcrumbButton(artist.name) { navigation.goToArtist(artist) }
                    }
                    if let album {
                        separator
                        breadcrumbButton(album.name) { navigation.goToAlbum(album) }
                    }
                    separator
                    Text(current)
                        .font(AppTypography.compactTitle)
                        .lineLimit(1)
                }
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
    }

    private var separator: some View {
        Image(systemName: "chevron.right")
            .font(AppTypography.denseBadge)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func breadcrumbButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.plain)
            .font(AppTypography.metadata)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// Milestone formatting (`formatMilestone`/`milestoneTier`/
/// `isPrestigeMilestone`/`formatElapsedDays`/`formatEtaDays`) — shared by entity
/// headers, Timeline's month badges, and the Milestones page.
enum MilestoneFormatting {
    private static let milestoneThresholds = [100, 250, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000]
    private static let milestoneTierColors: [Color] = [.purple, .blue, .green, .yellow, .orange, .red, .pink]

    static func milestoneColor(_ milestone: Int) -> Color {
        if let index = milestoneThresholds.firstIndex(of: milestone), index < milestoneTierColors.count {
            return milestoneTierColors[index]
        }
        return .accentColor
    }

    static func isPrestigeMilestone(_ milestone: Int) -> Bool {
        guard let index = milestoneThresholds.firstIndex(of: milestone) else { return true }
        return index >= milestoneTierColors.count
    }

    static func formatMilestone(_ n: Int) -> String {
        if n >= 1000, n % 1000 == 0 { return "\(n / 1000)K" }
        return n.formatted()
    }

    static func formatElapsedDays(_ days: Double) -> String {
        let whole = max(0, Int(days.rounded(.down)))
        if whole < 14 { return "\(whole)d" }
        if whole < 60 { return "\(Int((Double(whole) / 7).rounded()))w" }
        if whole < 365 { return "\(Int((Double(whole) / 30).rounded()))mo" }
        let years = whole / 365
        let remMonths = Int((Double(whole - years * 365) / 30).rounded())
        if remMonths == 0 || years >= 3 { return "\(years)y" }
        return "\(years)y \(remMonths)mo"
    }

    static func formatEtaDays(_ days: Int?) -> String? {
        guard let days else { return nil }
        if days <= 0 { return "Any day now" }
        if days == 1 { return "~1 day to go" }
        return "~\(days.formatted()) days to go"
    }
}
