import SwiftUI
import SwiftData
import Observation

@MainActor
@Observable
final class WindowCommandState {
    enum Destination: Hashable {
        case overview, library, topCharts, trends, milestones, timeline, tools
    }

    enum Command {
        case search, ask, sync, fullResync, staleRecordReview, libraryHealth
        case navigate(Destination)
        case savedQuery(UUID)
    }

    private(set) var request = 0
    private(set) var command = Command.search
    private(set) var isSyncing = false
    /// The saved queries the Library menu lists (`SavedQueryMenuFeed` keeps them current).
    private(set) var savedQueries: [SavedQueryEntry] = []

    func requestSearch() { perform(.search) }
    func requestAsk() { perform(.ask) }
    func requestSync() { perform(.sync) }
    func requestFullResync() { perform(.fullResync) }
    func requestStaleRecordReview() { perform(.staleRecordReview) }
    func requestLibraryHealth() { perform(.libraryHealth) }
    func openSavedQuery(_ id: UUID) { perform(.savedQuery(id)) }
    func setSavedQueries(_ entries: [SavedQueryEntry]) { savedQueries = entries }
    func setSyncing(_ isSyncing: Bool) { self.isSyncing = isSyncing }

    func navigate(to destination: Destination) {
        perform(.navigate(destination))
    }

    private func perform(_ command: Command) {
        self.command = command
        request += 1
    }
}

extension FocusedValues {
    @Entry var windowCommands: WindowCommandState?
}

enum DataManagementAction {
    case backup, restore, exportHistory
}

@MainActor
@Observable
final class DataManagementCommandState {
    private(set) var request = 0
    private(set) var action = DataManagementAction.backup

    func perform(_ action: DataManagementAction) {
        self.action = action
        request += 1
    }
}

/// DEBUG-only switches for verification runs; always false in release builds.
enum DebugFlags {
    /// Lets the tag sweep run in an otherwise-offline verification run.
    static var tagSweep: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["SCROBLYTICS_TAG_SWEEP"] != nil
        #else
        false
        #endif
    }

    /// Lets the artist origin sweep run in an otherwise-offline verification run.
    static var originSweep: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["SCROBLYTICS_ORIGIN_SWEEP"] != nil
        #else
        false
        #endif
    }

    /// Lets the release-date sweep run in an otherwise-offline verification run.
    static var releaseSweep: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["SCROBLYTICS_RELEASE_SWEEP"] != nil
        #else
        false
        #endif
    }

    static var offline: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["SCROBLYTICS_OFFLINE"] != nil
        #else
        false
        #endif
    }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    static let storageKey = "appearancePreference"

    case light
    case dark

    var id: Self { self }

    var colorScheme: ColorScheme {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }
}

@main
struct ScroblyticsApp: App {
    @State private var nowPlayingStore = NowPlayingStore()
    @State private var dataManagementCommands = DataManagementCommandState()
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.dark
    @AppStorage(NowPlayingPreference.showsShelfKey) private var showsNowPlayingShelf = true

