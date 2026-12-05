import AppKit
import SwiftUI

/// Turns a card into pixels. Main actor (SwiftUI's renderer is); pictures are loaded before it starts.
@MainActor
enum ShareRenderer {
#if DEBUG
    /// Draws every card in this style whatever its options say, so the gallery (`SCROBLYTICS_SHARE_GALLERY`) can draw all of them in another.
    static var styleOverride: ShareStyle?
#endif

    /// The PNG for `card` at `options.size` times `scale` (2 gives 2160 × 2160 for a square card).
    static func png(card: ShareCard, options: ShareOptions, identity: ShareIdentity, images: [String: NSImage], scale: CGFloat = 2) -> Data? {
        // Straight from the renderer's bitmap: going through an NSImage's TIFF and back kept a full copy of the picture alive for every
        // export (about 30 MB at full size, never given back).
        guard let bitmap = cgImage(card: card, options: options, identity: identity, images: images, scale: scale) else { return nil }
        return NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
    }

    static func nsImage(card: ShareCard, options: ShareOptions, identity: ShareIdentity, images: [String: NSImage], scale: CGFloat) -> NSImage? {
        drawn(card: card, options: options, identity: identity, images: images, scale: scale) { $0.nsImage }
    }

    private static func cgImage(card: ShareCard, options: ShareOptions, identity: ShareIdentity, images: [String: NSImage], scale: CGFloat) -> CGImage? {
        drawn(card: card, options: options, identity: identity, images: images, scale: scale) { $0.cgImage }
    }

    /// Draws with the appearance that matches the card's theme, so that colours which follow light and dark mode come out for the card
    /// rather than for the app.
    private static func drawn<Image>(card: ShareCard, options: ShareOptions, identity: ShareIdentity, images: [String: NSImage], scale: CGFloat, take: (ImageRenderer<ShareCardView>) -> Image?) -> Image? {
        var options = options
#if DEBUG
        if let styleOverride { options.style = styleOverride }
#endif
        var result: Image?
        func draw() { result = take(renderer(card: card, options: options, identity: identity, images: images, scale: scale)) }
        if let appearance = NSAppearance(named: options.style.theme == .light ? .aqua : .darkAqua) {
            appearance.performAsCurrentDrawingAppearance { draw() }
        } else {
            draw()
        }
        return result
    }

    private static func renderer(card: ShareCard, options: ShareOptions, identity: ShareIdentity, images: [String: NSImage], scale: CGFloat) -> ImageRenderer<ShareCardView> {
        let view = ShareCardView(card: card, options: options, identity: identity, images: images)
        let renderer = ImageRenderer(content: view)
        // A fitted chart card (and a card as tall as its sections) has a width and takes the height its content needs.
        renderer.proposedSize = card.contentWidth(for: options).map { ProposedViewSize(width: $0, height: nil) } ?? ProposedViewSize(options.size.points)
        renderer.scale = scale
        return renderer
    }

    /// The pictures a card with these options will draw.
    static func imageURLs(card: ShareCard, options: ShareOptions) -> [String?] {
        card.pictureURLs(for: options)
    }
}
