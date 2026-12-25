import SwiftData
import SwiftUI

/// The report's place in the Tools navigation stack.
struct LibraryHealthRoute: Hashable {
    /// Start the first check as the page opens.
    var runFirstCheck = false
}

extension HealthCheck {
    /// The tool a finding opens; nil where the row has its own action instead.
    var tool: ToolDescriptor.Kind? {
        switch self {
        case .unscrobbled: .unscrobbledPlays
        case .playlists: .autoPlaylists
        case .duplicates: .duplicateScrobbles
        case .loved, .staleLoves: .lovedStatusAudit
        case .releaseDate, .albumMatch, .mergedEditions, .songLengths, .albumPictures: .missingData
        case .releaseYear: .releaseYearAudit
        case .oddNames: .nameCorrections
        case .unmatchedTracks: .unmatchedTracks
        case .noAlbum: .songsWithoutAlbums
        case .libraryGaps: .libraryGaps
        case .goals: .goals
        case .backup, .sync, .historyRecheck, .originChanged, .staleRecords: nil
        }
    }
}

/// The card at the top of the Tools page: what the last check found, in one line, and the way into the report.
struct LibraryHealthHeader: View {
    let container: ModelContainer
    /// Shows the report; `runNow` starts a check as it opens.
    let onOpen: (_ runNow: Bool) -> Void

    private var store: LibraryHealthStore { .shared }

    var body: some View {
        let report = store.report
        HStack(alignment: .center, spacing: 12) {
            icon(report)
            VStack(alignment: .leading, spacing: 3) {
                Text("Library health").font(AppTypography.sectionTitle)
                Text(line(report))
                    .font(AppTypography.supporting)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if store.state.lastCheckedAt == nil && store.running == nil {
                Button("Run First Check") { onOpen(true) }.buttonStyle(.borderedProminent)
            } else {
                Button(report.attention.isEmpty && report.changed.isEmpty && report.worthALook.isEmpty ? "View" : "Review") { onOpen(false) }
            }
        }
        .padding(14)
        .background(.background.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.75), lineWidth: 1) }
        .onAppear { store.load(container: container) }
    }

    @ViewBuilder
    private func icon(_ report: HealthReport) -> some View {
        if store.running != nil {
            ProgressView().controlSize(.small).frame(width: 24)
        } else if store.state.lastCheckedAt == nil {
            Image(systemName: "stethoscope").font(.title2).foregroundStyle(.secondary).frame(width: 24)
        } else {
            let tone: HealthTone = !report.attention.isEmpty ? .attention : (report.changed.isEmpty && report.worthALook.isEmpty ? .clear : .look)
            Image(systemName: tone.symbol).font(.title2).foregroundStyle(tone.color).frame(width: 24)
        }
    }

    private func line(_ report: HealthReport) -> String {
        if let running = store.running { return "Checking \(running.shortName)…" }
        guard let checked = store.state.lastCheckedAt else {
            return "Checks your history, albums and backups for things worth fixing. Nothing is changed."
        }
        return report.headline(checkedAt: checked)
    }
}

/// The full report: what was found, grouped, each row opening to examples and a way into the tool that deals with it.
struct LibraryHealthReportView: View {
    let modelContainer: ModelContainer
    var runFirstCheck = false
    /// Back to the Tools page.
    let onBack: () -> Void
    /// Opens a finding's tool.
    let onOpenTool: (HealthCheck) -> Void

    /// Opens an artist's page (from a finding about artists).
    var onOpenArtist: (String) -> Void = { _ in }
    /// Rows already open when the page appears (for pictures of the layout).
    var initiallyExpanded: Set<HealthCheck> = []

    @Environment(LibraryGapBadgeStore.self) private var gapBadges
    @State private var expanded: Set<HealthCheck> = []

    private var store: LibraryHealthStore { .shared }

