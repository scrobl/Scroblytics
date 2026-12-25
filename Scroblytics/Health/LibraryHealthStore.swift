import Foundation
import Observation
import SwiftData

/// What the Tools page and the report share: the last results, the run in progress and the choices made in the report. Kept with the
/// tools' saved options in the database, so a test profile or a copy of the database has its own.
@MainActor
@Observable
final class LibraryHealthStore {
    static let shared = LibraryHealthStore()
    static let toolId = "libraryHealth"

    private(set) var state = HealthState()
    /// The check being run now; nil when nothing is running.
    private(set) var running: HealthCheck?

    private var container: ModelContainer?

    var report: HealthReport { HealthReport(state) }

    /// Reads what was saved. Every change is saved as it is made, so reading again is safe (and picks up a restored backup); a run in
    /// progress is left alone.
    func load(container: ModelContainer) {
        self.container = container
        guard running == nil else { return }
        state = ToolFilterSettingsStore.load(HealthState.self, toolId: Self.toolId, context: container.mainContext, default: HealthState())
        refreshPlayTotals()
    }

    /// Brings the play totals row in line with the sync's notice, which can appear (or be answered) after the last check. Only once the
    /// report has been run, and saved only when the row changes.
    func refreshPlayTotals() {
        guard running == nil, state.lastCheckedAt != nil else { return }
        var next = state
        next.record(.historyRecheck, LibraryHealthRunner.playTotals(SyncRecheckStatus.shared.pending), at: Date(), fullRun: false)
        var before = state[.historyRecheck]
        var after = next[.historyRecheck]
        before?.checkedAt = .distantPast
        after?.checkedAt = .distantPast
        guard before != after else { return }
        state = next
        save()
    }

    private func save() {
        guard let context = container?.mainContext else { return }
        ToolFilterSettingsStore.save(state, toolId: Self.toolId, context: context)
        try? context.save()
    }

    /// Runs every check. Results appear one by one and are saved together at the end.
    func runAll(container: ModelContainer, runner: LibraryHealthRunner? = nil) async {
        load(container: container)
        guard running == nil else { return }
        let runner = runner ?? makeRunner(container)
        for check in LibraryHealthRunner.runOrder {
            running = check
            let outcome = await runner.run(check)
            state.record(check, outcome, at: Date(), fullRun: true)
        }
        state.lastCheckedAt = Date()
        running = nil
        save()
    }

    /// Runs one check again, after its tool has been visited. A check that needs Music is left as it was when Music has since been closed.
    func recheck(_ check: HealthCheck, container: ModelContainer, runner: LibraryHealthRunner? = nil) async {
        load(container: container)
        guard running == nil, state[check] != nil else { return }
        running = check
        let outcome = await (runner ?? makeRunner(container)).run(check)
        if outcome != .skipped { state.record(check, outcome, at: Date(), fullRun: false) }
        running = nil
        save()
    }

    /// Counts the library gaps again from the saved Library Gaps result (no Music read), after gaps were accepted or an acceptance
    /// undone. Only when the check has an answer to update.
    func refreshLibraryGaps(container: ModelContainer, runner: LibraryHealthRunner? = nil) async {
        load(container: container)
        guard running == nil, let record = state[.libraryGaps], record.status == .found || record.status == .clean else { return }
        guard let outcome = try? await (runner ?? makeRunner(container)).savedLibraryGaps() else { return }
        state.record(.libraryGaps, outcome, at: Date(), fullRun: false)
        save()
    }

    private func makeRunner(_ container: ModelContainer) -> LibraryHealthRunner {
        LibraryHealthRunner(container: container, mostPlayed: state.mostPlayedLimit)
    }

    /// Changes how much of the most-played music the limited checks look at, and runs those again. Their findings start afresh, so a
    /// longer list isn't reported as new.
    func setMostPlayed(_ limit: Int, container: ModelContainer, runner: LibraryHealthRunner? = nil) async {
        load(container: container)
        guard running == nil, limit != state.mostPlayedLimit else { return }
        state.mostPlayed = limit
        save()
        let runner = runner ?? makeRunner(container)
        for check in HealthState.limitedChecks where state[check] != nil {
            running = check
            state.forgetFindings(check)
            state.record(check, await runner.run(check), at: Date(), fullRun: true)
        }
        running = nil
        save()
    }

