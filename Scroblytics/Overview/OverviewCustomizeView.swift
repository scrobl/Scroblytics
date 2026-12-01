import SwiftUI

/// The sheet behind Overview's Customize button: switch parts of the page on and off and put them in order. Changes apply as they are made.
struct OverviewCustomizeView: View {
    @Binding var layout: OverviewLayout

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Customize Overview").font(AppTypography.sectionTitle)
                Text("Choose what Overview shows. Drag a row, or use its arrows, to change the order.")
                    .font(AppTypography.metadata)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 8)

            List {
                Section("Page") {
                    rows($layout.sections) { OverviewSectionID(rawValue: $0).map { ($0.title, $0.detail) } }
                }
                Section("Cards") {
                    if !layout.shownSections.contains(.cards) {
                        Text("Cards are switched off under Page.")
                            .font(AppTypography.metadata)
                            .foregroundStyle(.secondary)
                    }
                    rows($layout.cards) { OverviewCardID(rawValue: $0).map { ($0.title, $0.detail) } }
                }
            }

            Divider()
            HStack {
                Button("Reset to Default") { layout = .standard }
                    .disabled(layout == .standard)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 470, height: 560)
    }

    private func rows(_ items: Binding<[OverviewLayout.Item]>, text: @escaping (String) -> (String, String)?) -> some View {
        ForEach(items) { $item in
            if let (title, detail) = text(item.id) {
                let index = items.wrappedValue.firstIndex { $0.id == item.id }
                HStack(spacing: 10) {
                    Toggle(isOn: $item.shown) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title)
                            Text(detail).font(AppTypography.metadata).foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 8)
                    Button {
                        if let index { items.wrappedValue.swapAt(index, index - 1) }
                    } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .help("Move up")
                        .accessibilityLabel("Move \(title) up")
                    Button {
                        if let index { items.wrappedValue.swapAt(index, index + 1) }
                    } label: { Image(systemName: "chevron.down") }
                        .disabled(index == items.wrappedValue.count - 1)
                        .help("Move down")
                        .accessibilityLabel("Move \(title) down")
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 2)
            }
        }
        .onMove { items.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
    }
}

/// Everything Overview does about its arrangement: shows the Customize sheet, saves each change, computes what has just been switched on,
/// and takes up an arrangement a backup put back. (Kept apart from the page so the page's own list of modifiers stays short.)
struct OverviewArrangementModifier: ViewModifier {
    @Binding var arrangement: OverviewLayout
    @Binding var isCustomizing: Bool
    let computeWhatIsNewlyShown: () -> Void
    let reload: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isCustomizing, onDismiss: computeWhatIsNewlyShown) {
                OverviewCustomizeView(layout: $arrangement)
            }
            .onChange(of: arrangement) {
                OverviewLayoutStore.save(arrangement)
                // While the sheet is open the work waits, so ticking several boxes computes once.
                if !isCustomizing { computeWhatIsNewlyShown() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .overviewLayoutDidChange)) { _ in
                arrangement = OverviewLayoutStore.load()
            }
            .onReceive(NotificationCenter.default.publisher(for: .appleMusicDetailsDidUpdate)) { _ in
                if arrangement.needs.card(.newInLibrary) { reload() }
            }
    }
}
