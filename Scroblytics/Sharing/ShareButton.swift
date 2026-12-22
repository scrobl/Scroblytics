import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// A Share button for any screen: `ShareButton { card }`, where the closure builds the card from what the screen already holds. It opens
/// one popover (the same for every card) with a live preview, the options that suit the card, and the ways to send it on.
struct ShareButton: View {
    var title = "Share"
    /// Just the icon, for a small spot on a card in a list (each one names what it shares, for VoiceOver and the tooltip).
    var iconOnly = false
    /// Builds the card when the button is pressed; nil (nothing to share yet) disables the button.
    let card: @MainActor () -> ShareCard?
    var isEnabled = true

    @State private var presented: ShareCard?

    var body: some View {
        Button {
            presented = card()
        } label: {
            if iconOnly {
                Image(systemName: "square.and.arrow.up")
            } else {
                Label(title, systemImage: "square.and.arrow.up")
            }
        }
        .accessibilityLabel(iconOnly ? "Share \(title)" : "Share")
        .disabled(!isEnabled)
        .help(iconOnly ? "Share \(title)" : "Make an image or text of this to share")
        .popover(item: Binding(get: { presented.map(PresentedCard.init) }, set: { presented = $0?.card }), arrowEdge: .bottom) { item in
            SharePopover(card: item.card)
        }
    }

    private struct PresentedCard: Identifiable {
        let card: ShareCard
        var id: String { card.kindID + "|" + card.title + "|" + card.period }
    }
}

/// A Share button for a card that takes a moment to work out: the popover opens at once, says so, and shows the card when it is ready.
struct PreparedShareButton: View {
    /// What the popover says while the card is being made.
    var preparing: String
    /// What it says when there turns out to be nothing to put on a card.
    var nothing: String
    var isEnabled = true
    let prepare: @MainActor () async -> ShareCard?

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .accessibilityLabel("Share")
        .disabled(!isEnabled)
        .help("Make an image or text of this to share")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            PreparingPopover(preparing: preparing, nothing: nothing, prepare: prepare)
        }
    }

    private struct PreparingPopover: View {
        let preparing: String
        let nothing: String
        let prepare: @MainActor () async -> ShareCard?

        @State private var card: ShareCard?
        @State private var isDone = false

        var body: some View {
            if let card {
                SharePopover(card: card)
            } else {
                Group {
                    if isDone {
                        Text(nothing).foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(preparing).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 360, height: 140)
                .padding(16)
                .task {
                    card = await prepare()
                    isDone = true
                }
            }
        }
    }
}

/// The card as something the system Share menu can take: rendered when the person picks a target, not before.
struct ShareCardImage: Transferable {
    let render: @MainActor @Sendable () -> Data?

    enum Failure: Error { case notRendered }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            guard let data = await item.render() else { throw Failure.notRendered }
            return data
        }
    }
}

/// How the one-column Share window uses a screen too short for all of it: the preview gives way first, down to a size still worth looking
/// at, and after that the options scroll. The buttons stay in view.
enum SharePopoverFit {
    static let smallestPreview: CGFloat = 280
    static let smallestOptions: CGFloat = 160
    /// The screen's height less the buttons, the margins and the window's own edge: what the preview and the options may take together.
    static func room(screenHeight: CGFloat) -> CGFloat { screenHeight - 160 }

    static func heights(preview: CGFloat, options: CGFloat, room: CGFloat) -> (preview: CGFloat, options: CGFloat) {
        guard preview + options > room else { return (preview, options) }
        let shownPreview = min(preview, max(smallestPreview, room - options))
        return (shownPreview, min(options, max(smallestOptions, room - shownPreview)))
    }
}

private struct SharePopover: View {
    let card: ShareCard