    func putAside(_ check: HealthCheck) {
        state.putAside(check)
        save()
    }

    /// "Looks Right" on the artist origins row: the changes it shows are settled. Any it had no room for are shown next.
    func acceptOriginChanges(container: ModelContainer) {
        load(container: container)
        guard running == nil, let record = state[.originChanged], record.status == .found else { return }
        let context = container.mainContext
        var watch = ToolFilterSettingsStore.load(OriginWatch.self, toolId: OriginWatch.toolId, context: context, default: OriginWatch())
        watch.accept(record.examples)
        ToolFilterSettingsStore.save(watch, toolId: OriginWatch.toolId, context: context)
        state.record(.originChanged, LibraryHealthRunner.originChanges(watch, mostPlayed: state.mostPlayedLimit), at: record.checkedAt, fullRun: false)
        save()
    }

    func showSetAside() {
        state.showSetAside()
        save()
    }

    /// Sets the tool's saved options so that it opens on what the report counted.
    static func prepare(_ check: HealthCheck, container: ModelContainer) {
        let context = container.mainContext
        func change<Options: Codable>(_ type: Options.Type, _ toolId: String, _ defaults: Options, _ edit: (inout Options) -> Void) {
            var options = ToolFilterSettingsStore.load(Options.self, toolId: toolId, context: context, default: defaults)
            edit(&options)
            ToolFilterSettingsStore.save(options, toolId: toolId, context: context)
        }
        switch check {
        case .unscrobbled:
            UnscrobbledPlaysView.prepareForReview(container: container)
        case .duplicates:
            change(DuplicateScrobblesView.Options.self, DuplicateScrobblesView.toolId, .init()) {
                $0.listing = .review
                $0.windowDays = 0
                $0.show = .all
                $0.musicFilter = .all
            }
        case .releaseDate, .albumMatch, .mergedEditions, .songLengths, .albumPictures:
            change(MissingDataView.Options.self, MissingDataView.toolId, MissingDataView.defaultOptions) {
                $0.fieldID = switch check {
                case .releaseDate: "releaseDate"
                case .albumMatch: "albumMatch"
                case .songLengths: "duration"
                case .albumPictures: "images"
                default: "mergedEditions"
                }
                $0.target = check == .songLengths ? .track : .album
                $0.sort = .plays
            }
        case .releaseYear:
            change(ReleaseYearAuditView.Options.self, ReleaseYearAuditView.toolId, .init()) {
                $0.filter = .all
                $0.hasRun = true
            }
        case .loved:
            change(LovedStatusAuditView.Options.self, LovedStatusAuditView.toolId, .init()) {
                $0.filter = .all
                $0.hasRun = true
            }
        case .staleLoves:
            change(LovedStatusAuditView.Options.self, LovedStatusAuditView.toolId, .init()) {
                $0.filter = .lovedNoScrobbles
                $0.hasRun = true
            }
        case .noAlbum:
            change(SongsWithoutAlbumsView.Options.self, SongsWithoutAlbumsView.toolId, .init()) {
                $0.group = .noAlbum
                $0.noAlbumFilter = .all
                $0.hasRun = true
            }
        case .oddNames:
            change(NameCorrectionsView.Options.self, NameCorrectionsView.toolId, .init()) {
                $0.listing = .review
                $0.kind = .all
                $0.why = .likely
            }
        case .unmatchedTracks:
            change(UnmatchedTracksView.Options.self, UnmatchedTracksView.toolId, .init()) {
                $0.listing = .review
                $0.cause = nil
            }
        case .libraryGaps:
            // The finding is about the gaps still open, not the accepted ones.
            change(LibraryGapsView.Options.self, LibraryGapsView.toolId, .init()) {
                if $0.filter == .accepted { $0.filter = .all }
            }
        case .playlists, .goals, .sync, .backup, .historyRecheck, .originChanged, .staleRecords:
            break
        }
        try? context.save()
    }
}