    /// The database, or an in-memory stand-in plus the reason when it couldn't be opened (`StoreStartup`).
    private static let opened: (container: ModelContainer, failure: StoreStartupFailure?) = {
        let schema = Schema(AppSchema.modelTypes)
        // Which file to open: a path chosen for a verification run, else the app's own file (copying the earlier shared
        // `default.store` over first, once, when a person is upgrading).
        var overridePath: String?
        #if DEBUG
        // Lets a verification run use a COPY of the store (and, with
        // SCROBLYTICS_OFFLINE, skip all network work) so it can run beside a
        // real session without touching or double-syncing the live data.
        // Under a test profile (scripts/first-run-profile.sh) the store lives in the profile's own home folder, and
        // the app stops before opening anything unless preferences, store and Keychain items are all isolated.
        overridePath = ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"]
            ?? (TestProfile.name != nil ? TestProfile.storeURL.path : nil)
        TestProfile.enforce(storePath: overridePath ?? TestProfile.storeURL.path)
        if TestProfile.name != nil, let overridePath {
            try? FileManager.default.createDirectory(at: URL(fileURLWithPath: overridePath).deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        #endif
        let storeURL: URL
        if let overridePath {
            storeURL = URL(fileURLWithPath: overridePath)
        } else {
            let resolution = StoreLocation.resolve()
            storeURL = resolution.url
            switch resolution.outcome {
            case .migrated(let tables, let rows):
                ActivityLog.record(.startup, "Moved the database to its own file: \(tables) tables and \(rows) rows copied and checked; the earlier file was left in place")
            case .failed(let reason):
                ActivityLog.record(.startup, "Couldn't move the database to its own file (\(reason)); using the earlier file and trying again next launch")
            case .legacyNotOurs:
                ActivityLog.record(.startup, "Another program's database was found in the shared file and was left alone")
            case .existing, .fresh:
                break
            }
            makeSafetyCopy(of: storeURL, after: resolution.outcome)
        }
        #if DEBUG
        // A test profile has its own preferences and application support folder, so it runs the same safety copy a real launch does
        // (a run on a scratch store path does not).
        if overridePath != nil, TestProfile.name != nil { makeSafetyCopy(of: storeURL, after: .existing) }
        #endif
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        return StoreStartup.open(schema: schema, configuration: configuration, storePath: storeURL.path)
    }()

    /// Before the first launch of a new version opens the database, keep a full copy of it (`StoreSafetyCopy`). Not when the file
    /// was only just copied from the shared `default.store` (that file is itself the copy from before this version).
    private static func makeSafetyCopy(of storeURL: URL, after outcome: StoreLocation.Outcome) {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        if case .migrated = outcome {
            UserDefaults.standard.set("\(version) (\(build))", forKey: StoreSafetyCopy.lastBuildKey)
            return
        }
        switch StoreSafetyCopy.prepare(storeURL: storeURL, appFolder: StoreLocation.url().deletingLastPathComponent(), version: version, build: build) {
        case .made(_, let tables, let rows):
            ActivityLog.record(.startup, "Saved a safety copy of the database before this version opened it: \(tables) tables and \(rows) rows copied and checked")
        case .skipped(let reason):
            ActivityLog.record(.startup, "No safety copy of the database was made before this version opened it: \(reason)")
        case .failed(let reason):
            ActivityLog.record(.startup, "The safety copy of the database before this version couldn't be made (\(reason)); continuing without it")
        case .notNeeded, .noStoreYet:
            break
        }
    }

    var modelContainer: ModelContainer { Self.opened.container }

    init() {
        // The person's own name corrections, before anything is shown.
        NameCorrections.load(container: Self.opened.container)
        // Which albums are compilations: the person's choices now, Apple Music's album artists in the background.
        Compilations.load(container: Self.opened.container)
        // Album titles the person said are one song (Unmatched Tracks).
        AlbumTrackDecisions.load(container: Self.opened.container)
        #if DEBUG
        TestProfileChecks.runHeadlessIfRequested()
        TestProfileLauncherChecks.runHeadlessIfRequested(container: modelContainer)
        FirstRunChecks.runHeadlessIfRequested()
        AppleMusicLinkChecks.runHeadlessIfRequested()
        LayoutSnapshots.runHeadlessIfRequested(container: modelContainer)
        LovedAuditChecks.runHeadlessIfRequested(container: modelContainer)
        QueryCapChecks.runHeadlessIfRequested()
        SideBySideChecks.runHeadlessIfRequested(container: modelContainer)
        CombinedAlbumsChecks.runHeadlessIfRequested(container: modelContainer)
        CombinedAlbumsChecks.runRealIfRequested(container: modelContainer)
        PlayPatternChecks.runHeadlessIfRequested(container: modelContainer)
        PlayPatternChecks.runRealIfRequested(container: modelContainer)
        UnmatchedTracksChecks.runHeadlessIfRequested(container: modelContainer)
        UnmatchedTracksChecks.runRealIfRequested(container: modelContainer)
        UnmatchedTracksChecks.runDecideIfRequested(container: modelContainer)
        NameCorrectionChecks.runHeadlessIfRequested(container: modelContainer)
        NameCorrectionChecks.runRealIfRequested(container: modelContainer)
        NameCorrectionChecks.runFinderIfRequested(container: modelContainer)
        QueryCapChecks.runRealDumpIfRequested(container: modelContainer)
        RateLimitChecks.runHeadlessIfRequested()
        UpdateChecks.runHeadlessIfRequested()
        DiagnosticsChecks.runHeadlessIfRequested(container: modelContainer)
        StoreLocationChecks.runHeadlessIfRequested()
        BackupScheduleChecks.runHeadlessIfRequested()
        BackupScheduleChecks.runRealIfRequested(container: modelContainer)
        StoreIntegrityChecks.runHeadlessIfRequested()
        DetailChecks.runHeadlessIfRequested()
        WeatherChecks.runHeadlessIfRequested()
        KeychainChecks.runHeadlessIfRequested()
        BuiltInKeyChecks.runHeadlessIfRequested(container: modelContainer)
        OverviewChecks.runHeadlessIfRequested()
        OverviewLayoutChecks.runHeadlessIfRequested()
        OverviewDrillChecks.runHeadlessIfRequested(container: modelContainer)
        SparklineDrillChecks.runHeadlessIfRequested(container: modelContainer)
        ArtistMapChecks.runHeadlessIfRequested(container: modelContainer)
        ArtistMapDump.runHeadlessIfRequested(container: modelContainer)
        ArtistMapSnapshots.runHeadlessIfRequested(container: modelContainer)
        ArtistMapTooltipProbe.runHeadlessIfRequested(container: modelContainer)
        EditionChecks.runHeadlessIfRequested(container: modelContainer)
        OriginChecks.runHeadlessIfRequested(container: modelContainer)
        OriginMapChecks.runHeadlessIfRequested(container: modelContainer)
        ShareChecks.runHeadlessIfRequested(container: modelContainer)
        ListeningProfileChecks.runHeadlessIfRequested(container: modelContainer)
        ScrobbleQueryChecks.runHeadlessIfRequested(container: modelContainer)
        WeatherGapDump.runHeadlessIfRequested(container: modelContainer)
        TitleKeysDump.runHeadlessIfRequested(container: modelContainer)
        CollageQueryChecks.runHeadlessIfRequested(container: modelContainer)
        DetailSnapshots.runHeadlessIfRequested(container: modelContainer)
        DetailDump.runHeadlessIfRequested(container: modelContainer)
        PerfChecks.runHeadlessIfRequested(container: modelContainer)
        CustomIconChecks.runHeadlessIfRequested(container: modelContainer)
        RabbitHoleChecks.runHeadlessIfRequested(container: modelContainer)
        NewMusicChecks.runHeadlessIfRequested(container: modelContainer)
        GoalsChecks.runHeadlessIfRequested(container: modelContainer)
        AutoPlaylistChecks.runHeadlessIfRequested(container: modelContainer)
        LibraryHealthChecks.runHeadlessIfRequested(container: modelContainer)
        LibraryGapsChecks.runHeadlessIfRequested()
        CompilationChecks.runHeadlessIfRequested(container: modelContainer)
        BackupCoverageChecks.runHeadlessIfRequested()
        ReleaseYearAuditChecks.runHeadlessIfRequested(container: modelContainer)
        SongsWithoutAlbumsChecks.runHeadlessIfRequested(container: modelContainer)
        DuplicateScrobblesChecks.runHeadlessIfRequested(container: modelContainer)
        UnscrobbledPlaysChecks.runHeadlessIfRequested(container: modelContainer)
        ScrobblerWatchChecks.runHeadlessIfRequested(container: modelContainer)
        WindowNoticeChecks.runHeadlessIfRequested(container: modelContainer)
        AppleMusicDetailsChecks.runHeadlessIfRequested(container: modelContainer)
        Task { @MainActor in ProgressSimulator.startIfRequested() }
        TestProfile.seedAccountIfRequested()
        TestProfile.seedRealLastfmAccountIfRequested()
        Task { @MainActor in
            TestProfile.autoConnectIfRequested()
            TestProfile.stopAfterIfRequested()
            TestProfile.switchKeyAfterIfRequested()
            TestProfile.retryAfterIfRequested()
        }
        TestProfileLauncher.optionHeldAtLaunch = NSEvent.modifierFlags.contains(.option)
        HelpChecks.runHeadlessIfRequested()
        HelpClaimChecks.runHeadlessIfRequested()
        BPMChecks.runHeadlessIfRequested()
        BPMChecks.runSeedDumpIfRequested(container: modelContainer)
        HelpClaimChecks.runStoreCheckIfRequested(container: modelContainer)
        ConsistencyChecks.runHeadlessIfRequested(container: modelContainer)
        SearchChecks.runHeadlessIfRequested(container: modelContainer)
        CalendarChecks.runHeadlessIfRequested(container: modelContainer)
        FullListenChecks.runHeadlessIfRequested(container: modelContainer)
        AlbumLengthChecks.runHeadlessIfRequested(container: modelContainer)
        TrackLengthRecheckChecks.runHeadlessIfRequested(container: modelContainer)
        WeatherPerfChecks.runHeadlessIfRequested(container: modelContainer)
        OfflineChecks.runHeadlessIfRequested(container: modelContainer)
        TimelineDebugDump.runHeadlessIfRequested(container: modelContainer)
        AlbumTurnoverDebugDump.runHeadlessIfRequested(container: modelContainer)
        AskDebugEval.runHeadlessIfRequested(container: modelContainer)
        MostRecentMostOftenDebugEval.runHeadlessIfRequested(container: modelContainer)
        TheClimbDebugEval.runHeadlessIfRequested(container: modelContainer)
        FadingFavoritesDebugEval.runHeadlessIfRequested(container: modelContainer)
        MissingDataDebugEval.runHeadlessIfRequested(container: modelContainer)
        StaleRecordDebugEval.runHeadlessIfRequested(container: modelContainer)
        SimilarSoundsDebugEval.runHeadlessIfRequested(container: modelContainer)
        LovedAuditDebugEval.runHeadlessIfRequested(container: modelContainer)
        LovedSyncDebugCheck.runHeadlessIfRequested(container: modelContainer)
        LibraryGapsDebugEval.runHeadlessIfRequested(container: modelContainer)
        TagPlanDebugEval.runHeadlessIfRequested(container: modelContainer)
        #endif
        // Whether shared cards credit the app, decided once: before the first window, so before this launch is recorded.
        let savedPlays = (try? Self.opened.container.mainContext.fetchCount(FetchDescriptor<Scrobble>())) ?? 0
        ShareSettings.settleFooterDefault(usedBefore: CrashNoticeStore.hasLaunchedBefore() || savedPlays > 0)
        // Track release dates the Release Year Audit saved before they were tied to an album are tied to it, once.
        let scopedContainer = Self.opened.container
        Task { @MainActor in TrackDateScopeMigration.runOnce(container: scopedContainer) }
        // The small activity log behind Help › Report a Problem. It stays on this Mac.
        Task { @MainActor in ActivityEvents.start() }
        Task { @MainActor in ScrobbleHistoryCache.observeHistoryChanges() }
        // Search keeps its list between searches; making it shortly after launch lets the first search open without waiting.
        GlobalSearchIndex.prewarm(container: Self.opened.container)
        let weatherContainer = Self.opened.container
        Task { @MainActor in WeatherStatus.shared.start(container: weatherContainer) }
    }

    var body: some Scene {
        WindowGroup {
            if let failure = Self.opened.failure {
                StoreErrorView(failure: failure)
                    .preferredColorScheme(appearance.colorScheme)
            } else {
                ContentView(
                    modelContainer: modelContainer,
                    nowPlayingStore: nowPlayingStore
                )
                    .preferredColorScheme(appearance.colorScheme)
            }
        }
        .modelContainer(modelContainer)
        // The first time the main window opens (no saved window position yet) it fills the screen's usable area, below the
        // menu bar and clear of the Dock. After that macOS remembers whatever size you leave it at.
        .defaultWindowPlacement { _, context in
            WindowPlacement(.center, size: context.defaultDisplay.visibleRect.size)
        }
        .commands {
            FileCommands(dataManagementCommands: dataManagementCommands)
            AppViewCommands(showsNowPlayingShelf: $showsNowPlayingShelf)
            LibraryCommands()
            UpdateCommands()
            HelpCommands()
            #if DEBUG
            DebugCommands()
            #endif
        }

        Window("Scroblytics Help", id: "help") {
            HelpView()
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 980, height: 700)

        Window("Report a Problem", id: "report-problem") {
            ReportProblemView(modelContainer: modelContainer)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 580, height: 660)

        Window("Data Management", id: "data-management") {
            VStack(spacing: 0) {
                #if DEBUG
                TestProfileStrip()
                #endif
                BackupImportView(modelContainer: modelContainer, commandState: dataManagementCommands)
            }
                .modelContainer(modelContainer)
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 620, height: 540)

        #if DEBUG
        Window("Test Profiles", id: "test-profiles") {
            TestProfilesView()
                .preferredColorScheme(appearance.colorScheme)
        }
        .defaultSize(width: 520, height: 520)
        #endif

        #if os(macOS)
            Settings {
                AppSettingsView(modelContainer: modelContainer)
                    .modelContainer(modelContainer)
                    .preferredColorScheme(appearance.colorScheme)
            }
        #endif
    }
}

private struct FileCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let dataManagementCommands: DataManagementCommandState

    var body: some Commands {
        CommandGroup(after: .importExport) {
            Button("Back Up Scroblytics Data…") { open(.backup) }
            Button("Restore Backup…") { open(.restore) }
            Divider()
            Button("Export Listening History…") { open(.exportHistory) }
        }
    }

    private func open(_ action: DataManagementAction) {
        dataManagementCommands.perform(action)
        openWindow(id: "data-management")
    }
}

private struct AppViewCommands: Commands {
    @FocusedValue(\.windowCommands) private var windowCommands
    @Binding var showsNowPlayingShelf: Bool

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            Button("Overview") { windowCommands?.navigate(to: .overview) }
                .keyboardShortcut("1")
                .disabled(windowCommands == nil)
            Button("Library") { windowCommands?.navigate(to: .library) }
                .keyboardShortcut("2")
                .disabled(windowCommands == nil)
            Button("Top Charts") { windowCommands?.navigate(to: .topCharts) }
                .keyboardShortcut("3")
                .disabled(windowCommands == nil)
            Button("Trends") { windowCommands?.navigate(to: .trends) }
                .keyboardShortcut("4")
                .disabled(windowCommands == nil)
            Button("Milestones") { windowCommands?.navigate(to: .milestones) }
                .keyboardShortcut("5")
                .disabled(windowCommands == nil)
            Button("Timeline") { windowCommands?.navigate(to: .timeline) }
                .keyboardShortcut("6")
                .disabled(windowCommands == nil)
            Button("Tools") { windowCommands?.navigate(to: .tools) }
                .keyboardShortcut("7")
                .disabled(windowCommands == nil)
            Divider()
            Toggle("Show Now Playing", isOn: $showsNowPlayingShelf)
        }
        CommandGroup(after: .pasteboard) {
            Button("Search Library…") { windowCommands?.requestSearch() }
                .keyboardShortcut("f")
                .disabled(windowCommands == nil)
        }
    }
}