    var body: some View {
        let report = store.report
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if store.state.lastCheckedAt == nil && store.running == nil {
                    start
                } else {
                    if store.running == nil, report.attention.isEmpty, report.changed.isEmpty, report.worthALook.isEmpty, report.failed.isEmpty {
                        Label(report.skipped.isEmpty ? "Nothing needs your attention." : "Nothing found by the checks that ran.", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(HealthTone.clear.color)
                            .font(AppTypography.contentTitle)
                    }
                    findingGroup("Needs attention", .attention, report.attention)
                    findingGroup("Changed since last check", .changed, report.changed)
                    findingGroup("Worth a look", .look, report.worthALook)
                    summaryGroup("Couldn’t check", .failed, report.failed, trailing: { _ in "Failed" }) { store.state[$0]?.message ?? "Something went wrong" }
                    summaryGroup("All clear", .clear, report.clean, trailing: { _ in "None found" }) { $0.looksFor }
                    summaryGroup("Skipped", .muted, report.skipped,
                                 note: "Music isn’t open, so these couldn’t read your library. Scroblytics doesn’t open it for you: open Music, then check again.",
                                 trailing: { _ in "Music closed" }) { $0.looksFor }
                    summaryGroup("Set aside", .muted, report.setAside, note: "Hidden with Not Now until something new turns up in them.",
                                 showHidden: true, trailing: { (store.state[$0]?.count ?? 0).formatted() }) { $0.looksFor }
                    summaryGroup("Not checked yet", .muted, report.notChecked, note: "Press Check Again to include these.",
                                 trailing: { _ in "—" }) { $0.looksFor }
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Library health")
        .task {
            store.load(container: modelContainer)
            expanded.formUnion(initiallyExpanded)
            // Results from an earlier day are checked again, so deadlines aren't read off old answers. The first run waits to be asked.
            let checked = store.state.lastCheckedAt
            if checked.map({ !Calendar.current.isDate($0, inSameDayAs: Date()) }) ?? runFirstCheck { await checkAll() }
        }
    }

    private func checkAll() async {
        await store.runAll(container: modelContainer)
        // The library gap check may have changed which songs are marked as not in the library.
        await gapBadges.load(container: modelContainer, force: true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onBack) { Label("Tools", systemImage: "chevron.left") }
                .buttonStyle(.link)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { titleBlock; Spacer(); controls }
                VStack(alignment: .leading, spacing: 10) { titleBlock; controls }
            }
        }
    }

