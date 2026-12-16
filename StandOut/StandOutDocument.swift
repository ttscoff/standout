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
    @Published var caretID: UUID?
    @Published var collapsed: Set<UUID>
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

func todayStamp(now: Date = Date()) -> String {
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: now)
}

@MainActor
final class StandOutDocument: NSDocument {
    let state: EditorState

    override init() {
        state = EditorState(file: openFile(newDocumentText))
        super.init()
        fileType = "com.ttscoff.standout.taskpaper"
    }

    override class var autosavesInPlace: Bool { true }

    override func makeWindowControllers() {
        let host = NSHostingController(rootView: EditorView(document: self))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 640, height: 720))
        window.minSize = NSSize(width: 420, height: 320)
        window.titleVisibility = .visible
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
}
