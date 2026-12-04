import CloudKit
import SwiftUI

/// Share Folder in a folder's menus: the system share sheet for invites, or a disabled item in unsigned builds.
struct ShareFolderButton: View {
    @Environment(AppModel.self) private var model
    let path: String

    var body: some View {
        if let container = model.cloud.container {
            let title = (path as NSString).lastPathComponent
            ShareLink(item: SharedFolderItem(path: path, prepare: { [model, path] in
                try await model.cloud.share(for: path, in: model.library)
            }, existing: model.cloud.existingShare(for: path), container: container), preview: SharePreview(title)) {
                Label(model.cloud.isShared(path) ? "Manage Sharing…" : "Share Folder…", systemImage: "person.crop.circle.badge.plus")
            }
        } else {
            Button("Share Folder…", systemImage: "person.crop.circle.badge.plus") {}
                .disabled(true)
                .help(CloudSharingError.unavailable.errorDescription ?? "")
        }
    }
}

/// A shared folder's row: who it's shared with, like the Shared list in Notes.
struct SharedFolderRow: View {
    let folder: SharedFolder

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.title).lineLimit(1)
                HStack(spacing: HN.Space.xxs) {
                    Text(folder.subtitle)
                    if folder.readOnly { Text("· View only") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        } icon: {
            Image(systemName: "person.2.fill").foregroundStyle(.tint)
        }
    }
}

/// Invitations opened from Messages or Mail arrive here before the app's model exists, so they wait in a queue.
@MainActor
enum CloudShareInbox {
    static var handler: ((CKShare.Metadata) -> Void)? {
        didSet { if let handler { pending.forEach(handler); pending = [] } }
    }
    private static var pending: [CKShare.Metadata] = []

    static func receive(_ metadata: CKShare.Metadata) {
        if let handler { handler(metadata) } else { pending.append(metadata) }
    }
}

#if os(iOS)
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata { CloudShareInbox.receive(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        CloudShareInbox.receive(cloudKitShareMetadata)
    }
}
#else
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        CloudShareInbox.receive(metadata)
    }
}
#endif
