import Foundation
import Observation

/// Asks the window to show the Artist Map drawn from an artist ("Show in Artist Map" in an artist's menu). The window brings the map
/// forward, and the map takes the artist once it is ready. Each window has its own.
@MainActor
@Observable
final class ArtistMapRouter {
    struct Request: Equatable {
        let id = UUID()
        let artist: String
    }

    /// The latest request. It stays here once taken, so everything watching for a new one sees it arrive.
    private(set) var request: Request?
    @ObservationIgnored private var takenID: UUID?

    func show(artist: String) { request = Request(artist: artist) }

    /// The artist asked for, once: nil when there is nothing new.
    func take() -> String? {
        guard let request, request.id != takenID else { return nil }
        takenID = request.id
        return request.artist
    }
}
