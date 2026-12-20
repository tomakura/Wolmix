import Foundation
import Combine

/// Private builds never contact the upstream updater.
@MainActor
final class UpdateManager: NSObject, ObservableObject {
    @Published var canCheckForUpdates = false
    var automaticallyChecksForUpdates = false
    var automaticallyDownloadsUpdates = false
    var lastUpdateCheckDate: Date? { nil }
    func checkForUpdates() {}
}
