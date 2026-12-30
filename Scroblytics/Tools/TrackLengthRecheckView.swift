import SwiftUI
import SwiftData

/// Missing Data › Duration: how many lengths were found before lookups were limited to the same song, the button that looks them up
/// again, and what came of it. Nothing at all when there are none.
struct TrackLengthRecheckCard: View {
    let recheck: TrackLengthRecheck
    let container: ModelContainer
    @State private var showingResults = false

    var body: some View {
        if let record = recheck.record, let remaining = recheck.remaining, remaining > 0 || record.checked > 0 {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Self.title(remaining: remaining, record: record, isRunning: recheck.isRunning)).font(AppTypography.entitySubtitle.weight(.semibold))
                    Text(Self.detail(remaining: remaining, record: record, isRunning: recheck.isRunning))
                        .font(AppTypography.compactMetadata).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let reason = recheck.stopReason {
                        Text(reason).font(AppTypography.compactMetadata).foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 12)
                if recheck.isRunning {
                    ProgressView(value: Double(record.checked), total: Double(max(1, record.checked + remaining))).frame(width: 110)
                }
                if !record.changed.isEmpty || !record.unconfirmed.isEmpty {
                    Button("See Results") { showingResults = true }.buttonStyle(.bordered)
                }
                if recheck.isRunning {
                    Button("Stop") { recheck.stop() }.buttonStyle(.bordered)
                        .help("What has been re-checked is kept. Continue goes on from there.")
                } else if remaining > 0 {
                    Button(record.checked > 0 ? "Continue" : "Re-check") { recheck.start(container: container) }
                        .buttonStyle(.bordered)
                        .disabled(Connectivity.shared.isOffline)
                        .help("Takes the length from your Apple Music library where it has the song, and looks the rest up on Deezer again, the longest first. Runs in the background while you use the rest of the app.")
                }
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.separator.opacity(0.4), lineWidth: 1) }
            .sheet(isPresented: $showingResults) { TrackLengthRecheckResults(record: record, container: container) }
        }
    }

    static func title(remaining: Int, record: TrackLengthRecheck.Record, isRunning: Bool) -> String {
        if isRunning { return "Re-checking older lengths · \(remaining.formatted()) left" }
        if remaining == 0 { return "Older lengths re-checked" }
        return "\(remaining.formatted()) older length\(remaining == 1 ? "" : "s") to re-check"
    }

    static func detail(remaining: Int, record: TrackLengthRecheck.Record, isRunning: Bool) -> String {
        if record.checked == 0, !isRunning {
            return "These were found online before the app made sure a result was the same song, so some may be another song’s length and throw off Time listened. Lengths you entered aren’t touched. \(estimate(remaining))"
        }
        return "\(record.checked.formatted()) re-checked, \(record.changed.count.formatted()) corrected, \(record.unconfirmed.count.formatted()) not found this time and left as they were."
    }

    /// About seven songs a second, as measured.
    static func estimate(_ songs: Int) -> String {
        let minutes = Int((Double(songs) / 7 / 60).rounded(.up))
        return minutes <= 1 ? "Takes about a minute." : "Takes about \(minutes.formatted()) minutes, in the background."
    }
}

/// The songs whose length changed, and the ones that couldn't be found again, each opening the length editor.
struct TrackLengthRecheckResults: View {
    let record: TrackLengthRecheck.Record
    let container: ModelContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var kind: Kind = .changed
    @State private var editing: TrackLengthRecheck.Song?
    /// Songs with a length the person entered since, which settles them.
    @State private var entered: Set<String> = []

    enum Kind: Hashable { case changed, unconfirmed }

    init(record: TrackLengthRecheck.Record, container: ModelContainer, kind: Kind? = nil) {
        self.record = record
        self.container = container
        _kind = State(initialValue: kind ?? (record.changed.isEmpty ? .unconfirmed : .changed))
    }

    /// Biggest correction first; for the ones not found, the longest first, where a wrong length does the most harm.
    static func ordered(_ songs: [TrackLengthRecheck.Song]) -> [TrackLengthRecheck.Song] {
        songs.sorted { a, b in
            let x = a.new.map { abs($0 - a.old) } ?? a.old, y = b.new.map { abs($0 - b.old) } ?? b.old
            return x != y ? x > y : a.id < b.id
        }
    }

    private var unconfirmed: [TrackLengthRecheck.Song] {
        record.unconfirmed.filter { !entered.contains(DurationEngine.cacheKey(artist: $0.artist, track: $0.track)) }
    }

    var body: some View {
        let changed = record.changed, unconfirmed = unconfirmed
        VStack(alignment: .leading, spacing: 12) {
            Text("Re-checked Lengths").font(AppTypography.sectionTitle)
            Picker("Show", selection: $kind) {
                Text("Corrected (\(changed.count.formatted()))").tag(Kind.changed)
                Text("Not Found (\(unconfirmed.count.formatted()))").tag(Kind.unconfirmed)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text(kind == .changed
                ? "The old length belonged to another song or another recording. Click a song to enter a length yourself."
                : "Deezer has no result that is clearly the same song, so the old length was kept. It may be right or wrong: click a song to enter it yourself.")
                .font(AppTypography.supporting).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let shown = Self.ordered(kind == .changed ? changed : unconfirmed)
            if shown.isEmpty {
                ContentUnavailableView("None", systemImage: "checkmark.circle").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { song in
                            Button { editing = song } label: { row(song) }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 620, height: 560)
        .task { await loadEntered() }
        .sheet(item: $editing) { song in
            TrackDurationEditView(
                artist: song.artist, track: song.track, album: song.album, detectedSeconds: song.new ?? song.old,
                currentOverrideSeconds: TrackRows.first(artist: song.artist, track: song.track, context: modelContext)?.durationOverrideSeconds,
                modelContext: modelContext,
                onSaved: { DurationEngine.announceChange(); Task { await loadEntered() } }
            )
        }
    }

    private func row(_ song: TrackLengthRecheck.Song) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(song.track).lineLimit(1)
                Text(song.artist).font(AppTypography.compactMetadata).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            if let new = song.new {
                Text(DurationEngine.formatDuration(song.old)).foregroundStyle(.secondary).strikethrough()
                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary).accessibilityLabel("now")
                Text(DurationEngine.formatDuration(new)).frame(minWidth: 52, alignment: .trailing)
            } else {
                Text(DurationEngine.formatDuration(song.old))
            }
        }
        .monospacedDigit()
        .padding(.vertical, 6).padding(.horizontal, 4)
        .contentShape(Rectangle())
    }

    private func loadEntered() async {
        let container = container
        entered = await offMain { Set(DurationEngine.loadSnapshot(context: ModelContext(container)).overrides.keys) }
    }
}
