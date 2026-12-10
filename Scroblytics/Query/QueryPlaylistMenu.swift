import SwiftUI

/// Chooses the playlist of an "In Apple Music playlist" condition or column. Choosing one reads it from Music; the names themselves are
/// read when asked for.
struct QueryPlaylistMenu: View {
    @Binding var selection: QueryValue

    private var store: ApplePlaylistStore { .shared }
    private var name: String { if case .text(let name) = selection { name } else { "" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                ForEach(Array(store.file.names.enumerated()), id: \.offset) { _, playlist in
                    Button {
                        selection = .text(playlist.name)
                        Task { await store.read([playlist.name]) }
                    } label: {
                        let title = playlist.isSmart ? "\(playlist.name) (smart)" : playlist.name
                        if ApplePlaylistsStorage.key(playlist.name) == ApplePlaylistsStorage.key(name) {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
                if !store.file.names.isEmpty { Divider() }
                Button(store.file.names.isEmpty ? "Read Playlists from Music" : "Read Again from Music") {
                    Task { await store.read(name.isEmpty ? [] : [name]) }
                }
            } label: {
                Text(name.isEmpty ? "Choose a playlist" : name).lineLimit(1)
            }
            .fixedSize()
            .help("The playlists in Music on this Mac. Music has to be open to read them.")
            if let note {
                Text(note).font(AppTypography.compactMetadata).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var note: String? {
        if store.isReading { return "Reading from Music…" }
        if let problem = store.problem { return problem }
        guard !name.isEmpty else { return nil }
        return switch store.status(of: name) {
        case .read: nil
        case .missing: "Music has no playlist of this name."
        case .unread: "Not read from Music yet."
        }
    }
}