    @Environment(\.modelContext) private var modelContext
    @AppStorage(ShareSettings.showsNameKey) private var showsName = false
    @AppStorage(ShareSettings.showsAvatarKey) private var showsAvatar = false
    @AppStorage(ShareSettings.showsFooterKey) private var showsFooter = false
    @AppStorage(ShareSettings.logoKey) private var logoRaw = LastfmLogoStyle.circle.rawValue
    @AppStorage(ShareSettings.themeKey) private var themeRaw = ShareTheme.dark.rawValue
    @AppStorage(ShareSettings.accentKey) private var accentHex = ""
    @State private var options = ShareOptions()
    @State private var images: [String: NSImage] = [:]
    @State private var imagesLoaded = false
    @State private var preview: NSImage?
    @State private var accountName: String?
    @State private var avatar: Data?
    /// The picture is on but couldn't be fetched (offline, Last.fm unreachable) and none is saved.
    @State private var avatarMissing = false
    @State private var status: String?
    @State private var renderTask: Task<Void, Never>?
    /// The height the options and notices take in the one-column layout, measured so the window can be kept on the screen.
    @State private var optionsHeight: CGFloat = 0

    /// A card as tall as its sections: the preview scrolls beside the options instead of sitting above them.
    private var isTall: Bool { card.native?.contentWidth != nil }

    static let width: CGFloat = 440
    static let tallWidth: CGFloat = 752
    static let tallHeight: CGFloat = 580

    private var identity: ShareIdentity {
        ShareIdentity(name: showsName ? accountName : nil, showsFooter: showsFooter, logo: LastfmLogoStyle(rawValue: logoRaw) ?? .circle,
                      avatar: showsName && showsAvatar ? avatar : nil)
    }

    /// This card's options with the look chosen for all cards, as it is drawn.
    private var drawingOptions: ShareOptions {
        var drawing = options
        drawing.style = ShareSettings.style(themeRaw: themeRaw, accentHex: accentHex)
        return drawing
    }