private struct LibraryCommands: Commands {
    @FocusedValue(\.windowCommands) private var windowCommands

    var body: some Commands {
        CommandMenu("Library") {
            Toggle("Offline Mode", isOn: Binding(get: { Connectivity.shared.isOffline }, set: { Connectivity.shared.setOffline($0) }))
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Sync Now") { windowCommands?.requestSync() }
                .disabled(windowCommands?.isSyncing != false || Connectivity.shared.isOffline)
            Button("Full Resync") { windowCommands?.requestFullResync() }
                .disabled(windowCommands?.isSyncing != false || Connectivity.shared.isOffline)
            Button("Review Stale Records…") { windowCommands?.requestStaleRecordReview() }
                .disabled(windowCommands == nil)
            Button("Library Health…") { windowCommands?.requestLibraryHealth() }
                .disabled(windowCommands == nil)
            Divider()
            Button("Ask Library…") { windowCommands?.requestAsk() }
                .disabled(windowCommands == nil)
            SavedQueryMenu(commands: windowCommands)
        }
    }
}

/// "Check for Updates…" under the app's About item.
private struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { Task { await UpdateStore.shared.checkNowAndTell() } }
        }
    }
}

/// Replaces the Help menu's default item with the app's own Help window.
private struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Scroblytics Help") { openWindow(id: "help") }
                .keyboardShortcut("?", modifiers: .command)
            Button("Privacy Policy") { openURL(AppIdentity.privacyPolicyURL) }
            Divider()
            Button("Report a Problem…") { openWindow(id: "report-problem") }
            Button("Send Feedback…") { FeedbackMailer.compose() }
        }
    }
}

