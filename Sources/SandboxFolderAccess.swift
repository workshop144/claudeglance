import Foundation
#if canImport(AppKit)
import AppKit
#endif

// MARK: - App Sandbox security-scoped folder access (Mac App Store edition)

/// Normalize a folder chosen by the user in an `NSOpenPanel`:
/// - If they selected `~/.claude` (the root Claude config directory), scan its
///   `projects/` subdirectory.
/// - If they selected `projects/` directly (or any custom transcript folder),
///   use it as-is.
/// Pure and unit-testable.
func normalizeGrantedClaudeProjectsURL(_ selected: URL) -> URL {
    let clean = selected.standardizedFileURL
    let name = clean.lastPathComponent
    if name == ".claude" || name.hasPrefix(".claude-") {
        return clean.appendingPathComponent("projects", isDirectory: true)
    }
    return clean
}

/// Manages optional security-scoped bookmark access to `~/.claude/projects`
/// when running inside the Mac App Store App Sandbox (`MAC_APP_STORE`).
///
/// On direct-download builds (non-MAS), this transparently delegates to
/// `claudeProjectsDirectories()` with zero behavior change.
final class SandboxFolderAccess: ObservableObject {
    static let shared = SandboxFolderAccess()

    static let bookmarkDefaultsKey = "MASClaudeProjectsBookmark"

    @Published private(set) var grantedDisplayPath: String?

    private let lock = NSLock()
    private var bookmarkData: Data?

    private init() {
        #if MAC_APP_STORE
        bookmarkData = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey)
        if let url = resolveBookmarkURL() {
            grantedDisplayPath = abbreviateHomePath(url)
        }
        #endif
    }

    var isSandboxEdition: Bool {
        #if MAC_APP_STORE
        return true
        #else
        return false
        #endif
    }

    var hasGrantedAccess: Bool {
        grantedDisplayPath != nil
    }

    /// Execute `body` with the authorized `projects/` directories.
    /// In MAS builds, scopes access with `startAccessingSecurityScopedResource`
    /// and returns `[]` cleanly when the user has not granted folder access.
    func withAuthorizedProjectsDirectories<T>(_ body: ([URL]) -> T) -> T {
        #if MAC_APP_STORE
        guard let root = resolveBookmarkURL() else {
            return body([])
        }
        let started = root.startAccessingSecurityScopedResource()
        defer { if started { root.stopAccessingSecurityScopedResource() } }
        guard started else { return body([]) }
        return body([normalizeGrantedClaudeProjectsURL(root)])
        #else
        return body(claudeProjectsDirectories())
        #endif
    }

    #if canImport(AppKit)
    /// Prompt the user via `NSOpenPanel` to grant read-only access to their
    /// `~/.claude` (or `~/.claude/projects`) folder for local activity metrics.
    @MainActor
    @discardableResult
    func promptForFolderAccess() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose your Claude Code folder"
        panel.message = "Select ~/.claude (or ~/.claude/projects) to enable local token, cost, streak, and context-window stats."
        panel.prompt = "Grant Access"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        let defaultDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
        if FileManager.default.fileExists(atPath: defaultDir.path) {
            panel.directoryURL = defaultDir
        }
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return saveBookmark(for: url)
    }
    #endif

    @discardableResult
    func saveBookmark(for url: URL) -> Bool {
        do {
            #if MAC_APP_STORE
            let data = try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            #else
            let data = try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            #endif
            lock.lock()
            bookmarkData = data
            lock.unlock()
            UserDefaults.standard.set(data, forKey: Self.bookmarkDefaultsKey)
            DispatchQueue.main.async {
                self.grantedDisplayPath = self.abbreviateHomePath(url)
            }
            return true
        } catch {
            return false
        }
    }

    func revokeAccess() {
        lock.lock()
        bookmarkData = nil
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
        DispatchQueue.main.async {
            self.grantedDisplayPath = nil
        }
    }

    private func resolveBookmarkURL() -> URL? {
        lock.lock()
        let data = bookmarkData
        lock.unlock()
        guard let data else { return nil }
        var isStale = false
        #if MAC_APP_STORE
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope]
        #else
        let options: URL.BookmarkResolutionOptions = []
        #endif
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: options,
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale {
            _ = saveBookmark(for: url)
        }
        return url
    }

    private func abbreviateHomePath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
