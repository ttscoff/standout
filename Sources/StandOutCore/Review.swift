import Foundation

public enum ReviewPhase: String, Codable, Equatable {
    case quickRead
    case lap
    case working
    case rephrase
    case clear
}

public struct ReviewState: Codable, Equatable {
    public var notebookName: String
    public var pageIndex: Int
    public var pageName: String
    public var phase: ReviewPhase
    public var taskIDs: [UUID]
    public var lines: [String]
    public var currentIndex: Int
    public var passed: [Int]
    public var lapStart: Int
    public var finishedSomething: Bool
    public var notebookID: UUID?

    public init(
        notebookName: String,
        pageIndex: Int,
        pageName: String,
        phase: ReviewPhase,
        taskIDs: [UUID],
        lines: [String],
        currentIndex: Int,
        passed: [Int],
        lapStart: Int,
        finishedSomething: Bool,
        notebookID: UUID? = nil
    ) {
        self.notebookName = notebookName
        self.pageIndex = pageIndex
        self.pageName = pageName
        self.phase = phase
        self.taskIDs = taskIDs
        self.lines = lines
        self.currentIndex = currentIndex
        self.passed = passed
        self.lapStart = lapStart
        self.finishedSomething = finishedSomething
        self.notebookID = notebookID
    }

    public static func clear(notebook: String, notebookID: UUID? = nil) -> ReviewState {
        ReviewState(
            notebookName: notebook,
            pageIndex: -1,
            pageName: "",
            phase: .clear,
            taskIDs: [],
            lines: [],
            currentIndex: 0,
            passed: [],
            lapStart: 0,
            finishedSomething: false,
            notebookID: notebookID
        )
    }
}

extension ReviewState {
    private enum CodingKeys: String, CodingKey {
        case notebookName
        case pageIndex
        case pageName
        case phase
        case taskIDs
        case lines
        case currentIndex
        case passed
        case lapStart
        case finishedSomething
        case notebookID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        notebookName = try container.decode(String.self, forKey: .notebookName)
        pageIndex = try container.decode(Int.self, forKey: .pageIndex)
        pageName = try container.decode(String.self, forKey: .pageName)
        phase = try container.decode(ReviewPhase.self, forKey: .phase)
        taskIDs = try container.decode([UUID].self, forKey: .taskIDs)
        lines = try container.decode([String].self, forKey: .lines)
        currentIndex = try container.decode(Int.self, forKey: .currentIndex)
        passed = try container.decode([Int].self, forKey: .passed)
        lapStart = try container.decode(Int.self, forKey: .lapStart)
        finishedSomething = try container.decode(Bool.self, forKey: .finishedSomething)
        notebookID = try container.decodeIfPresent(UUID.self, forKey: .notebookID)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(notebookName, forKey: .notebookName)
        try container.encode(pageIndex, forKey: .pageIndex)
        try container.encode(pageName, forKey: .pageName)
        try container.encode(phase, forKey: .phase)
        try container.encode(taskIDs, forKey: .taskIDs)
        try container.encode(lines, forKey: .lines)
        try container.encode(currentIndex, forKey: .currentIndex)
        try container.encode(passed, forKey: .passed)
        try container.encode(lapStart, forKey: .lapStart)
        try container.encode(finishedSomething, forKey: .finishedSomething)
        try container.encodeIfPresent(notebookID, forKey: .notebookID)
    }
}

public enum ReviewAction: Equatable {
    case read
    case standsOut
    case keepGoing
    case done
    case beginRephrase
    case confirmRephrase(String)
    case cancelRephrase
    case addNote(String)
    case capture(String)
    case end
}

public struct ReviewUpdate: Equatable {
    public var document: Document
    public var state: ReviewState
    public var ended: Bool

    public init(document: Document, state: ReviewState, ended: Bool) {
        self.document = document
        self.state = state
        self.ended = ended
    }
}

func notebook(named name: String, in document: Document) -> Project? {
    notebooks(in: document).first { $0.name == name }
}

