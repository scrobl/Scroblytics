import SwiftData
import SwiftUI

/// The song, album or artist a "Tags…" sheet is about.
struct ItemTagsSubject: Identifiable, Equatable {
    var id: String { [kind.rawValue, artist, name].joined(separator: "\u{241F}") }
    let kind: TopChartsEntity
    let artist: String
    /// An album's own name; for a song, the album it is shown with.
    let album: String?
    let track: String?

    var name: String {
        switch kind {
        case .artist: artist
        case .album: album ?? ""
        case .track: track ?? ""
        }
    }

    /// nil when the target doesn't name one thing that can be tagged.
    init?(kind: TopChartsEntity, artist: String, album: String?, track: String?) {
        self.kind = kind
        self.artist = artist
        self.album = kind == .artist ? nil : album
        self.track = kind == .track ? track : nil
        guard !name.isEmpty, !artist.isEmpty, kind == .track || artist != TextNormalization.variousArtistsLabel else { return nil }
    }
}

/// An item's tags from its right-click menu: the same view and the same edits as on its page.
struct ItemTagsSheet: View {
    let subject: ItemTagsSubject

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var communityTags: TagsLoadState = .loading
    @State private var yourTags: TagsLoadState = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(subject.name).font(.title3.bold()).lineLimit(2)
                if subject.kind != .artist {
                    Text(subject.artist).font(AppTypography.metadata).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            ScrollView {
                EntityTagsSectionView(
                    communityTags: communityTags, yourTags: yourTags, entity: subject.kind, artist: subject.artist, album: subject.album,
                    track: subject.track, modelContext: modelContext,
                    onTagsUpdated: { yourTags = .loaded(EntityTagsResult(tags: $0, inherited: false)) }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 380)
        .task { await load() }
    }

    private func load() async {
        guard let credentials = LastfmCredentialsStore.load() else {
            communityTags = .loaded(EntityTagsResult(tags: [], inherited: false))
            yourTags = .loaded(EntityTagsResult(tags: [], inherited: false))
            return
        }
        let client = LastfmAPIClient(apiKey: credentials.apiKey, username: credentials.username)
        let album = subject.kind == .album ? subject.album : nil
        let community = await EntityTagsEngine.fetchCommunityTags(
            client: client, context: modelContext, entity: subject.kind, artist: subject.artist, album: album, track: subject.track
        )
        let personal = await EntityTagsEngine.fetchUserTags(
            client: client, context: modelContext, entity: subject.kind, artist: subject.artist, album: album, track: subject.track
        )
        guard !Task.isCancelled else { return }
        communityTags = .loaded(community)
        yourTags = .loaded(personal)
    }
}
