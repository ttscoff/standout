import AppKit
import Combine
import StandOutCore

@MainActor
final class QuickEntryReceiver {
    static let shared = QuickEntryReceiver()
    private var port: CFMessagePort?
    private weak var lastDocument: StandOutDocument?
    private var notebookObservers: [ObjectIdentifier: AnyCancellable] = [:]
    private var fileURLObservers: [ObjectIdentifier: NSKeyValueObservation] = [:]
    private var knownFileURLs: [ObjectIdentifier: String] = [:]

    func start() {
        guard port == nil else { return }
        var context = CFMessagePortContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        port = CFMessagePortCreateLocal(nil, QuickEntryMessage.portName, { _, msgid, data, info in
            guard let info else { return nil }
            let receiver = Unmanaged<QuickEntryReceiver>.fromOpaque(info).takeUnretainedValue()
            if msgid == 2 {
                if let id = data.flatMap({ QuickEntryMessage.decodeCancellation($0 as Data) }) {
                    MainActor.assumeIsolated {
                        receiver.cancel(id)
                    }
                }
                return nil
            }
            let submission = data.flatMap { QuickEntryMessage.decodeSubmission($0 as Data) }
            let reply = MainActor.assumeIsolated {
                receiver.add(submission?.text ?? "", id: submission?.id)
            }
            return Unmanaged.passRetained(QuickEntryMessage.encodeReply(reply) as CFData)
        }, &context, nil)
        if port == nil {
            NSLog("Quick Entry: couldn't create the message port %@", QuickEntryMessage.portName as String)
        }
        if let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeMain(_:)),
            name: NSWindow.didBecomeMainNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidUpdateForFileURLs(_:)),
            name: NSApplication.didUpdateNotification,
            object: nil
        )
        observeOpenDocuments()
    }

    @objc private func applicationDidUpdateForFileURLs(_ notification: Notification) {
        observeOpenDocuments()
    }

    @objc private func windowDidBecomeMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let document = window.windowController?.document as? StandOutDocument else { return }
        remember(document)
        observeNotebook(of: document)
        observeFileURL(of: document)
    }

    func observeFileURL(of document: StandOutDocument) {
        let key = ObjectIdentifier(document)
        guard fileURLObservers[key] == nil else { return }
        if let path = document.fileURL?.path {
            knownFileURLs[key] = path
        }
        fileURLObservers[key] = document.observe(\.fileURL, options: [.old, .new]) { [weak self, weak document] _, change in
            let previous = change.oldValue??.path
            let current = change.newValue??.path
            DispatchQueue.main.async {
                guard let self, let document else { return }
                self.fileURLDidChange(document, previousPath: previous ?? self.knownFileURLs[key], currentPath: current)
            }
        }
    }

    func observeOpenDocuments() {
        for document in NSDocumentController.shared.documents.compactMap({ $0 as? StandOutDocument }) {
            observeFileURL(of: document)
        }
        let open = Set(NSDocumentController.shared.documents.map { ObjectIdentifier($0) })
        fileURLObservers = fileURLObservers.filter { open.contains($0.key) }
        knownFileURLs = knownFileURLs.filter { open.contains($0.key) }
    }

    func documentSaved(_ document: StandOutDocument) {
        let key = ObjectIdentifier(document)
        let previous = knownFileURLs[key]
        let current = document.fileURL?.path
        if previous == nil, current == nil { return }
        fileURLDidChange(document, previousPath: previous, currentPath: current)
    }

    private func fileURLDidChange(_ document: StandOutDocument, previousPath: String?, currentPath: String?) {
        let key = ObjectIdentifier(document)
        let previousPath = previousPath ?? knownFileURLs[key]
        if let currentPath {
            knownFileURLs[key] = currentPath
        } else {
            knownFileURLs.removeValue(forKey: key)
        }
        if sameFile(previousPath, currentPath) { return }
        if previousPath == nil, currentPath == nil { return }

        let documents = NSDocumentController.shared.documents
        let defaults = QuickEntryPreferences.defaults
        let storedPath = defaults.string(forKey: QuickEntryPreferences.documentPathKey)
        let mostRecentIsOpen = lastDocument.map { last in documents.contains { $0 === last } } ?? false
        let isMostRecent: Bool
        if mostRecentIsOpen {
            isMostRecent = lastDocument === document
        } else if let previousPath {
            isMostRecent = sameFile(previousPath, storedPath)
        } else {
            // An untitled document gained a path, for example through Save As.
            isMostRecent = storedPath == nil && (lastDocument == nil || lastDocument === document)
                && documents.contains { $0 === document }
        }
        guard isMostRecent else { return }
        if let currentPath {
            defaults.set(currentPath, forKey: QuickEntryPreferences.documentPathKey)
        } else if lastDocument === document {
            defaults.removeObject(forKey: QuickEntryPreferences.documentPathKey)
        }
    }

    private func observeNotebook(of document: StandOutDocument) {
        let key = ObjectIdentifier(document)
        guard notebookObservers[key] == nil else { return }
        notebookObservers[key] = document.state.$caretNotebookID
            .combineLatest(document.state.$caretNotebook)
            .dropFirst()
            .sink { [weak self, weak document] _, _ in
                DispatchQueue.main.async {
                    guard let self, let document else { return }
                    let documents = NSDocumentController.shared.documents
                    self.notebookObservers = self.notebookObservers.filter { entry in
                        documents.contains { ObjectIdentifier($0) == entry.key }
                    }
                    guard self.lastDocument === document,
                          documents.contains(where: { $0 === document }) else { return }
                    self.remember(document)
                }
            }
    }

    private func sameFile(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return false }
        if lhs == rhs { return true }
        return canonicalPath(lhs) == canonicalPath(rhs)
    }

    private func canonicalPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        // Resolve the directory, which still exists after the file itself is moved.
        // Resolving the full path of a missing file can leave a symbolic link such as /tmp unresolved.
        let directory = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return directory.appendingPathComponent(url.lastPathComponent).standardizedFileURL.path
    }

    var hasRememberedDocument: Bool {
        guard let path = QuickEntryPreferences.defaults.string(forKey: QuickEntryPreferences.documentPathKey) else {
            return false
        }
        return FileManager.default.fileExists(atPath: path)
    }

    func remember(_ document: StandOutDocument) {
        lastDocument = document
        let defaults = QuickEntryPreferences.defaults
        if let path = document.fileURL?.path {
            defaults.set(path, forKey: QuickEntryPreferences.documentPathKey)
        } else {
            // An unsaved untitled document has no path. Keeping the previous path
            // would send a later background launch to a different file.
            defaults.removeObject(forKey: QuickEntryPreferences.documentPathKey)
        }
        if let id = document.state.caretNotebookID {
            defaults.set(id.uuidString, forKey: QuickEntryPreferences.notebookIDKey)
        }
        if let name = document.state.caretNotebook {
            defaults.set(name, forKey: QuickEntryPreferences.notebookNameKey)
        }
    }

    private var cancelledSubmissions: Set<String> = []

    func cancel(_ id: String) {
        cancelledSubmissions.insert(id)
        QuickEntryPreferences.cancelSubmission(id)
    }

    private func submissionWasCancelled(_ id: String?) -> Bool {
        guard let id else { return false }
        return cancelledSubmissions.contains(id) || QuickEntryPreferences.isSubmissionCancelled(id)
    }

    func add(_ text: String, id: String? = nil) -> QuickEntryReply {
        if submissionWasCancelled(id) {
            return .failed("The task wasn't added.")
        }
        guard let document = destinationDocument() else {
            return .failed("StandOut has no document to add to.")
        }
        document.commitPendingTextForQuickEntry()
        observeFileURL(of: document)
        document.reloadUnprocessedDiskChangeForQuickEntry()
        if document.state.showConflict || document.hasUnprocessedDiskChangeForQuickEntry() {
            return .failed("The task wasn't added because the file changed on disk.")
        }
        guard let model = document.state.file.document else {
            return .failed("The task wasn't added because the document couldn't be read.")
        }
        let defaults = QuickEntryPreferences.defaults
        let storedID = defaults.string(forKey: QuickEntryPreferences.notebookIDKey).flatMap(UUID.init(uuidString:))
        let storedName = defaults.string(forKey: QuickEntryPreferences.notebookNameKey)
        let sameDocument = lastDocument === document || sameFile(document.fileURL?.path, defaults.string(forKey: QuickEntryPreferences.documentPathKey))
        let notebook = addressedNotebook(
            caretName: sameDocument ? (document.state.caretNotebook ?? storedName) : document.state.caretNotebook,
            caretID: sameDocument ? (document.state.caretNotebookID ?? storedID) : document.state.caretNotebookID,
            in: model
        )
        guard let notebook else {
            return .failed("The task wasn't added because the document has no notebook.")
        }
        if submissionWasCancelled(id) {
            return .failed("The task wasn't added.")
        }
        let before = model
        document.editDocument(actionName: "Quick Entry") { doc in
            doc = quickEntry(text, notebook: notebook.name, notebookID: notebook.id, in: doc)
        }
        guard document.state.file.document != before else {
            return .failed("The task wasn't added.")
        }
        remember(document)
        return .added
    }

    func destinationDocument() -> StandOutDocument? {
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? StandOutDocument }
        if let lastDocument, documents.contains(where: { $0 === lastDocument }) {
            return lastDocument
        }
        if let path = QuickEntryPreferences.defaults.string(forKey: QuickEntryPreferences.documentPathKey) {
            if let open = documents.first(where: { sameFile($0.fileURL?.path, path) }) {
                return open
            }
            if FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                if let opened = openWithoutActivatingIfBackground(url) {
                    return opened
                }
            }
        }
        if let current = NSDocumentController.shared.currentDocument as? StandOutDocument {
            return current
        }
        if let first = documents.first {
            return first
        }
        if let url = autosavedDocumentURLs().first,
           let opened = openWithoutActivatingIfBackground(url) {
            return opened
        }
        return (try? NSDocumentController.shared.openUntitledDocumentAndDisplay(!QuickEntryLaunch.suppressesWindows)) as? StandOutDocument
    }

    private func openWithoutActivatingIfBackground(_ url: URL) -> StandOutDocument? {
        let controller = NSDocumentController.shared
        if let existing = controller.documents.compactMap({ $0 as? StandOutDocument }).first(where: { sameFile($0.fileURL?.path, url.path) }) {
            if !QuickEntryLaunch.suppressesWindows {
                if existing.windowControllers.isEmpty {
                    existing.makeWindowControllers()
                }
                existing.showWindows()
            }
            return existing
        }
        guard let opened = try? controller.makeDocument(withContentsOf: url, ofType: taskPaperType) else {
            return nil
        }
        controller.addDocument(opened)
        if let opened = opened as? StandOutDocument {
            observeFileURL(of: opened)
        }
        if !QuickEntryLaunch.suppressesWindows {
            opened.makeWindowControllers()
            opened.showWindows()
        }
        return opened as? StandOutDocument
    }
}