private struct AppSettingsView: View {
    let modelContainer: ModelContainer
    @AppStorage(AppearancePreference.storageKey) private var appearance = AppearancePreference.dark
    /// The tab the Settings window is on; a link elsewhere in the app (Ask's "Change in Settings") sets it before opening.
    @AppStorage(SettingsTab.storageKey) private var selectedTab = SettingsTab.general.rawValue

    var body: some View {
        VStack(spacing: 0) {
            #if DEBUG
            TestProfileStrip()
            #endif
            settingsTabs
        }
    }

    private var settingsTabs: some View {
        TabView(selection: $selectedTab) {
            AppearanceSettingsView(appearance: $appearance)
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
                .tag(SettingsTab.general.rawValue)

            SyncSetupView()
                .tabItem {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                .tag(SettingsTab.sync.rawValue)

            TempoSettingsView()
                .tabItem {
                    Label("Tempo", systemImage: "metronome")
                }
                .tag(SettingsTab.tempo.rawValue)

            AskSettingsView()
                .tabItem {
                    Label("Ask", systemImage: "sparkles")
                }
                .tag(SettingsTab.ask.rawValue)

            WeatherSettingsView()
                .tabItem {
                    Label("Weather", systemImage: "cloud.sun")
                }
                .tag(SettingsTab.weather.rawValue)

        }
        .frame(minWidth: 560, minHeight: 540)
    }
}

/// The tabs of the Settings window.
enum SettingsTab: String {
    case general, sync, tempo, ask, weather
    static let storageKey = "settings.selectedTab"
}

/// Settings › General › Sharing: how shared cards look, and what they say about you and the app.
struct SharingSettingsSection: View {
    @AppStorage(ShareSettings.showsNameKey) private var showsName = false
    @AppStorage(ShareSettings.showsAvatarKey) private var showsAvatar = false
    @AppStorage(ShareSettings.showsFooterKey) private var showsFooter = false
    @AppStorage(ShareSettings.logoKey) private var logoRaw = LastfmLogoStyle.circle.rawValue

