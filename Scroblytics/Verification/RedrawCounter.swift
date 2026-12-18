#if DEBUG
import Foundation
import os

/// DEBUG only: how often chosen screens are redrawn, and what asked them to refresh, to find what keeps tooltips from appearing (a
/// tooltip waits for the pointer to rest, and a redraw under it starts the wait again).
///
/// Every few seconds in which something was redrawn it adds one line to `~/Library/Logs/Scroblytics/redraws.log` (in a test profile, the
/// profile's own home): the redraws per view, the refresh triggers seen, and the background jobs running at the time. Nothing else is
/// read or written. SwiftUI's own reasons for each redraw go to the unified log (subsystem `com.apple.SwiftUI`, category
/// "Changed Body Properties") through `_logChanges()` at the same places. Off in headless checks (a scratch `SCROBLYTICS_STORE_PATH`).
@MainActor
enum RedrawCounter {
    /// How long each line covers.
    static let interval: Duration = .seconds(5)
    /// The background jobs running now; set by the main window.
    static var activeJobs: (@MainActor () -> [String])?

    private static let isOn = ProcessInfo.processInfo.environment["SCROBLYTICS_STORE_PATH"] == nil
    private static let fileURL = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs/Scroblytics/redraws.log")
    private static let log = Logger(subsystem: AppIdentity.bundleID, category: "Redraws")
    private static var counts: [String: Int] = [:]
    private static var triggers: [String: Int] = [:]
    private static var flushPending = false

    /// A view's body ran. Call from the body: `let _ = RedrawCounter.tick("Overview")`.
    static func tick(_ view: String) {
        guard isOn else { return }
        counts[view, default: 0] += 1
        scheduleFlush()
    }

    /// Something asked a screen to refresh (a notification it listens to).
    static func trigger(_ what: String) {
        guard isOn else { return }
        triggers[what, default: 0] += 1
        scheduleFlush()
    }

    private static func scheduleFlush() {
        guard !flushPending else { return }
        flushPending = true
        Task { @MainActor in
            try? await Task.sleep(for: interval)
            flush()
        }
    }

    private static func flush() {
        flushPending = false
        guard !counts.isEmpty || !triggers.isEmpty else { return }
        func list(_ values: [String: Int]) -> String {
            values.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
        }
        let jobs = activeJobs?() ?? []
        let line = [
            Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted)),
            "redraws: " + (counts.isEmpty ? "none" : list(counts)),
            "triggers: " + (triggers.isEmpty ? "none" : list(triggers)),
            "background: " + (jobs.isEmpty ? "none" : jobs.sorted().joined(separator: ", ")),
        ].joined(separator: " · ")
        counts = [:]
        triggers = [:]
        log.debug("\(line, privacy: .public)")
        append(line + "\n")
    }

    private static func append(_ text: String) {
        let manager = FileManager.default
        try? manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Kept small: past 1 MB the older half goes.
        if let size = (try? manager.attributesOfItem(atPath: fileURL.path))?[.size] as? Int, size > 1_000_000,
           let data = try? Data(contentsOf: fileURL) {
            let tail = data.suffix(500_000)
            let start = tail.firstIndex(of: UInt8(ascii: "\n")).map { tail.index(after: $0) } ?? tail.startIndex
            try? Data(tail[start...]).write(to: fileURL)
        }
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL)
        }
    }
}
#endif
