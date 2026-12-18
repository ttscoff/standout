import AppKit
import SwiftUI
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

func todayStamp(now: Date = Date()) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: now)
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

    override init() {
        state = EditorState(file: openFile(newDocumentText))
        super.init()
        fileType = taskPaperType
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        let host = StandOutHost(rootView: EditorView(document: self))
        let window = NSWindow(contentViewController: host)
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
            state.file = openFile(text)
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

    func editDocument(_ body: (inout StandOutCore.Document) -> Void) {
        guard var document = state.file.document else { return }
        body(&document)
        state.file = OpenedFile(body: .taskpaper(document))
        updateChangeCount(.changeDone)
    }

    func beginReview(notebookID: UUID) {
        guard let document = state.file.document else { return }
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
        state.file = OpenedFile(body: .taskpaper(update.document))
        state.review = update.state
        if update.document != document { updateChangeCount(.changeDone) }
        if update.ended { state.showingReview = false }
        rememberPlace()
    }

    func rememberPlace() {
        guard let path = fileURL?.path, let review = state.review else { return }
        PlaceStore.save(path: path, state: review)
    }

    override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        switch saveOperation {
        case .autosaveInPlaceOperation, .autosaveElsewhereOperation, .autosaveAsOperation:
            if state.showConflict {
                completionHandler(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
                return
            }
        default:
            break
        }
        let clearConflict = saveOperation == .saveOperation && state.showConflict
        super.save(to: url, ofType: typeName, for: saveOperation) { error in
            // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
            Swift.Task { @MainActor in
                if error == nil {
                    self.rememberPlace()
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
        }
    }

    override nonisolated func presentedItemDidChange() {
        guard let url = fileURL, let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return }
        // StandOutCore.Task is the model type, so the hop has to name Swift.Task.
        Swift.Task { @MainActor in
            self.handleDisk(text)
        }
    }

    private func currentText() -> String {
        if let text = writeBack(state.file) { return text }
        if case .raw(let raw) = state.file.body { return raw }
        return ""
    }

    func handleDisk(_ text: String) {
        if text == currentText() { return }
        switch resolveDiskChange(hasUnsavedEdits: isDocumentEdited) {
        case .reload:
            guard let url = fileURL else { return }
            try? revert(toContentsOf: url, ofType: fileType ?? taskPaperType)
        case .keep:
            state.showConflict = true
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