    /// Rows whose picture exists but could not be loaded (Offline mode, or the picture is not saved on this Mac).
    private var missingPictures: Int {
        guard imagesLoaded else { return 0 }
        return card.drawnPictureURLs(for: options).compactMap { $0 }.filter { images[$0] == nil }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isTall {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView { previewView }
                        .frame(width: 340, height: Self.tallHeight)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            controls
                            notices
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 12)
                        .padding(.vertical, 2) // keeps the top text box's edge inside the scrolling area
                    }
                    .frame(height: Self.tallHeight)
                }
            } else {
                oneColumn
            }
            Divider()
            actions
            if let status {
                Text(status).font(AppTypography.supportingDense).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: isTall ? Self.tallWidth : Self.width)
        .staysOpenForColorPanel()
        .task {
            options = ShareSettings.options(for: card.kindID, fallback: card.defaultOptions)
            accountName = ShareSettings.accountName(context: modelContext)
            // The saved picture shows at once; Last.fm is asked only if it is missing or about a week old.
            if showsName, showsAvatar, let name = accountName { avatar = ShareAvatar.cached(username: name)?.data }
            images = await ShareArtwork.load(ShareRenderer.imageURLs(card: card, options: ShareOptions(rowCount: ShareOptions.rowCounts.max() ?? 20)))
            imagesLoaded = true
            renderPreview()
            await refreshAvatar()
        }
        .onChange(of: options) { _, new in
            ShareSettings.save(new, for: card.kindID)
            scheduleRender()
        }
        .onChange(of: showsName) { scheduleRender(); Task { await refreshAvatar() } }
        .onChange(of: showsAvatar) { scheduleRender(); Task { await refreshAvatar() } }
        .onChange(of: avatar) { scheduleRender() }
        .onChange(of: showsFooter) { scheduleRender() }
        .onChange(of: logoRaw) { scheduleRender() }
        .onChange(of: themeRaw) { scheduleRender() }
        .onChange(of: accentHex) { scheduleRender() }
        .onDisappear { renderTask?.cancel() }
    }

    @ViewBuilder
    private var notices: some View {
        if missingPictures > 0 {
            Text(Connectivity.shared.isOffline
                 ? "Offline mode is on: \(missingPictures) picture\(missingPictures == 1 ? "" : "s") not saved on this Mac left out."
                 : "\(missingPictures) picture\(missingPictures == 1 ? "" : "s") couldn’t be loaded.")
                .font(AppTypography.supportingDense).foregroundStyle(.orange)
        }
        if showsName && showsAvatar && avatarMissing {
            Text(Connectivity.shared.isOffline
                 ? "Offline mode is on: your profile picture isn’t saved on this Mac yet, so the card goes without it."
                 : "Your profile picture couldn’t be loaded from Last.fm, so the card goes without it.")
                .font(AppTypography.supportingDense).foregroundStyle(.orange)
        }
    }

    @MainActor
    private func refreshAvatar() async {
        guard showsName, showsAvatar, let name = accountName else { avatarMissing = false; return }
        if avatar == nil { avatar = ShareAvatar.cached(username: name)?.data }
        let fresh = await ShareAvatar.loadFromLastfm(username: name)
        if let fresh { avatar = fresh }
        avatarMissing = avatar == nil
    }

    /// The preview above the options.
    @ViewBuilder
    private var oneColumn: some View {
        let room = SharePopoverFit.room(screenHeight: NSScreen.main?.visibleFrame.height ?? 1_000)
        let natural = (Self.width - 32) / previewRatio
        let heights = SharePopoverFit.heights(preview: natural, options: optionsHeight, room: room)
        previewView
            .frame(height: heights.preview)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                controls
                notices
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 2)
            .padding(.trailing, heights.options < optionsHeight ? 14 : 2) // room for the scroll bar
            .padding(.vertical, 2) // keeps the text boxes' edges inside the scrolling area
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { optionsHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: optionsHeight == 0 ? nil : heights.options)
        .padding(.horizontal, -2)
    }

    // MARK: Preview

    /// A fitted card has the shape of the picture the renderer made, not of a chosen size.
    private var previewRatio: CGFloat {
        card.contentWidth(for: options) != nil && preview != nil
            ? (preview.map { $0.size.width / max(1, $0.size.height) } ?? 1)
            : options.size.points.width / options.size.points.height
    }

    @ViewBuilder
    private var previewView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.25))
            if let preview {
                Image(nsImage: preview).resizable().scaledToFit()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .aspectRatio(previewRatio, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.separator.opacity(0.6), lineWidth: 1) }
    }

    /// Draws the preview a moment after the last change, so typing a title (one change per key) draws it once, not once per letter.
    @MainActor
    private func scheduleRender() {
        renderTask?.cancel()
        renderTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            renderPreview()
        }
    }

    @MainActor
    private func renderPreview() {
        guard imagesLoaded else { return }
        preview = ShareRenderer.nsImage(card: card, options: drawingOptions, identity: identity, images: images, scale: 0.8)
    }

    // MARK: Options

    /// 5, 10, 15 and 20 where the card has that many rows, and all of them when it has fewer.
    private var rowChoices: [Int] {
        let available = card.rows.count
        let most = min(ShareOptions.rowCounts.max() ?? 20, options.size.maxRows)
        var choices = ShareOptions.rowCounts.filter { $0 <= available && $0 <= most }
        if available <= most, !choices.contains(available) { choices.append(available) }
        return choices.isEmpty ? [max(available, 1)] : choices.sorted()
    }

    /// What the picker shows: a remembered count the card can't fill (10 remembered, 4 rows on this chart) reads as the nearest choice, without
    /// changing what is remembered.
    private var shownRowCount: Int {
        let choices = rowChoices
        return choices.contains(options.rowCount) ? options.rowCount : (choices.last { $0 <= options.rowCount } ?? choices[0])
    }

    private func flagBinding(_ id: String, _ defaultValue: Bool) -> Binding<Bool> {
        Binding(get: { options.flag(id, defaultValue) }, set: { options.flags[id] = $0 })
    }

    /// One include / exclude / choose control of a natively drawn chart card.
    @ViewBuilder
    private func nativeControl(_ control: ShareNativeControl) -> some View {
        switch control.kind {
        case .toggle(let defaultValue):
            Toggle(control.label, isOn: flagBinding(control.id, defaultValue))
        case .count(let range, let defaultValue):
            Stepper(value: Binding(get: { options.number(control.id, defaultValue) }, set: { options.numbers[control.id] = $0 }), in: range) {
                Text("\(control.label): \(options.number(control.id, defaultValue))")
            }
        case .choice(let choices, let defaultValue):
            HStack {
                Text(control.label)
                Picker(control.label, selection: Binding(get: { options.pick(control.id, defaultValue) }, set: { options.picks[control.id] = $0 })) {
                    ForEach(choices, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().fixedSize()
                Spacer()
            }
        case .heading:
            Text(control.label).font(AppTypography.supporting.weight(.semibold)).padding(.top, 6)
        }
    }

    /// A chart card's own controls, with runs of tick boxes gathered so a tall card, which has many, can set them two to a row.
    private struct ControlRun: Identifiable {
        var controls: [ShareNativeControl]
        var isTicks: Bool
        var id: String { controls.first?.id ?? "" }
    }

    private func controlRuns(_ controls: [ShareNativeControl]) -> [ControlRun] {
        controls.reduce(into: []) { runs, control in
            let isTick = if case .toggle = control.kind { true } else { false }
            if isTick, runs.last?.isTicks == true {
                runs[runs.count - 1].controls.append(control)
            } else {
                runs.append(ControlRun(controls: [control], isTicks: isTick))
            }
        }
    }

    @ViewBuilder
    private func nativeControls(_ controls: [ShareNativeControl]) -> some View {
        if isTall {
            ForEach(controlRuns(controls)) { run in
                if run.isTicks {
                    LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(run.controls) { control in nativeControl(control) }
                    }
                } else {
                    ForEach(run.controls) { control in nativeControl(control) }
                }
            }
        } else {
            ForEach(controls) { control in nativeControl(control) }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.snapshot != nil {
                Toggle("Shape the card to the chart", isOn: $options.fitToChart)
            }
            if card.contentWidth(for: options) == nil {
                Picker("Size", selection: $options.size) {
                    ForEach(ShareSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if card.isList {
                HStack {
                    Picker("Rows", selection: Binding(get: { shownRowCount }, set: { options.rowCount = $0 })) {
                        ForEach(rowChoices, id: \.self) { Text("\($0) \($0 == 1 ? "row" : "rows")").tag($0) }
                    }
                    .fixedSize()
                    Spacer()
                }
            }
            if card.tree != nil {
                Picker("Layout", selection: $options.layout) {
                    ForEach(ShareLayout.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ShareStyleControls(showsAccent: card.usesAccent)
            if card.snapshot != nil {
                Text("The theme changes the card around the chart. The chart itself is a picture of the window.")
                    .font(AppTypography.supportingDense).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Title", text: $options.customTitle, prompt: Text(isTall ? identity.name ?? card.title : card.title))
                .textFieldStyle(.roundedBorder)
            TextField("Subtitle", text: $options.customSubtitle, prompt: Text(card.displaySubtitle(for: ShareOptions()).isEmpty ? "Add a line under the title" : card.displaySubtitle(for: ShareOptions())))
                .textFieldStyle(.roundedBorder)
            if let native = card.native {
                TextField(native.captionName, text: $options.customCaption, prompt: Text(native.caption))
                    .textFieldStyle(.roundedBorder)
                Toggle("Show the \(native.captionName.lowercased())", isOn: flagBinding("caption", true))
                nativeControls(native.controls)
                if native.footnote != nil { Toggle("Show how it’s worked out", isOn: flagBinding("footnote", false)) }
            }
            if let day = card.day {
                // No switch for lists the day doesn't have (everything was played once).
                nativeControls(ShareDayDetail.controls.filter { $0.id != ShareDayDetail.listsFlag || !day.lists.isEmpty })
            }
            if card.iconChoice {
                HStack {
                    Text("Picture for the total")
                    Picker("Picture for the total", selection: $options.icon) {
                        ForEach(ShareIcon.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            if card.isList && !card.drawsTree(for: options) {
                if card.valueColumns.isEmpty {
                    Toggle("Show \(card.valueLabel.lowercased())", isOn: $options.showValues)
                } else {
                    // Which column the image shows, or none of them.
                    HStack {
                        Text("Show")
                        Picker("Show", selection: Binding(
                            get: { options.showValues ? card.valueColumnIndex(for: options) : -1 },
                            set: { choice in
                                options.showValues = choice >= 0
                                if choice >= 0 { options.valueColumn = choice }
                            }
                        )) {
                            ForEach(Array(card.valueColumns.enumerated()), id: \.offset) { Text($1).tag($0) }
                            Divider()
                            Text("None").tag(-1)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            if card.hasNotes && !card.drawsTree(for: options) {
                Toggle("Show why each track was chosen", isOn: $options.showNotes)
            }
            if card.hasWeather {
                Toggle(card.weatherToggleLabel ?? "Include the weather it’s played in", isOn: $options.showWeather)
            }
            Toggle("Show today’s date", isOn: $options.showDate)
            if card.hasMovement {
                Toggle("Show movement", isOn: $options.showMovement)
            }
            Toggle(isOn: $showsName) {
                Text(accountName.map { "Show my Last.fm name (\($0))" } ?? "Show my Last.fm name")
            }
            .disabled(accountName == nil)
            Toggle("Include my profile picture", isOn: $showsAvatar)
                .disabled(accountName == nil || !showsName)
                .padding(.leading, 18)
            Toggle("Show “Scroblytics” on the card", isOn: $showsFooter)
            if card.kindID == ListeningProfileCard.kindID {
                Toggle("Show the Last.fm logo in the upper right", isOn: flagBinding(ListeningProfileCard.cornerLogoID, false))
            }
        }
        .toggleStyle(.checkbox)
        .font(AppTypography.supporting)
    }

    // MARK: Actions

    private var actions: some View {
        HStack(spacing: 8) {
            Button("Copy Image") { copyImage() }
                .buttonStyle(.borderedProminent)
                .disabled(!imagesLoaded)
            Button("Save PNG…") { savePNG() }
                .disabled(!imagesLoaded)
            ShareLink(item: ShareCardImage(render: { [card, drawingOptions, identity, images] in
                ShareRenderer.png(card: card, options: drawingOptions, identity: identity, images: images)
            }), preview: SharePreview(card.title)) {
                Text("Share…")
            }
            .disabled(!imagesLoaded)
            // A chart is a picture; it has no text form.
            if card.snapshot == nil {
                Menu("Copy Text") {
                    Button("Markdown table (for Reddit)") { copyText(ShareText.markdownTable(card, options: options, identity: identity), "Markdown table") }
                    Button("Markdown list") { copyText(ShareText.markdownList(card, options: options, identity: identity), "Markdown list") }
                    Button("Plain text") { copyText(ShareText.plain(card, options: options, identity: identity), "Text") }
                }
                .fixedSize()
            }
        }
    }

    @MainActor
    private func fullPNG() -> Data? {
        ShareRenderer.png(card: card, options: drawingOptions, identity: identity, images: images)
    }

    @MainActor
    private func copyImage() {
        guard let data = fullPNG() else { status = "The image couldn’t be made."; return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
        if let image = NSImage(data: data) { pasteboard.writeObjects([image]) }
        status = "Image copied. Paste it into your post or message."
    }

    @MainActor
    private func savePNG() {
        guard let data = fullPNG() else { status = "The image couldn’t be made."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Scroblytics \(card.title).png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            status = "Saved."
        } catch {
            status = error.localizedDescription
        }
    }

    @MainActor
    private func copyText(_ text: String, _ label: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        status = "\(label) copied."
    }
}

#if DEBUG
/// The popover's content on its own, for the offscreen layout snapshot (`SCROBLYTICS_SHARE_SNAPSHOT_POPOVER`).
enum SharePopoverPreview {
    @MainActor
    static func view(card: ShareCard) -> some View { SharePopover(card: card) }
}
#endif
