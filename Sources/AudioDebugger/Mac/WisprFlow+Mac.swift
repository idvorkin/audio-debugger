import AppKit
import AudioCore
import Foundation

/// Story 022: W (or ⇧⌘O) loads Wispr Flow's most recent dictations into the compare view (AudioCore's `WisprFlow`),
/// to hear and see what Wispr Flow actually captured. Wispr Flow's database is only read, and
/// all the log gets is how many dictations there were and which row is played.
extension AppModel {
    static let wisprName = "Wispr Flow"

    func loadRecentWispr() {
        Task.detached(priority: .userInitiated) {
            let result = Result {
                WisprFlow.comparison(
                    try WisprHistory.recent(in: Self.wisprDatabase).map { d in
                        var d = d
                        d.app = Self.appName(d.app)
                        return d
                    })
            }
            await MainActor.run {
                switch result {
                case .success(let c): self.showComparison(c, name: Self.wisprName, folder: nil)
                case .failure(let error):
                    Log.app.error("wispr flow: \(String(describing: error), privacy: .public)")
                    SessionLog.shared.event("wispr_failed", ["error": String(describing: error)])
                    self.comparisonError = "Could not load Wispr Flow's dictations: \(error)"
                }
            }
        }
    }

    private nonisolated static var wisprDatabase: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite")
    }

    /// "com.googlecode.iterm2" → "iTerm2"; the bundle id when no app has it.
    private nonisolated static func appName(_ bundleID: String) -> String {
        guard !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID
        }
        return (FileManager.default.displayName(atPath: url.path) as NSString).deletingPathExtension
    }
}
