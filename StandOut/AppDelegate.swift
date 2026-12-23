import AppKit
import CoreText
import Sparkle

@main
enum StandOutMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.regular)
            NotebookFont.register()
            installStandOutMenus()
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        installStandOutMenus()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if QuickEntryLaunch.background { return false }
        return autosavedDocumentURLs().isEmpty
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStandOutMenus()
        QuickEntryReceiver.shared.start()
        if QuickEntryPreferences.helperAtLogin {
            QuickEntryLoginItem.apply(enabled: true)
        }
        if QuickEntryLaunch.background {
            QuickEntryLaunch.hideDocumentWindows()
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(applicationDidUpdateForBackgroundLaunch(_:)),
                name: NSApplication.didUpdateNotification,
                object: nil
            )
            for name in [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didBecomeMainNotification
            ] {
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(applicationDidUpdateForBackgroundLaunch(_:)),
                    name: name,
                    object: nil
                )
            }
        }
        // Let restoration claim a window first. If it does not, the autosaved list is still on disk.
        DispatchQueue.main.async {
            self.reopenAutosaveIfNothingOpened()
            installStandOutMenus()
            QuickEntryLaunch.hideDocumentWindows()
        }
    }

    @objc private func applicationDidUpdateForBackgroundLaunch(_ notification: Notification) {
        QuickEntryLaunch.hideDocumentWindows()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        installStandOutMenus()
        QuickEntryLaunch.revealWindowsForUser()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if QuickEntryLaunch.suppressesWindows {
            QuickEntryLaunch.revealWindowsForUser()
            return false
        }
        return true
    }

    private func reopenAutosaveIfNothingOpened() {
        let controller = NSDocumentController.shared
        guard controller.documents.isEmpty else { return }
        let urls = autosavedDocumentURLs()
        guard let url = urls.first else {
            if QuickEntryLaunch.background {
                if !QuickEntryReceiver.shared.hasRememberedDocument {
                    _ = try? controller.openUntitledDocumentAndDisplay(false)
                }
            } else {
                controller.newDocument(nil)
            }
            return
        }
        controller.reopenDocument(for: nil, withContentsOf: url, display: !QuickEntryLaunch.background) { document, _, error in
            if let error, document == nil {
                NSApp.presentError(error)
            }
            if controller.documents.isEmpty {
                if QuickEntryLaunch.background {
                    if !QuickEntryReceiver.shared.hasRememberedDocument {
                        _ = try? controller.openUntitledDocumentAndDisplay(false)
                    }
                } else {
                    controller.newDocument(nil)
                }
            }
            installStandOutMenus()
            QuickEntryLaunch.hideDocumentWindows()
        }
    }
}

@MainActor
func installStandOutMenus() {
    let main = NSMenu()
    let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "StandOut"

    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu(title: appName)
    appItem.submenu = appMenu
    let quickEntry = appMenu.addItem(
        withTitle: "Quick Entry",
        action: #selector(QuickEntryCommands.showQuickEntry(_:)),
        keyEquivalent: ""
    )
    quickEntry.target = QuickEntryCommands.shared
    appMenu.addItem(.separator())
    let settings = appMenu.addItem(
        withTitle: "Settings…",
        action: #selector(QuickEntryCommands.showSettings(_:)),
        keyEquivalent: ","
    )
    settings.target = QuickEntryCommands.shared
    appMenu.addItem(.separator())
    let updates = appMenu.addItem(
        withTitle: "Check for Updates…",
        action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
        keyEquivalent: ""
    )
    updates.target = StandOutUpdates.shared.controller
    appMenu.addItem(.separator())
    let appQuit = appMenu.addItem(
        withTitle: "Quit \(appName)",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
    )
    appQuit.target = NSApp

    let fileItem = NSMenuItem()
    main.addItem(fileItem)
    let fileMenu = NSMenu(title: "File")
    fileItem.submenu = fileMenu
    let newItem = fileMenu.addItem(
        withTitle: "New",
        action: #selector(NSDocumentController.newDocument(_:)),
        keyEquivalent: "n"
    )
    newItem.target = NSDocumentController.shared
    let openItem = fileMenu.addItem(
        withTitle: "Open…",
        action: #selector(NSDocumentController.openDocument(_:)),
        keyEquivalent: "o"
    )
    openItem.target = NSDocumentController.shared

    let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
    fileMenu.addItem(recentItem)
    let recentMenu = NSMenu(title: "Open Recent")
    recentItem.submenu = recentMenu
    recentMenu.delegate = RecentDocumentsMenu.shared
    RecentDocumentsMenu.shared.menuNeedsUpdate(recentMenu)

    fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    fileMenu.addItem(.separator())
    fileMenu.addItem(withTitle: "Save", action: #selector(NSDocument.save(_:)), keyEquivalent: "s")
    let saveAs = fileMenu.addItem(
        withTitle: "Save As…",
        action: #selector(NSDocument.saveAs(_:)),
        keyEquivalent: "S"
    )
    saveAs.keyEquivalentModifierMask = [.command, .shift]
    fileMenu.addItem(.separator())
    let fileQuit = fileMenu.addItem(
        withTitle: "Quit \(appName)",
        action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q"
    )
    fileQuit.target = NSApp

    let editItem = NSMenuItem()
    main.addItem(editItem)
    let editMenu = NSMenu(title: "Edit")
    editItem.submenu = editMenu
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

    NSApp.mainMenu = main
}

@MainActor
final class RecentDocumentsMenu: NSObject, NSMenuDelegate {
    static let shared = RecentDocumentsMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        for url in urls {
            let item = NSMenuItem(
                title: FileManager.default.displayName(atPath: url.path),
                action: #selector(openRecent(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if !urls.isEmpty {
            menu.addItem(.separator())
        }
        let clearRecent = menu.addItem(
            withTitle: "Clear Menu",
            action: #selector(NSDocumentController.clearRecentDocuments(_:)),
            keyEquivalent: ""
        )
        clearRecent.target = NSDocumentController.shared
        clearRecent.isEnabled = !urls.isEmpty
    }

    @objc func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error {
                NSApp.presentError(error)
            }
        }
    }
}

@MainActor
final class StandOutUpdates {
    static let shared = StandOutUpdates()
    let controller = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    private init() {}
}

func autosavedDocumentURLs() -> [URL] {
    let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Autosave Information", isDirectory: true)
    let bundleID = Bundle.main.bundleIdentifier ?? "com.ttscoff.StandOut"
    let plistURL = directory.appendingPathComponent("\(bundleID).plist")
    if let data = try? Data(contentsOf: plistURL),
       let records = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] {
        let resolved = records.compactMap { record -> URL? in
            guard let bookmark = record["autosavedContentsBookmark"] as? Data else { return nil }
            return url(fromAutosaveBookmark: bookmark)
        }
        if !resolved.isEmpty { return resolved }
    }
    guard let files = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: nil
    ) else { return [] }
    return files.filter { $0.pathExtension == "taskpaper" && $0.lastPathComponent.contains("StandOut") }
}

private func url(fromAutosaveBookmark bookmark: Data) -> URL? {
    var stale = false
    let attempts: [URL.BookmarkResolutionOptions] = [[], .withSecurityScope]
    for options in attempts {
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ), FileManager.default.fileExists(atPath: url.path) else { continue }
        return url
    }
    return nil
}
