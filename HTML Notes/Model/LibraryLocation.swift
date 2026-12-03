import Foundation
import Observation

/// Where the library lives: the app's own folder, or any folder the user picks, which can sit
/// inside iCloud Drive, Dropbox, Google Drive, OneDrive, or another Files provider.
@MainActor
@Observable
final class LibraryLocation {
    private static let bookmarkKey = "libraryFolderBookmark"

    private(set) var url: URL
    private(set) var isCustom: Bool
    @ObservationIgnored private var scopedURL: URL?

    init(defaults: UserDefaults = .standard) {
        if let data = defaults.data(forKey: Self.bookmarkKey), let resolved = Self.resolve(data, defaults: defaults) {
            url = resolved
            isCustom = true
            scopedURL = resolved
        } else {
            url = Self.defaultURL()
            isCustom = false
        }
    }

    static func defaultURL() -> URL {
        let fm = FileManager.default
        let directory: URL
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            // Test runs host the app; keep them out of the user's Documents.
            directory = fm.temporaryDirectory.appending(path: "HTML Notes Test Library", directoryHint: .isDirectory)
        } else if let container = fm.url(forUbiquityContainerIdentifier: nil) {
            directory = container.appending(path: "Documents", directoryHint: .isDirectory)
        } else {
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            #if os(macOS)
            let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "HTML Notes"
            directory = documents.appending(path: name, directoryHint: .isDirectory)
            #else
            directory = documents
            #endif
        }
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func choose(_ picked: URL) throws {
        let started = picked.startAccessingSecurityScopedResource()
        let data = try picked.bookmarkData(options: Self.creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
        releaseAccess()
        scopedURL = started ? picked : nil
        url = picked
        isCustom = true
    }

    func useDefault() {
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        releaseAccess()
        url = Self.defaultURL()
        isCustom = false
    }

    var providerName: String { Self.provider(for: url, isCustom: isCustom) }

    static func provider(for url: URL, isCustom: Bool) -> String {
        let path = url.path(percentEncoded: false)
        if path.contains("Mobile Documents") || path.contains("iCloud") { return "iCloud Drive" }
        if path.contains("Dropbox") { return "Dropbox" }
        if path.contains("GoogleDrive") || path.contains("Google Drive") { return "Google Drive" }
        if path.contains("OneDrive") { return "OneDrive" }
        if path.contains("Box") { return "Box" }
        return isCustom ? "Selected Folder" : "On This Device"
    }

    private func releaseAccess() {
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }

    private static var creationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        [.withSecurityScope]
        #else
        []
        #endif
    }

    private static var resolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        [.withSecurityScope]
        #else
        []
        #endif
    }

    private static func resolve(_ data: Data, defaults: UserDefaults) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: resolutionOptions, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        _ = url.startAccessingSecurityScopedResource()
        if stale, let fresh = try? url.bookmarkData(options: creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: bookmarkKey)
        }
        return url
    }
}
