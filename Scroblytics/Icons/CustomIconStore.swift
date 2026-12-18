import Foundation
import Observation
import SwiftData

/// The icons and which items carry them, for the screens to draw from. Rows only ever look things up here; the matching happens in the
/// background, at low priority, and the last result is saved beside the database so icons are there as soon as the app opens. With no
/// icons switched on it reads and computes nothing.
@MainActor
@Observable
final class CustomIconStore {
    private(set) var definitions: [CustomIconDefinition] = []
    private(set) var marks = CustomIconMarks()
    private(set) var broken: Set<UUID> = []
    private(set) var isUpdating = false

    /// How soon after a change the matches are worked out again.
    struct Timing: Sendable {
        /// After something the person did (an icon edited, a song loved).
        var prompt: Duration = .milliseconds(500)
        /// After the app opens, so the first page loads first.
        var atLaunch: Duration = .seconds(3)
        /// Background lookups report every few seconds; at most one pass per this long for them.
        var backgroundInterval: TimeInterval = 120
    }

    typealias Compute = @Sendable ([CustomIconDefinition]) async throws -> CustomIconEngine.Result

    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var computeOverride: Compute?
    @ObservationIgnored private var popularity: (@MainActor () -> PopularitySnapshot)?
    @ObservationIgnored private var cacheURL: URL?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var waitingUntil: ContinuousClock.Instant?
    /// Asked for while a pass was running; booked when it ends.
    @ObservationIgnored private var next: ContinuousClock.Instant?
    /// When the latest pass for a background report is (or was) booked.
    @ObservationIgnored private var backgroundPass: ContinuousClock.Instant?

    init(timing: Timing = Timing()) {
        self.timing = timing
    }

    // MARK: - Lookups

    func icons(for target: QueryTarget, artist: String, name: String) -> [CustomIconDefinition] {
        icons(for: target, artist: artist, names: [name])
    }

    /// The icons on any of these names (one song under several titles), each once, in list order.
    func icons(for target: QueryTarget, artist: String, names: [String]) -> [CustomIconDefinition] {
        // The usual case for someone without icons: no key is built.
        guard !definitions.isEmpty else { return [] }
        let found = names.flatMap { name in
            let key = target == .album ? marks.albumKey(artist: artist, album: name) : CustomIconKey.make(target, artist: artist, name: name)
            return marks.icons(for: target, key: key, in: definitions)
        }
        guard names.count > 1, !found.isEmpty else { return found }
        let ids = Set(found.map(\.id))
        return definitions.filter { ids.contains($0.id) }
    }

    // MARK: - Starting

    /// Reads the icons and the saved matches, then keeps them current. `compute` and `cacheURL` are replaced by checks.
    func start(
        container: ModelContainer, popularity: (@MainActor () -> PopularitySnapshot)? = nil, compute: Compute? = nil,
        cacheURL: URL? = nil, center: NotificationCenter = .default
    ) {
        guard self.container == nil else { return }
        self.container = container
        self.popularity = popularity
        computeOverride = compute
        self.cacheURL = cacheURL ?? Self.defaultCacheURL(for: container)
        definitions = CustomIconLibrary.definitions(context: container.mainContext)
        if !definitions.isEmpty, let url = self.cacheURL, let saved = Self.readCache(url) {
            marks = saved
        }
        observe(center)
        schedule(after: timing.atLaunch)
    }