func notebook(id: UUID?, named name: String, in document: Document) -> Project? {
    if let id, let match = notebooks(in: document).first(where: { $0.id == id }) {
        return match
    }
    return notebook(named: name, in: document)
}

func page(in notebook: Project, index: Int) -> Project? {
    let found = pages(of: notebook)
    guard found.indices.contains(index) else { return nil }
    return found[index]
}

func firstActiveIndex(in notebook: Project) -> Int? {
    pages(of: notebook).firstIndex(where: isActivePage)
}

func nextActiveIndex(in notebook: Project, after index: Int) -> Int? {
    let found = pages(of: notebook)
    let active = found.indices.filter { isActivePage(found[$0]) }
    guard !active.isEmpty else { return nil }
    return active.first { $0 > index } ?? active[0]
}

func arrival(notebook: Project, notebookName: String, pageIndex: Int) -> ReviewState {
    let page = pages(of: notebook)[pageIndex]
    let tasks = outstandingTasks(of: page)
    return ReviewState(
        notebookName: notebookName,
        pageIndex: pageIndex,
        pageName: page.name,
        phase: .quickRead,
        taskIDs: tasks.map(\.id),
        lines: tasks.map(taskLine),
        currentIndex: 0,
        passed: [],
        lapStart: 0,
        finishedSomething: false,
        notebookID: notebook.id
    )
}

func rebound(_ stored: ReviewState, notebook: Project) -> ReviewState? {
    guard let page = page(in: notebook, index: stored.pageIndex) else { return nil }
    guard page.name == stored.pageName, isActivePage(page) else { return nil }
    let tasks = outstandingTasks(of: page)
    let lines = tasks.map(taskLine)
    guard lines == stored.lines else { return nil }
    var state = stored
    state.taskIDs = tasks.map(\.id)
    state.notebookID = notebook.id
    return state
}

public func startReview(document: Document, notebookName: String?, stored: ReviewState?) -> ReviewState {
    startReview(document: document, notebookID: nil, notebookName: notebookName, stored: stored)
}

public func startReview(
    document: Document,
    notebookID: UUID?,
    notebookName: String?,
    stored: ReviewState?
) -> ReviewState {
    let known = notebooks(in: document)
    let selected: Project?
    let resolvedName: String?
    if let notebookID, let match = known.first(where: { $0.id == notebookID }) {
        selected = match
        resolvedName = match.name
    } else {
        resolvedName = notebookName.flatMap { name in known.contains { $0.name == name } ? name : nil } ?? known.first?.name
        selected = resolvedName.flatMap { notebook(named: $0, in: document) }
    }
    guard let resolvedName, let notebook = selected else {
        return .clear(notebook: resolvedName ?? "")
    }
    if let stored, stored.notebookName == notebook.name, let resumed = rebound(stored, notebook: notebook) {
        return resumed
    }
    guard let index = firstActiveIndex(in: notebook) else {
        return .clear(notebook: resolvedName, notebookID: notebook.id)
    }
    return arrival(notebook: notebook, notebookName: resolvedName, pageIndex: index)
}

public func canAnswer(_ state: ReviewState, index: Int) -> Bool {
    guard state.phase == .lap, state.taskIDs.indices.contains(index) else { return false }
    return index == state.currentIndex && !state.passed.contains(index)
}

public func offeredLine(document: Document, state: ReviewState) -> String? {
    guard state.phase == .lap || state.phase == .working || state.phase == .rephrase else { return nil }
    guard state.taskIDs.indices.contains(state.currentIndex) else { return nil }
    return task(id: state.taskIDs[state.currentIndex], in: document)?.text
}

private func unchanged(_ document: Document, _ state: ReviewState) -> ReviewUpdate {
    ReviewUpdate(document: document, state: state, ended: false)
}

private func moveOn(document: Document, state: ReviewState, after index: Int) -> ReviewUpdate {
    guard let notebook = notebook(id: state.notebookID, named: state.notebookName, in: document),
          let next = nextActiveIndex(in: notebook, after: index) else {
        return ReviewUpdate(
            document: document,
            state: .clear(notebook: state.notebookName, notebookID: state.notebookID),
            ended: false
        )
    }
    return ReviewUpdate(
        document: document,
        state: arrival(notebook: notebook, notebookName: notebook.name, pageIndex: next),
        ended: false
    )
}

