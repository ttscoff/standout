import AppKit
import SwiftUI
import UniformTypeIdentifiers
import StandOutCore

@MainActor
final class EditorState: ObservableObject {
    @Published var file: OpenedFile
    @Published var search = ""
    @Published var showingReview = false
    @Published var review: ReviewState?
    @Published var caretNotebook: String?
    @Published var caretNotebookID: UUID?
    @Published var caretID: UUID?
    @Published var collapsed: Set<UUID>
    @Published var shownPage: [UUID: UUID] = [:]
    @Published var showConflict = false
    @Published var capture = ""
    @Published var rephrase = ""
    @Published var note = ""

    init(file: OpenedFile) {
        self.file = file
        self.collapsed = dismissedPageIDs(in: file.document)
    }
}

func dismissedPageIDs(in document: StandOutCore.Document?) -> Set<UUID> {
    guard let document else { return [] }
    var ids = Set<UUID>()
    for notebook in notebooks(in: document) {
        for page in pages(of: notebook) where hasTag(page.tags, "dismissed") {
            ids.insert(page.id)
        }
    }
    return ids
}

func addressedNotebook(
    caretName: String?,
    caretID: UUID?,
    in model: StandOutCore.Document
) -> (name: String, id: UUID?)? {
    let known = notebooks(in: model)
    if let caretID, let match = known.first(where: { $0.id == caretID }) {
        return (match.name, match.id)
    }
    guard let name = caretName ?? known.first?.name else { return nil }
    return (name, nil)
}

let taskPaperType = "com.taskpaper.text"

struct ExternalEditor: Equatable, Identifiable {
    var name: String
    var bundleID: String?
    var url: URL
    var id: String { bundleID ?? url.path }
}

enum TaskPaperApp {
    static let bundleIDs = [
        "com.hogbaysoftware.TaskPaper3",
        "com.hogbaysoftware.TaskPaper3-setapp"
    ]

    static func url() -> URL? {
        bundleIDs.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }
}

enum ExternalEditorStore {
    private static let key = "externalEditors"

    private struct Stored: Codable {
        var name: String
        var bundleID: String?
        var path: String
    }

    private static func loadStored() -> [Stored] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return [] }
        return stored
    }

    static func resolved() -> [ExternalEditor] {
        let stored = loadStored()
        var seen = Set<String>()
        return stored.compactMap { item in
            let url: URL?
            if let bundleID = item.bundleID {
                url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            } else {
                let candidate = URL(fileURLWithPath: item.path)
                url = FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
            }
            guard let url else { return nil }
            let identity = item.bundleID ?? url.path
            guard seen.insert(identity).inserted else { return nil }
            return ExternalEditor(name: item.name, bundleID: item.bundleID, url: url)
        }
    }

    static func remember(url: URL) {
        let bundleID = Bundle(url: url)?.bundleIdentifier
        if let bundleID, TaskPaperApp.bundleIDs.contains(bundleID) { return }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.lowercased().hasSuffix(".app") {
            name = String(name.dropLast(4))
        }
        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        var stored = loadStored()
        stored.removeAll { item in
            if let bundleID, item.bundleID == bundleID { return true }
            return item.path == url.path
        }
        stored.insert(Stored(name: name, bundleID: bundleID, path: url.path), at: 0)
        if stored.count > 8 { stored = Array(stored.prefix(8)) }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

func todayStamp(now: Date = Date()) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: now)
}

final class StandOutDocumentWindow: NSWindow {
    private var blocksOrdering: Bool {
        MainActor.assumeIsolated { QuickEntryLaunch.suppressesWindows }
    }

    override func orderFront(_ sender: Any?) {
        if blocksOrdering {
            super.orderOut(nil)
            return
        }
        super.orderFront(sender)
    }

    override func orderFrontRegardless() {
        if blocksOrdering {
            super.orderOut(nil)
            return
        }
        super.orderFrontRegardless()
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        if blocksOrdering {
            super.orderOut(nil)
            return
        }
        super.makeKeyAndOrderFront(sender)
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if blocksOrdering, place != .out {
            super.order(.out, relativeTo: otherWin)
            return
        }
        super.order(place, relativeTo: otherWin)
    }
}

private final class StandOutHost<Content: View>: NSHostingController<Content> {
    override func viewDidAppear() {
        super.viewDidAppear()
        DispatchQueue.main.async {
            installStandOutMenus()
        }
    }
}

@MainActor
final class StandOutDocument: NSDocument {
    let state: EditorState
    private var diskBaseline: String?

