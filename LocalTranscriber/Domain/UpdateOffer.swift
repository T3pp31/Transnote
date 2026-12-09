import Foundation

struct UpdateOffer: Sendable, Equatable {
    let latestVersion: String
    let currentVersion: String
    let downloadURL: URL
    let sha256URL: URL?
    let releaseNotes: String?
}
