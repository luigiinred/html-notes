import SnapshotTesting
import SwiftUI
import Testing
@testable import HTML_Notes
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum SnapshotEnvironment {
    /// Text rendering shifts between OS releases, so references only compare against the same major.minor.
    #if os(iOS)
    static let osVersion = (major: 27, minor: 2)
    #else
    static let osVersion = (major: 27, minor: 0)
    #endif

    /// Sample files get this modification date so dates in rows never drift.
    static let fileDate = Date(timeIntervalSince1970: 1_793_000_000)

    #if os(iOS)
    struct Device {
        let prefix: String?
        let config: (UIUserInterfaceStyle) -> ViewImageConfig
    }

    static let iPhone = Device(prefix: nil) { style in
        ViewImageConfig(
            safeArea: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
            size: CGSize(width: 402, height: 874),
            traits: traits(idiom: .phone, scale: 3, horizontal: .compact, style: style)
        )
    }

    static let iPad = Device(prefix: "iPad") { style in
        ViewImageConfig(
            safeArea: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0),
            size: CGSize(width: 1376, height: 1032),
            traits: traits(idiom: .pad, scale: 2, horizontal: .regular, style: style)
        )
    }

    private static func traits(idiom: UIUserInterfaceIdiom, scale: CGFloat, horizontal: UIUserInterfaceSizeClass, style: UIUserInterfaceStyle) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceIdiom = idiom
            traits.displayScale = scale
            traits.horizontalSizeClass = horizontal
            traits.verticalSizeClass = .regular
            traits.userInterfaceStyle = style
            traits.preferredContentSizeCategory = .large
        }
    }
    #else
    static let macWindow = CGSize(width: 1280, height: 800)
    static let macSheet = CGSize(width: 520, height: 600)
    #endif
}

enum SnapshotCoverage {
    /// One light capture on iPhone and Mac.
    case sheet
    /// Light and dark on iPhone, light on Mac.
    case screen
    /// The split view: iPad and Mac, light and dark.
    case split
}

/// A library built from the repo's `Samples` folder in a fresh temp directory, with fixed dates and one pinned note.
@MainActor
enum SnapshotFixture {
    static func model(selection: SidebarItem? = nil, selectedNote: String? = nil) throws -> AppModel {
        let samples = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Samples", directoryHint: .isDirectory)
        let root = FileManager.default.temporaryDirectory.appending(path: "HTMLNotesSnapshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: samples, to: root)
        if let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                try? FileManager.default.setAttributes([.modificationDate: SnapshotEnvironment.fileDate, .creationDate: SnapshotEnvironment.fileDate], ofItemAtPath: url.path(percentEncoded: false))
            }
        }
        let library = Library(root: root)
        library.refreshNow()
        library.togglePinned("Welcome.md")
        let collection = library.createCollection(named: "Agent Output", symbol: "sparkles")
        library.add("Dashboards/Garden Sensors.html", to: collection.id)
        UserDefaults.standard.set(NoteGrouping.folder.rawValue, forKey: "noteGrouping")
        UserDefaults.standard.set(NoteSort.title.rawValue, forKey: "noteSort")
        let model = AppModel(library: library)
        model.sidebarSelection = selection
        model.selectedNotePath = selectedNote
        return model
    }
}

/// Snapshots `page` with `model` in the environment. Files are `<test>.light.png`, `<test>.iPad-dark.png`, `<test>.mac-light.png`, …
@MainActor
func assertPageSnapshots<Page: View>(
    of page: Page,
    model: AppModel,
    named name: String? = nil,
    inNavigationStack: Bool = false,
    coverage: SnapshotCoverage = .screen,
    wait: TimeInterval = 0.8,
    macSize: CGSize? = nil,
    fileID: StaticString = #fileID,
    file filePath: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    guard isPinnedOSVersion() else { return }
    let content = inNavigationStack ? AnyView(NavigationStack { page }) : AnyView(page)
    let root = AnyView(content.environment(model).environment(\.rendersWebContent, false).scrollEdgeEffectHidden(true, for: .all))

    func snapshotName(_ parts: String?...) -> String {
        ([name] + parts).compactMap { $0 }.joined(separator: "-")
    }

    #if os(iOS)
    UIView.setAnimationsEnabled(false)
    let canvases: [(SnapshotEnvironment.Device, [UIUserInterfaceStyle])] = switch coverage {
    case .sheet: [(SnapshotEnvironment.iPhone, [.light])]
    case .screen: [(SnapshotEnvironment.iPhone, [.light, .dark])]
    case .split: [(SnapshotEnvironment.iPad, [.light, .dark])]
    }
    for (device, styles) in canvases {
        for style in styles {
            assertSnapshot(
                of: root,
                as: .wait(for: wait, on: .image(drawHierarchyInKeyWindow: true, precision: 0.98, perceptualPrecision: 0.97, layout: .device(config: device.config(style)))),
                named: snapshotName(device.prefix, style == .dark ? "dark" : "light"),
                timeout: wait + 30,
                fileID: fileID, file: filePath, testName: testName, line: line, column: column
            )
        }
    }
    #else
    let size = macSize ?? (coverage == .sheet ? SnapshotEnvironment.macSheet : SnapshotEnvironment.macWindow)
    let appearances: [(NSAppearance.Name, String)] = coverage == .split ? [(.aqua, "light"), (.darkAqua, "dark")] : [(.aqua, "light")]
    for (appearance, styleName) in appearances {
        let host = NSHostingController(rootView: root)
        host.view.appearance = NSAppearance(named: appearance)
        let window = NSWindow(contentViewController: host)
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(wait))
        window.displayIfNeeded()
        defer { window.close() }
        assertSnapshot(
            of: host,
            as: .image(precision: 0.99, perceptualPrecision: 0.98, size: size),
            named: snapshotName("mac", styleName),
            fileID: fileID, file: filePath, testName: testName, line: line, column: column
        )
    }
    #endif
}

func isPinnedOSVersion() -> Bool {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let pinned = SnapshotEnvironment.osVersion
    guard version.majorVersion == pinned.major, version.minorVersion == pinned.minor else {
        Issue.record("Snapshots are pinned to \(pinned.major).\(pinned.minor); this run is \(version.majorVersion).\(version.minorVersion). Re-record before comparing.")
        return false
    }
    return true
}