@MainActor
enum QuickEntryLaunch {
    static let background = CommandLine.arguments.contains("--quick-entry-background")
    /// True while a background launch must keep its document windows off screen.
    /// It ends when the user brings StandOut forward.
    static var suppressesWindows = background
    private static var hiddenWindows: [NSWindow] = []

    static func hideWindow(_ window: NSWindow) {
        guard suppressesWindows, window.isVisible else { return }
        if !hiddenWindows.contains(where: { $0 === window }) {
            hiddenWindows.append(window)
        }
        window.orderOut(nil)
    }

    static func hideDocumentWindows() {
        guard suppressesWindows else { return }
        for window in NSApp.windows where window.isVisible {
            if window.windowController?.document is StandOutDocument {
                hideWindow(window)
            }
        }
    }

    static func revealWindowsForUser() {
        guard suppressesWindows else { return }
        suppressesWindows = false
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? StandOutDocument }
        if documents.isEmpty {
            _ = QuickEntryReceiver.shared.destinationDocument()
        }
        for document in NSDocumentController.shared.documents.compactMap({ $0 as? StandOutDocument }) {
            if document.windowControllers.isEmpty {
                document.makeWindowControllers()
            }
            document.showWindows()
        }
        for window in hiddenWindows where !window.isVisible {
            window.orderFront(nil)
        }
        hiddenWindows.removeAll()
    }
}