    private func observe(_ center: NotificationCenter) {
        func on(_ name: Notification.Name, _ action: @escaping @MainActor (CustomIconStore) -> Void) {
            // The store lives as long as the app, so its observers are never removed.
            _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        on(.customIconsDidChange) { $0.definitionsChanged() }
        // News about one kind of saved data matters only to a rule that reads it.
        for (name, supplies): (Notification.Name, CustomIconInputs) in [
            (.applePlaylistsDidChange, .playlists), (.markedTracksDidChange, [.loved, .flags]), (.lovedTracksSyncDidFinish, .loved),
            (.personalTagsDidChange, .tags), (.appleMusicDetailsDidUpdate, .appleMusic), (.libraryGapsDidChange, .libraryPresence),
        ] {
            on(name) { store in
                if !CustomIconInputs.needed(for: store.definitions).isDisjoint(with: supplies) { store.invalidate() }
            }
        }
        // These change the plays or what day it is, which any rule can depend on.
        for name: Notification.Name in [
            .scrobbleSyncDidComplete, .targetedSyncDidFinish, .firstImportDidFinish, .nameCorrectionsDidChange, .NSCalendarDayChanged,
        ] {
            on(name) { $0.invalidate() }
        }
        for name: Notification.Name in [
            EntityTagsEngine.progressNotification, DurationEngine.progressNotification, BPMEngine.progressNotification,
            ReleaseDateEngine.progressNotification, .artistOriginDidUpdate, .weatherDidUpdate, .albumTracklistsDidChange,
        ] {
            on(name) { $0.backgroundProgress(name) }
        }
    }

    // MARK: - Staying current

    /// Something the matches depend on changed.
    func invalidate() {
        schedule(after: timing.prompt)
    }

    private func backgroundProgress(_ name: Notification.Name) {
        // Only when a rule uses what is being looked up.
        let needed = CustomIconInputs.needed(for: definitions)
        let supplies: CustomIconInputs = switch name {
        case EntityTagsEngine.progressNotification: .tags
        case DurationEngine.progressNotification: .durations
        case BPMEngine.progressNotification: .bpm
        case ReleaseDateEngine.progressNotification: .releaseDates
        case .artistOriginDidUpdate: .origins
        case .albumTracklistsDidChange: .turnover
        default: .weather
        }
        guard !needed.isDisjoint(with: supplies) else { return }
        let now = ContinuousClock.now
        // One still to come reads whatever has arrived by then.
        if let backgroundPass, backgroundPass > now { return }
        let due = max(now + timing.prompt, backgroundPass.map { $0 + .seconds(timing.backgroundInterval) } ?? now)
        backgroundPass = due
        schedule(after: now.duration(to: due))
    }

    private func definitionsChanged() {
        guard let container else { return }
        let next = CustomIconLibrary.definitions(context: container.mainContext)
        // A changed rule's old matches would be wrong until the pass finishes; drop them now. Order, name and colour change nothing.
        let previous = Dictionary(definitions.map { ($0.id, $0.rule) }, uniquingKeysWith: { first, _ in first })
        for definition in next where previous[definition.id] != .some(definition.rule) { marks.matches[definition.id] = nil }
        let kept = Set(next.map(\.id))
        marks.matches = marks.matches.filter { kept.contains($0.key) }
        definitions = next
        // Only turning icons on or off, or editing a rule, needs another pass.
        if next.contains(where: { $0.isEnabled && marks.matches[$0.id] == nil }) {
            invalidate()
        } else {
            writeCache()
        }
    }

    private func schedule(after delay: Duration) {
        let due = ContinuousClock.now + delay
        if isUpdating {
            next = next.map { min($0, due) } ?? due
            return
        }
        if let waitingUntil, waiting != nil, waitingUntil <= due { return }
        waiting?.cancel()
        waitingUntil = due
        waiting = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(until: due, clock: .continuous)
            guard !Task.isCancelled else { return }
            await self?.run()
        }
    }

    private func run() async {
        guard !isUpdating, let container else { return }
        isUpdating = true
        waiting = nil
        waitingUntil = nil
        await pass(container)
        isUpdating = false
        if let due = next {
            next = nil
            schedule(after: max(.zero, ContinuousClock.now.duration(to: due)))
        }
    }

    private func pass(_ container: ModelContainer) async {
        let wanted = definitions
        guard wanted.contains(where: \.isEnabled) else {
            broken = []
            return
        }
        do {
            let result: CustomIconEngine.Result
            if let computeOverride {
                result = try await computeOverride(wanted)
            } else {
                result = try await CustomIconEngine.evaluate(wanted, container: container, popularity: popularity?() ?? .empty)
            }
            // Edited while it ran: what changed is being run again (definitionsChanged asked for it).
            let current = Dictionary(definitions.map { ($0.id, $0.rule) }, uniquingKeysWith: { first, _ in first })
            var next = marks
            for definition in wanted where current[definition.id] == .some(definition.rule) {
                if let matches = result.marks.matches[definition.id] { next.matches[definition.id] = matches }
            }
            next.compilationKeys = result.marks.compilationKeys
            broken = result.broken
            if next != marks {
                marks = next
                writeCache()
            }
        } catch {
            // Keep what is showing; the next change tries again.
        }
    }

    // MARK: - Saved matches

    private struct Cache: Codable {
        var version = 1
        var matches: [UUID: Set<String>]
    }

    nonisolated static func defaultCacheURL(for container: ModelContainer) -> URL? {
        guard let configuration = container.configurations.first, !configuration.isStoredInMemoryOnly else { return nil }
        return configuration.url.deletingLastPathComponent().appending(path: "CustomIcons.json")
    }

    nonisolated static func readCache(_ url: URL) -> CustomIconMarks? {
        guard let data = try? Data(contentsOf: url), let cache = try? JSONDecoder().decode(Cache.self, from: data), cache.version == 1 else {
            return nil
        }
        return CustomIconMarks(matches: cache.matches)
    }

    private func writeCache() {
        guard let cacheURL else { return }
        let matches = marks.matches
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(Cache(matches: matches)) { try? data.write(to: cacheURL, options: .atomic) }
        }
    }
}