    var body: some View {
        Section("Sharing") {
            ShareStyleControls()
            Text("The look of every card you share. The accent colours headings and highlights; colours that mean something, such as a rise, a fall or a goal’s status, stay as they are. A colour too faint to read on the chosen theme is darkened or lightened on the card.")
                .font(AppTypography.supporting)
                .foregroundStyle(.secondary)
            Toggle("Show my Last.fm name on shared cards", isOn: $showsName)
            Toggle("Include my Last.fm profile picture with my name", isOn: $showsAvatar)
                .disabled(!showsName)
            Text("The picture is fetched from Last.fm once, kept on this Mac and refreshed about once a week. It appears only on cards you share, in front of your name.")
                .font(AppTypography.supporting)
                .foregroundStyle(.secondary)
            Picker("Last.fm logo", selection: $logoRaw) {
                ForEach(LastfmLogoStyle.allCases) { Text($0.label).tag($0.rawValue) }
            }
            HStack(spacing: 8) {
                Text("Preview").font(AppTypography.supporting).foregroundStyle(.secondary)
                if (LastfmLogoStyle(rawValue: logoRaw) ?? .circle) != .none {
                    LastfmMark(size: 26, style: LastfmLogoStyle(rawValue: logoRaw) ?? .circle)
                }
                Text("your_name").font(AppTypography.supporting)
            }
            Text("The logo goes in front of your name on shared cards, and marks the Now Playing bar.")
                .font(AppTypography.supporting)
                .foregroundStyle(.secondary)
            Toggle("Show “Scroblytics” on shared cards", isOn: $showsFooter)
            Text("Your name is off until you turn it on. The Share button makes the card on this Mac; nothing is sent anywhere unless you paste it or choose a target in the Share menu.")
                .font(AppTypography.supporting)
                .foregroundStyle(.secondary)
            HelpLinkButton(articleID: "screen-sharing", title: "About Sharing")
        }
    }
}

/// Settings › General › Privacy: where the privacy policy is, and the Help article on what leaves the Mac.
struct PrivacySettingsSection: View {
    var body: some View {
        Section("Privacy") {
            Text("Scroblytics has no accounts, analytics or tracking. The policy lists what stays on your Mac and every service the app contacts.")
                .font(AppTypography.supporting)
                .foregroundStyle(.secondary)
            Link("Privacy Policy", destination: AppIdentity.privacyPolicyURL)
                .font(AppTypography.supporting)
                .help("Opens the privacy policy in your web browser.")
            HelpLinkButton(articleID: "what-leaves-your-mac", title: "What leaves your Mac")
        }
    }
}

private struct AppearanceSettingsView: View {
    @Binding var appearance: AppearancePreference
    @AppStorage(AppCalendars.weekStartKey) private var weekStartDay = WeekStart.monday.rawValue
    @AppStorage(SeasonSettings.hemisphereKey) private var hemisphere = Hemisphere.north.rawValue
    @AppStorage(SongMatchingSettings.editionNotesKey) private var foldEditionNotes = SongMatchingSettings.defaultFolding.editionNotes
    @AppStorage(SongMatchingSettings.recordingVersionsKey) private var foldRecordingVersions = SongMatchingSettings.defaultFolding.recordingVersions
    @AppStorage(SongMatchingSettings.contentRatingsKey) private var foldContentRatings = SongMatchingSettings.defaultFolding.contentRatings

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Color scheme", selection: $appearance) {
                    Label("Light", systemImage: "sun.max.fill")
                        .tag(AppearancePreference.light)
                    Label("Dark", systemImage: "moon.stars.fill")
                        .tag(AppearancePreference.dark)
                }
                .pickerStyle(.segmented)

