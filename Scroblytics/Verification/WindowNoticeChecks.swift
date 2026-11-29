#if DEBUG
import AppKit
import SwiftData
import SwiftUI

/// `SCROBLYTICS_WINDOWNOTICES_CHECK=1` (with `SCROBLYTICS_STORE_PATH` on a scratch path): no notice under the toolbar (nor the Now
/// Playing bar or Library's letter column) can make the window's minimum height large. Each is measured the way SwiftUI measures a window's smallest size,
/// by offering it no width, and a window holding them all is asked for its minimum. Made-up data; nothing is shown on screen.
enum WindowNoticeChecks {
    /// More than any notice needs at the narrowest width it is measured at, and far less than a notice wrapping into a column.
    private static let tallestAllowed: CGFloat = 150
    private static let windowWidth: CGFloat = 704
    private static let pageHeight: CGFloat = 300

    @MainActor
    static func runHeadlessIfRequested(container: ModelContainer) {
        guard ProcessInfo.processInfo.environment["SCROBLYTICS_WINDOWNOTICES_CHECK"] != nil else { return }
        HeadlessTask.run("windownotices-check") {
            var failures = 0
            func check(_ label: String, _ ok: Bool, _ detail: String = "") {
                print((ok ? "PASS  " : "FAIL  ") + label + (detail.isEmpty || ok ? "" : "  [\(detail)]"))
                if !ok { failures += 1 }
            }
            let notices = madeUpNotices(container: container)

            var tallestUnguarded: CGFloat = 0
            for (name, notice) in notices {
                let unguarded = height(VStack(spacing: 0) { notice }, offeredWidth: 0)
                tallestUnguarded = max(tallestUnguarded, unguarded)
                let guarded = height(WindowNotices { notice }, offeredWidth: 0)
                print("      \(name): \(Int(unguarded)) pt alone, \(Int(guarded)) pt as shown in the window")
                check("\(name) stays short when offered no width", guarded <= tallestAllowed, "\(Int(guarded)) pt")
                for width in [windowWidth, 900, 1512] {
                    let before = size(VStack(spacing: 0) { notice }, offeredWidth: width)
                    let after = size(WindowNotices { notice }, offeredWidth: width)
                    check("\(name) is the same size as before at \(Int(width)) pt",
                          abs(before.height - after.height) < 0.5 && abs(before.width - after.width) < 0.5, "\(before) then \(after)")
                }
            }
            // If SwiftUI ever stopped measuring this way, the checks above would pass without proving anything.
            check("the measurement still sees the problem: some notice alone grows very tall", tallestUnguarded > 1000, "\(Int(tallestUnguarded)) pt")

            let together = await windowMinimum(
                Color.clear.frame(minWidth: windowWidth, minHeight: pageHeight).safeAreaInset(edge: .top, spacing: 0) {
                    WindowNotices { ForEach(notices.indices, id: \.self) { notices[$0].1 } }
                }
            )
            check("a window showing every notice at once can still be made short", together.height <= pageHeight + 600, "\(Int(together.height)) pt")
            check("the notices don't widen the window", together.width <= windowWidth, "\(Int(together.width)) pt")

            let playing = NowPlayingTrack(artist: "Artist With A Rather Long Name", album: "An Album With A Rather Long Title", track: "A Track With A Rather Long Title", imageURL: nil)
            let shelf = height(NowPlayingShelf(track: playing, onOpen: {}, onDismiss: {}).environment(FlaggedTracksStore()).modelContainer(container), offeredWidth: 0)
            check("the Now Playing bar stays short when offered no width", shelf <= tallestAllowed, "\(Int(shelf)) pt")

            let letters = AZJumpStrip(availableLetters: ["A", "B"], onSelect: { _ in })
            let shortest = height(letters, offeredWidth: 0)
            check("Library's letter column can be made short", shortest <= tallestAllowed, "\(Int(shortest)) pt")
            let roomy = NSHostingController(rootView: letters).sizeThatFits(in: CGSize(width: 100, height: 900)).height
            check("Library's letter column shows every letter when there is room", roomy > 400 && roomy < 500, "\(Int(roomy)) pt")

            // The window only benefits while its notices really go through the guarded stack.
            let contentView = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "ContentView.swift")
            let source = try String(contentsOf: contentView, encoding: .utf8)
            check("the main window puts its notices in WindowNotices", source.range(of: #"safeAreaInset\(edge: \.top, spacing: 0\) \{\s*WindowNotices \{"#, options: .regularExpression) != nil)
            HeadlessTask.finish(failures)
        }
    }

    /// Every notice whose words wrap, with the longest wording it can have, and one that doesn't.
    @MainActor
    private static func madeUpNotices(container: ModelContainer) -> [(String, AnyView)] {
        let since = Date(timeIntervalSinceNow: -2 * 86_400)
        let release = ReleaseInfo(version: AppVersion("9.9.9")!, tag: "v9.9.9", pageURL: URL(string: "https://github.com/scrobl/Scroblytics/releases/tag/v9.9.9")!, isPrerelease: true)
        let recheck = PendingRecheck(reason: .fewerHereThanLastfm(onThisMac: 1_000, onLastfm: 2_000), remoteTotal: 2_000, unexplained: 1_000, windowDays: 15)
        let backupFailure = BackupReminder.automaticFailed(reason: "the backup folder can’t be found. Choose it again in Settings.")
        return [
            ("scrobbling warning", AnyView(ScrobblerWatchStripContent(count: 12, since: since, scrobblable: 5, onReview: {}, onDismiss: {}, onTurnOff: {}))),
            ("history re-check", AnyView(RecheckStrip(container: container, isSyncing: false, onCheckNow: {}, pending: recheck))),
            ("built-in key offer", AnyView(BuiltInKeyOfferLine(failed: false, onSwitch: {}, onNotNow: {}))),
            ("update", AnyView(UpdateStripLine(current: AppVersion("0.9.0")!, release: release, onView: {}, onSkip: {}, onDismiss: {}))),
            ("backup reminder", AnyView(BackupReminderLine(reminder: .neverBackedUp, onBackUp: {}, onLater: {}, onTurnOff: {}))),
            ("backup failure", AnyView(BackupReminderLine(reminder: backupFailure, onBackUp: {}, onLater: {}, onTurnOff: {}))),
            ("crash notice", AnyView(CrashNoticeLine(onReport: {}, onDismiss: {}))),
            ("Keychain problem", AnyView(CredentialsProblemBar(status: errSecInteractionNotAllowed, onTryAgain: {}))),
        ]
    }

    @MainActor
    private static func size<V: View>(_ view: V, offeredWidth: CGFloat) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: offeredWidth, height: 0))
    }

    @MainActor
    private static func height<V: View>(_ view: V, offeredWidth: CGFloat) -> CGFloat {
        size(view, offeredWidth: offeredWidth).height
    }

    /// The smallest content size a window showing `view` allows.
    @MainActor
    private static func windowMinimum<V: View>(_ view: V) async -> CGSize {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(120))
            window.layoutIfNeeded()
        }
        return window.contentMinSize
    }
}
#endif
