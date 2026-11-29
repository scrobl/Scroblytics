import SwiftUI

/// The notices stacked under the toolbar. Everything shown there goes through this view.
///
/// To find out how small the window may be, SwiftUI offers its content no width at all and asks how tall it would then be. A notice
/// whose sentence wraps answers with a column of tiny lines thousands of points tall; that became the window's minimum height, and
/// macOS could then force the window far off the bottom of the screen. So the stack is never measured narrower than
/// `NoticeWidthFloor.width`. At any width the window can really have, the notices lay out exactly as they would without this.
struct WindowNotices<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        NoticeWidthFloor { VStack(spacing: 0) { content } }
    }
}

/// Offers its one subview at least `width` points when asked for a size, however little it was offered itself.
struct NoticeWidthFloor: Layout {
    /// Comfortably below the narrowest main window, and wide enough that no notice needs more than a few lines.
    nonisolated static let width: CGFloat = 480

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let size = subview.sizeThatFits(ProposedViewSize(width: proposal.width.map { max($0, Self.width) }, height: proposal.height))
        // The height is the one at the floor; the width stays within what was offered, so the floor never widens the window.
        return CGSize(width: proposal.width.map { min(size.width, $0) } ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}