                Text("Choose how Scroblytics appears across all windows.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
            }

            Section("Network") {
                Toggle("Offline mode", isOn: Binding(get: { Connectivity.shared.isOffline }, set: { Connectivity.shared.setOffline($0) }))

                Text("Stops syncing and every online lookup (Last.fm, Deezer, MusicBrainz, artwork, cloud Ask engines), and keeps everything already on your Mac working. Remembered when you quit. If a connection fails, Scroblytics offers to switch it on for you.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                HelpLinkButton(articleID: "offline-mode", title: "What Offline mode does")
            }

            Section("Song matching") {
                Toggle("Count remasters and other edition notes as the same song", isOn: $foldEditionNotes)
                Text("“Song (Remastered)”, “Song - Mono” and “Song (Deluxe Edition)” are matched with “Song”. Off, each title is its own song, so a remaster you own and the original you scrobbled show up as two.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                Toggle("Count instrumental and acoustic versions as the same song", isOn: $foldRecordingVersions)
                Text("“Song (Instrumental)” and “Song (Acoustic)” are matched with “Song”. Off (the default), they are different songs, because they are different recordings.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                Toggle("Count explicit and clean versions as the same song", isOn: $foldContentRatings)
                Text("“Song [Explicit]” and “Song (Clean)” are matched with “Song”. Off, the explicit and the clean title are different songs.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                Text("Applies to Library Gaps, Loved Status Audit, playlist export, Tag Management, track lengths and New Music. Case, punctuation, “&” and “and” and “feat.” credits never make a different song. Comparing an album’s tracklist with your scrobbles always ignores these notes, since the two come from different services. Library Gaps updates at its next check.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                HelpLinkButton(articleID: "metrics-song-matching", title: "How songs are matched")
            }

            SharingSettingsSection()
            PrivacySettingsSection()
            BackupSettingsSection()
            SupportSettingsSection()

            UpdateSettingsSection()

            Section("Dates") {
                Picker("Week starts on", selection: $weekStartDay) {
                    ForEach(WeekStart.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: weekStartDay) { NotificationCenter.default.post(name: .weekStartDidChange, object: nil) }

                Text("Used wherever the app groups plays into weeks: Timeline, Trends, Active weeks, “this week” in Query and Ask, and Time Machine. Last.fm’s own weeks start on Friday. Changing it never alters your data.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)

                Picker("Seasons", selection: $hemisphere) {
                    ForEach(Hemisphere.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Text("Decides which months are winter, spring, summer and autumn in Query and Ask: December–February is winter in the northern hemisphere and June–August in the southern. Changing it never alters your data.")
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