    private var titleBlock: some View {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Library health").font(AppTypography.pageTitle)
                    if let running = store.running {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Checking \(running.shortName)…")
                        }
                        .font(AppTypography.supporting).foregroundStyle(.secondary)
                    } else if let checked = store.state.lastCheckedAt {
                        Text("Checked \(HealthReport.day(checked)) at \(checked.formatted(date: .omitted, time: .shortened))")
                            .font(AppTypography.supporting).foregroundStyle(.secondary)
                    }
                }
                .fixedSize()
    }

    @ViewBuilder
    private var controls: some View {
        if store.state.lastCheckedAt != nil {
            HStack(spacing: 10) {
                mostPlayedPicker
                Button("Check Again", systemImage: "arrow.clockwise") { Task { await checkAll() } }
            }
            .fixedSize()
            .disabled(store.running != nil)
        }
    }

    private var mostPlayedPicker: some View {
        Picker("Most played", selection: Binding(
            get: { store.state.mostPlayedLimit },
            set: { limit in Task { await store.setMostPlayed(limit, container: modelContainer) } }
        )) {
            ForEach(HealthState.mostPlayedChoices, id: \.self) { limit in
                Text(limit > 0 ? "Top \(limit.formatted())" : "All").tag(limit)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .help("Release dates, album matches, song lengths, album pictures, library gaps and artist origins count only your most-played albums, songs and artists.")
    }

    private var start: some View {
        VStack(spacing: 12) {
            Image(systemName: "stethoscope").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("Checks your history, albums, library and backups for things worth fixing. Nothing is changed.")
                .multilineTextAlignment(.center)
            Text("Open Music first to include the checks that read your library.")
                .font(AppTypography.supporting).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Run First Check") { Task { await checkAll() } }.buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    /// A group of checks that found something: each row opens to examples.
    @ViewBuilder
    private func findingGroup(_ title: String, _ tone: HealthTone, _ checks: [HealthCheck]) -> some View {
        if !checks.isEmpty {
            groupCard(title, tone, count: checks.count, note: nil, showHidden: false) {
                ForEach(checks) { check in
                    if let record = store.state[check] { row(check, record, tone) }
                    if check != checks.last { Divider() }
                }
            }
        }
    }

    /// A group of checks with nothing to open: what each looks for and how it came out.
    @ViewBuilder
    private func summaryGroup(_ title: String, _ tone: HealthTone, _ checks: [HealthCheck], note: String? = nil, showHidden: Bool = false,
                              trailing: @escaping (HealthCheck) -> String, subtitle: @escaping (HealthCheck) -> String) -> some View {
        if !checks.isEmpty {
            groupCard(title, tone, count: checks.count, note: note, showHidden: showHidden) {
                ForEach(checks) { check in
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: tone.symbol).font(.callout).foregroundStyle(tone.color).frame(width: 14)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(check.name).font(AppTypography.contentTitle)
                            Text(subtitle(check)).font(AppTypography.supporting).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Text(trailing(check)).font(AppTypography.supporting.weight(.medium)).foregroundStyle(tone.color).fixedSize()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                    if check != checks.last { Divider() }
                }
            }
        }
    }

    private func groupCard(_ title: String, _ tone: HealthTone, count: Int, note: String?, showHidden: Bool,
                           @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: tone.symbol).foregroundStyle(tone.color)
                Text(title).font(AppTypography.sectionTitle)
                Text(count.formatted()).font(AppTypography.supporting.weight(.semibold)).foregroundStyle(tone.color)
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(tone.color.opacity(0.14), in: Capsule())
                if showHidden {
                    Spacer()
                    Button("Show All") { store.showSetAside() }.buttonStyle(.link).font(AppTypography.supporting)
                }
            }
            if let note { Text(note).font(AppTypography.supporting).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            VStack(spacing: 0) { rows() }
                .background(tone.color.opacity(tone == .muted ? 0.03 : 0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(tone.color.opacity(tone == .muted ? 0.25 : 0.4), lineWidth: 1)
                }
                .overlay(alignment: .leading) {
                    UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, style: .continuous)
                        .fill(tone.color.opacity(tone == .muted ? 0.4 : 0.85)).frame(width: 4)
                }
        }
    }

    private func row(_ check: HealthCheck, _ record: HealthRecord, _ tone: HealthTone) -> some View {
        let isOpen = expanded.contains(check)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if isOpen { expanded.remove(check) } else { expanded.insert(check) }
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(check.title).font(AppTypography.contentTitle)
                        Text(record.subtitle).font(AppTypography.supporting).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if record.newCount > 0 { tag("\(record.newCount.formatted()) new", tint: HealthTone.changed.color) }
                    if let place = check.fixElsewhere { tag(place.tag, tint: .secondary) }
                    Text(record.count.formatted())
                        .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(tone.color)
                        .frame(minWidth: 36, alignment: .trailing)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Hides the examples" : "Shows examples")
            if isOpen { detail(check, record) }
        }
    }

    private func tag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(AppTypography.compactMetadata.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private func detail(_ check: HealthCheck, _ record: HealthRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(record.examples.enumerated()), id: \.offset) { _, example in
                    VStack(alignment: .leading, spacing: 1) {
                        // A finding about one thing has said it already, in the row's own second line.
                        if let artist = example.artist {
                            Button(example.title) { onOpenArtist(artist) }
                                .buttonStyle(.link).font(AppTypography.metadata).lineLimit(1)
                                .help("Open \(artist)")
                        } else if example.title != record.subtitle {
                            Text(example.title).font(AppTypography.metadata).fixedSize(horizontal: false, vertical: true)
                        }
                        if !example.detail.isEmpty {
                            Text(example.detail).font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                if record.count > record.examples.count {
                    Text("and \((record.count - record.examples.count).formatted()) more")
                        .font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                }
            }
            if let note = record.note {
                Text(note).font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                action(check)
                if check == .originChanged {
                    Button("Looks Right") {
                        store.acceptOriginChanges(container: modelContainer)
                        if store.state[check]?.status != .found { expanded.remove(check) }
                    }
                    .disabled(store.running != nil)
                    .help("The new places are right: stop listing these changes")
                } else {
                    Button("Not Now") {
                        expanded.remove(check)
                        store.putAside(check)
                    }
                    .help("Hide this until something new turns up in it.")
                }
            }
            .controlSize(.small)
        }
        .padding(.leading, 34).padding(.trailing, 12).padding(.bottom, 12)
    }

    @ViewBuilder
    private func action(_ check: HealthCheck) -> some View {
        if let kind = check.tool, let descriptor = ToolDescriptor.all.first(where: { $0.id == kind }) {
            Button("Open \(descriptor.name)") { onOpenTool(check) }
                .buttonStyle(.borderedProminent)
        } else if check == .sync {
            Button("Sync Now") { NotificationCenter.default.post(name: .syncRequested, object: nil) }
                .buttonStyle(.borderedProminent)
        } else if check == .backup {
            BackupSettingsLink()
        } else if check == .staleRecords {
            Button("Review Stale Records…") { NotificationCenter.default.post(name: .staleRecordReviewRequested, object: nil) }
                .buttonStyle(.borderedProminent)
        } else if check == .historyRecheck {
            Button("Check Whole History") {
                NotificationCenter.default.post(name: .syncRecheckRequested, object: nil)
                Task { await store.recheck(.historyRecheck, container: modelContainer) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(Connectivity.shared.isOffline)
            .help(Connectivity.shared.isOffline ? "Offline mode is on. Go online to check." : "Read your whole history from Last.fm and reconcile it")
        }
    }
}

/// Opens Settings on the tab that holds backups.
private struct BackupSettingsLink: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general.rawValue

    var body: some View {
        SettingsLink { Text("Open Backup Settings") }
            .simultaneousGesture(TapGesture().onEnded { settingsTab = SettingsTab.general.rawValue })
            .buttonStyle(.borderedProminent)
    }
}

/// The colour each part of the report is drawn in: red needs attention, blue is new since the last check, orange is worth a look,
/// yellow couldn't be checked, green found nothing, grey was skipped, set aside or not checked.
enum HealthTone {
    case attention, changed, look, failed, clear, muted

    var color: Color {
        switch self {
        case .attention: .red
        case .changed: .blue
        case .look: .orange
        case .failed: .yellow
        case .clear: .green
        case .muted: .gray
        }
    }

    var symbol: String {
        switch self {
        case .attention: "exclamationmark.circle.fill"
        case .changed: "arrow.left.arrow.right.circle.fill"
        case .look: "eye.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .clear: "checkmark.circle.fill"
        case .muted: "minus.circle.fill"
        }
    }
}