private func endVisit(document: Document, state: ReviewState, today: String) -> ReviewUpdate {
    var document = document
    if !state.finishedSomething,
       let notebook = notebook(id: state.notebookID, named: state.notebookName, in: document),
       let page = page(in: notebook, index: state.pageIndex),
       !hasTag(page.tags, "open") {
        document = dismissPage(
            notebook: state.notebookName,
            notebookID: notebook.id,
            pageIndex: state.pageIndex,
            today: today,
            in: document
        )
    }
    return moveOn(document: document, state: state, after: state.pageIndex)
}

public func dismissPage(notebook name: String, pageIndex: Int, today: String, in document: Document) -> Document {
    dismissPage(notebook: name, notebookID: nil, pageIndex: pageIndex, today: today, in: document)
}

func dismissPage(
    notebook name: String,
    notebookID: UUID?,
    pageIndex: Int,
    today: String,
    in document: Document
) -> Document {
    mapNotebook(named: name, id: notebookID, in: document) { notebook in
        var notebook = notebook
        let projectIndexes = notebook.children.indices.filter {
            if case .project = notebook.children[$0] { return true }
            return false
        }
        guard projectIndexes.indices.contains(pageIndex) else { return notebook }
        let childIndex = projectIndexes[pageIndex]
        guard case .project(var page) = notebook.children[childIndex] else { return notebook }
        page.tags = settingTag(page.tags, name: "dismissed", value: today)
        page.children = page.children.map { child in
            guard case .task(var task) = child, isOutstanding(task) else { return child }
            task.tags = settingTag(task.tags, name: "dismissed", value: today)
            return .task(task)
        }
        notebook.children[childIndex] = .project(page)
        return notebook
    }
}

private func continueAfterFinish(
    document: Document,
    state: ReviewState,
    oldIDs: [UUID]
) -> ReviewUpdate {
    guard let notebook = notebook(id: state.notebookID, named: state.notebookName, in: document),
          let page = page(in: notebook, index: state.pageIndex) else {
        return ReviewUpdate(
            document: document,
            state: .clear(notebook: state.notebookName, notebookID: state.notebookID),
            ended: false
        )
    }
    let tasks = outstandingTasks(of: page)
    if tasks.isEmpty {
        return moveOn(document: document, state: state, after: state.pageIndex)
    }
    let later = oldIDs.dropFirst(state.currentIndex + 1)
    let nextID = later.first { id in tasks.contains { $0.id == id } } ?? tasks[0].id
    let nextIndex = tasks.firstIndex { $0.id == nextID } ?? 0
    var state = state
    state.phase = .lap
    state.taskIDs = tasks.map(\.id)
    state.lines = tasks.map(taskLine)
    state.currentIndex = nextIndex
    state.lapStart = nextIndex
    state.passed = []
    state.finishedSomething = true
    state.pageName = page.name
    return ReviewUpdate(document: document, state: state, ended: false)
}

private func finishCurrent(
    document: Document,
    state: ReviewState,
    today: String,
    replacement: String?
) -> ReviewUpdate {
    guard state.taskIDs.indices.contains(state.currentIndex) else { return unchanged(document, state) }
    let finishedID = state.taskIDs[state.currentIndex]
    let oldIDs = state.taskIDs
    var document = markDone(taskID: finishedID, today: today, in: document)
    if let replacement {
        let trimmed = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            document = capture(
                trimmed,
                notebook: state.notebookName,
                notebookID: state.notebookID,
                today: today,
                in: document
            )
        }
    }
    return continueAfterFinish(document: document, state: state, oldIDs: oldIDs)
}