    override init() {
        state = EditorState(file: openFile(newDocumentText))
        super.init()
        fileType = taskPaperType
    }

    override class var autosavesInPlace: Bool { true }

    override func showWindows() {
        if QuickEntryLaunch.suppressesWindows {
            if windowControllers.isEmpty {
                makeWindowControllers()
            }
            for controller in windowControllers {
                if let window = controller.window {
                    QuickEntryLaunch.hideWindow(window)
                    window.orderOut(nil)
                }
            }
            return
        }
        super.showWindows()
    }

    override func makeWindowControllers() {
        let host = StandOutHost(rootView: EditorView(document: self))
        let window = StandOutDocumentWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 640, height: 720))
        window.minSize = NSSize(width: 420, height: 320)
        window.titleVisibility = .visible
        window.isRestorable = true
        let controller = NSWindowController(window: window)
        addWindowController(controller)
        window.center()
    }

    override func read(from data: Data, ofType typeName: String) throws {
        // NSDocument's read is nonisolated; the editor state is main-actor isolated.
        try MainActor.assumeIsolated {
            let text = String(data: data, encoding: .utf8) ?? ""
            diskBaseline = text
            state.file = openFile(text)
            undoManager?.removeAllActions()
            state.collapsed = dismissedPageIDs(in: state.file.document)
            state.shownPage = [:]
            state.showingReview = false
            state.review = nil
            state.showConflict = false
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        if case .raw(let text) = state.file.body { return Data(text.utf8) }
        guard let text = writeBack(state.file) else { return Data() }
        return Data(text.utf8)
    }

    override func write(to url: URL, ofType typeName: String) throws {
        // NSDocument's write is nonisolated; the editor state is main-actor isolated.
        try MainActor.assumeIsolated {
            if case .raw = state.file.body { return }
            let attempt = StandOutCore.save(file: state.file) { text in
                try Data(text.utf8).write(to: url, options: .atomic)
            }
            if let error = attempt.error {
                throw NSError(domain: "StandOut", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
            }
        }
    }

    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        if case .raw = state.file.body { return }
        super.updateChangeCount(change)
    }

    func editDocument(actionName: String = "Change", _ body: (inout StandOutCore.Document) -> Void) {
        guard var document = state.file.document else { return }
        let previous = currentUndoState()
        body(&document)
        guard document != previous.file.document else { return }
        state.file = OpenedFile(body: .taskpaper(document))
        registerUndo(restoring: previous, actionName: actionName)
        updateChangeCount(.changeDone)
    }

    private struct UndoState {
        var file: OpenedFile
        var review: ReviewState?
        var showingReview: Bool
        var rephrase: String
        var note: String
        var collapsed: Set<UUID>
        var shownPage: [UUID: UUID]
        var caretID: UUID?
        var caretNotebook: String?
        var caretNotebookID: UUID?
    }

    private func currentUndoState() -> UndoState {
        UndoState(
            file: state.file,
            review: state.review,
            showingReview: state.showingReview,
            rephrase: state.rephrase,
            note: state.note,
            collapsed: state.collapsed,
            shownPage: state.shownPage,
            caretID: state.caretID,
            caretNotebook: state.caretNotebook,
            caretNotebookID: state.caretNotebookID
        )
    }

    private func registerUndo(restoring previous: UndoState, actionName: String) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.restore(previous, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
    }

    private func restore(_ previous: UndoState, actionName: String) {
        let current = currentUndoState()
        state.file = previous.file
        state.review = previous.review
        state.showingReview = previous.showingReview
        state.rephrase = previous.rephrase
        state.note = previous.note
        state.collapsed = previous.collapsed
        state.shownPage = previous.shownPage
        state.caretID = previous.caretID
        state.caretNotebook = previous.caretNotebook
        state.caretNotebookID = previous.caretNotebookID
        registerUndo(restoring: current, actionName: actionName)
        updateChangeCount(undoManager?.isRedoing == true ? .changeRedone : .changeUndone)
        rememberPlace()
    }

    @objc func undo(_ sender: Any?) {
        commitPendingText()
        undoManager?.undo()
    }

    @objc func redo(_ sender: Any?) {
        commitPendingText()
        undoManager?.redo()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(undo(_:)) {
            if let undoManager, undoManager.canUndo {
                menuItem.title = undoManager.undoMenuItemTitle
                return true
            }
            menuItem.title = "Undo"
            return false
        }
        if menuItem.action == #selector(redo(_:)) {
            if let undoManager, undoManager.canRedo {
                menuItem.title = undoManager.redoMenuItemTitle
                return true
            }
            menuItem.title = "Redo"
            return false
        }
        return super.validateMenuItem(menuItem)
    }

    func commitPendingTextForQuickEntry() {
        commitPendingText()
    }

    func commitPendingText() {
        for controller in windowControllers {
            controller.window?.makeFirstResponder(nil)
        }
    }

    func beginReview(notebookID: UUID) {
        commitPendingText()
        guard var document = state.file.document else { return }
        let cleaned = removeEmptyTasks(in: document)
        if cleaned != document {
            editDocument(actionName: "Delete") { doc in
                doc = removeEmptyTasks(in: doc)
            }
            document = state.file.document ?? cleaned
        }
        let stored = fileURL.flatMap { PlaceStore.load(path: $0.path) } ?? state.review
        let target = notebooks(in: document).first { $0.id == notebookID }
        state.review = startReview(
            document: document,
            notebookID: notebookID,
            notebookName: target?.name,
            stored: stored
        )
        if state.rephrase.isEmpty, let review = state.review, review.phase == .rephrase,
           let line = offeredLine(document: document, state: review) {
            state.rephrase = line
        }
        state.showingReview = true
        rememberPlace()
    }

    func performReview(_ action: ReviewAction) {
        guard let document = state.file.document, let review = state.review else { return }
        let update = applyReview(action, to: document, state: review, today: todayStamp())
        let previous = currentUndoState()
        state.file = OpenedFile(body: .taskpaper(update.document))
        state.review = update.state
        if update.document != document {
            registerUndo(restoring: previous, actionName: "Review")
            updateChangeCount(.changeDone)
        }
        if update.ended { state.showingReview = false }
        rememberPlace()
    }

    func rememberPlace() {
        guard let path = fileURL?.path, let review = state.review else { return }
        PlaceStore.save(path: path, state: review)
    }

    override func autosave(
        withImplicitCancellability autosavingIsImplicitlyCancellable: Bool,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        // Quit and Close autosave with cancellability off, and that path does not
        // call canClose. A user-cancelled error there aborts Quit with no dialog.
        // Ask here so Save or Revert can finish the autosave and Quit can continue.
        if state.showConflict {
            if autosavingIsImplicitlyCancellable {
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                return
            }
            resolveConflictForClose(completionHandler)
            return
        }
        super.autosave(withImplicitCancellability: autosavingIsImplicitlyCancellable, completionHandler: completionHandler)
    }

    override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        switch saveOperation {
        case .autosaveInPlaceOperation, .autosaveElsewhereOperation, .autosaveAsOperation:
            // A background autosave must not overwrite the copy on disk.
            if state.showConflict, autosavingIsImplicitlyCancellable {
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                return
            }
        default:
            break
        }
        let clearConflict = saveOperation == .saveOperation && state.showConflict
        // An explicit Save while the banner is up means keep this version.
        // Without the current disk date, NSDocument refuses the write and
        // asks again, which leaves Quit waiting on that second panel.
        if clearConflict {
            acceptCurrentDiskDate()
        }
        super.save(to: url, ofType: typeName, for: saveOperation) { error in
            // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
            Swift.Task { @MainActor in
                if error == nil {
                    self.diskBaseline = self.currentText()
                    self.rememberPlace()
                    QuickEntryReceiver.shared.observeFileURL(of: self)
                    QuickEntryReceiver.shared.documentSaved(self)
                    if clearConflict {
                        self.state.showConflict = false
                    }
                }
                completionHandler(error)
            }
        }
    }

    override nonisolated func presentedItemDidMove(to newURL: URL) {
        super.presentedItemDidMove(to: newURL)
        // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
        Swift.Task { @MainActor in
            self.rememberPlace()
            QuickEntryReceiver.shared.documentSaved(self)
        }
    }

    override nonisolated func presentedItemDidChange() {
        guard let url = fileURL, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return }
        // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
        Swift.Task { @MainActor in
            self.handleDisk(text)
        }
    }

    /// Reloads a disk change when the document has no unsaved edits, matching
    /// the reload that normal disk handling performs for that document.
    func reloadUnprocessedDiskChangeForQuickEntry() {
        guard !state.showConflict, !isDocumentEdited,
              hasUnprocessedDiskChangeForQuickEntry(),
              let url = fileURL else { return }
        try? revert(toContentsOf: url, ofType: fileType ?? taskPaperType)
    }

    /// Reads the file now, so a disk change that file coordination has not
    /// delivered yet is still noticed before Quick Entry edits the document.
    func hasUnprocessedDiskChangeForQuickEntry() -> Bool {
        if state.showConflict { return true }
        guard let url = fileURL,
              FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) else {
            return false
        }
        if text == currentText() { return false }
        if let diskBaseline, text == diskBaseline { return false }
        return true
    }

    private func currentText() -> String {
        if let text = writeBack(state.file) { return text }
        if case .raw(let raw) = state.file.body { return raw }
        return ""
    }

    func handleDisk(_ text: String) {
        if text == currentText() { return }
        // A file notification can arrive while the file on disk still has the
        // contents this document last read or saved. That is not a change from disk.
        if let diskBaseline, text == diskBaseline { return }
        switch resolveDiskChange(hasUnsavedEdits: isDocumentEdited) {
        case .reload:
            guard let url = fileURL else { return }
            try? revert(toContentsOf: url, ofType: fileType ?? taskPaperType)
        case .keep:
            state.showConflict = true
        }
    }

    private var conflictCloseWaiters: [((any Error)?) -> Void] = []
    private var resolvingConflictForClose = false

    private func resolveConflictForClose(_ completionHandler: @escaping ((any Error)?) -> Void) {
        conflictCloseWaiters.append(completionHandler)
        guard !resolvingConflictForClose else { return }
        resolvingConflictForClose = true
        let alert = NSAlert()
        alert.messageText = "This file changed on disk."
        alert.informativeText = "Save keeps your version. Revert goes back to the copy on disk."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Revert")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.last?.keyEquivalent = "\u{1b}"
        let choose: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn:
                self.saveThenFinishClose()
            case .alertSecondButtonReturn:
                self.revertThenFinishClose()
            default:
                self.finishConflictClose(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            }
        }
        guard let window = windowForSheet else {
            choose(alert.runModal())
            return
        }
        alert.beginSheetModal(for: window, completionHandler: choose)
    }

    private func acceptCurrentDiskDate() {
        guard let url = fileURL else { return }
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        if let date = values?.contentModificationDate {
            fileModificationDate = date
        }
    }

    private func saveThenFinishClose() {
        guard let url = fileURL else {
            finishConflictClose(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }
        save(to: url, ofType: fileType ?? taskPaperType, for: .saveOperation) { error in
            Swift.Task { @MainActor in
                if let error {
                    self.presentError(error)
                    self.finishConflictClose(error)
                } else {
                    self.finishConflictClose(nil)
                }
            }
        }
    }

    private func revertThenFinishClose() {
        guard let url = fileURL else {
            finishConflictClose(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
            return
        }
        do {
            try revert(toContentsOf: url, ofType: fileType ?? taskPaperType)
            state.showConflict = false
            finishConflictClose(nil)
        } catch {
            presentError(error)
            finishConflictClose(error)
        }
    }

    private func finishConflictClose(_ error: (any Error)?) {
        let waiters = conflictCloseWaiters
        conflictCloseWaiters = []
        resolvingConflictForClose = false
        for waiter in waiters {
            waiter(error)
        }
    }

    func saveOverDisk() {
        guard let url = fileURL else { return }
        save(to: url, ofType: fileType ?? taskPaperType, for: .saveOperation) { error in
            // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
            Swift.Task { @MainActor in
                if let error {
                    self.presentError(error)
                } else {
                    self.state.showConflict = false
                }
            }
        }
    }

    func openInEditor(at appURL: URL) {
        let launch: @MainActor (URL) -> Void = { [weak self] url in
            guard let self else { return }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { _, error in
                guard let error else { return }
                Swift.Task { @MainActor in
                    self.presentError(error)
                }
            }
        }
        if let url = fileURL {
            guard isDocumentEdited || state.showConflict else {
                launch(url)
                return
            }
            save(to: url, ofType: fileType ?? taskPaperType, for: .saveOperation) { error in
                Swift.Task { @MainActor in
                    if let error {
                        self.presentError(error)
                    } else {
                        launch(self.fileURL ?? url)
                    }
                }
            }
            return
        }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: "taskpaper") {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = "Untitled.taskpaper"
        panel.prompt = "Save"
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.save(to: url, ofType: taskPaperType, for: .saveAsOperation) { error in
                Swift.Task { @MainActor in
                    if let error {
                        self.presentError(error)
                    } else {
                        launch(self.fileURL ?? url)
                    }
                }
            }
        }
    }

    func revertFromDisk() {
        guard let url = fileURL else { return }
        do {
            try revert(toContentsOf: url, ofType: fileType ?? taskPaperType)
            state.showConflict = false
        } catch {
            presentError(error)
        }
    }
}