private func captureDuringReview(
    _ text: String,
    document: Document,
    state: ReviewState,
    today: String
) -> ReviewUpdate {
    let updated = capture(text, notebook: state.notebookName, notebookID: state.notebookID, today: today, in: document)
    guard state.phase != .clear,
          let notebook = notebook(id: state.notebookID, named: state.notebookName, in: updated),
          let page = page(in: notebook, index: state.pageIndex) else {
        return ReviewUpdate(document: updated, state: state, ended: false)
    }
    let tasks = outstandingTasks(of: page)
    let currentID = state.taskIDs.indices.contains(state.currentIndex) ? state.taskIDs[state.currentIndex] : nil
    var state = state
    state.taskIDs = tasks.map(\.id)
    state.lines = tasks.map(taskLine)
    state.pageName = page.name
    if let currentID, let index = tasks.firstIndex(where: { $0.id == currentID }) {
        state.currentIndex = index
    }
    return ReviewUpdate(document: updated, state: state, ended: false)
}

public func applyReview(
    _ action: ReviewAction,
    to document: Document,
    state: ReviewState,
    today: String
) -> ReviewUpdate {
    switch action {
    case .end:
        return ReviewUpdate(document: document, state: state, ended: true)
    case .capture(let text):
        return captureDuringReview(text, document: document, state: state, today: today)
    default:
        break
    }
    guard state.phase != .clear else { return unchanged(document, state) }
    switch action {
    case .read:
        guard state.phase == .quickRead else { return unchanged(document, state) }
        var state = state
        state.phase = .lap
        state.currentIndex = 0
        state.lapStart = 0
        state.passed = []
        return ReviewUpdate(document: document, state: state, ended: false)
    case .standsOut:
        guard canAnswer(state, index: state.currentIndex) else { return unchanged(document, state) }
        var state = state
        state.phase = .working
        return ReviewUpdate(document: document, state: state, ended: false)
    case .keepGoing:
        guard canAnswer(state, index: state.currentIndex) else { return unchanged(document, state) }
        var state = state
        state.passed.append(state.currentIndex)
        let count = state.taskIDs.count
        guard count > 0 else { return endVisit(document: document, state: state, today: today) }
        let next = (state.currentIndex + 1) % count
        if next == state.lapStart {
            return endVisit(document: document, state: state, today: today)
        }
        state.currentIndex = next
        return ReviewUpdate(document: document, state: state, ended: false)
    case .done:
        guard state.phase == .working else { return unchanged(document, state) }
        return finishCurrent(document: document, state: state, today: today, replacement: nil)
    case .beginRephrase:
        guard state.phase == .working else { return unchanged(document, state) }
        var state = state
        state.phase = .rephrase
        return ReviewUpdate(document: document, state: state, ended: false)
    case .cancelRephrase:
        guard state.phase == .rephrase else { return unchanged(document, state) }
        var state = state
        state.phase = .working
        return ReviewUpdate(document: document, state: state, ended: false)
    case .confirmRephrase(let text):
        guard state.phase == .rephrase || state.phase == .working else { return unchanged(document, state) }
        return finishCurrent(document: document, state: state, today: today, replacement: text)
    case .addNote(let text):
        guard state.phase == .working, state.taskIDs.indices.contains(state.currentIndex) else {
            return unchanged(document, state)
        }
        let updated = addNote(text, to: state.taskIDs[state.currentIndex], in: document)
        return ReviewUpdate(document: updated, state: state, ended: false)
    case .capture, .end:
        return unchanged(document, state)
    }
}

public enum DiskChange: Equatable {
    case reload
    case keep
}

public func resolveDiskChange(hasUnsavedEdits: Bool) -> DiskChange {
    hasUnsavedEdits ? .keep : .reload
}

public struct SaveAttempt: Equatable {
    public var written: Bool
    public var error: String?

    public init(written: Bool, error: String?) {
        self.written = written
        self.error = error
    }
}

public func save(file: OpenedFile, write: (String) throws -> Void) -> SaveAttempt {
    guard let text = writeBack(file) else {
        return SaveAttempt(written: false, error: nil)
    }
    do {
        try write(text)
        return SaveAttempt(written: true, error: nil)
    } catch {
        return SaveAttempt(written: false, error: String(describing: error))
    }
}
