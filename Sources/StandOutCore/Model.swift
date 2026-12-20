import Foundation

public func notebooks(in document: Document) -> [Project] {
    document.blocks.compactMap { block in
        if case .project(let project) = block { return project }
        return nil
    }
}

public func pages(of notebook: Project) -> [Project] {
    notebook.children.compactMap { block in
        if case .project(let page) = block { return page }
        return nil
    }
}

public func directTasks(of project: Project) -> [Task] {
    project.children.compactMap { block in
        if case .task(let task) = block { return task }
        return nil
    }
}

func nextPageName(_ pages: [Project]) -> String {
    let numbers = pages.compactMap { page -> Int? in
        guard page.name.hasPrefix("Page ") else { return nil }
        return Int(page.name.dropFirst("Page ".count))
    }
    return "Page \((numbers.max() ?? 0) + 1)"
}

func unusedNotebookName(_ name: String, existing: [String]) -> String {
    if !existing.contains(name) { return name }
    let prefix = name + " "
    let numbers = existing.compactMap { candidate -> Int? in
        guard candidate.hasPrefix(prefix) else { return nil }
        return Int(candidate.dropFirst(prefix.count))
    }
    var number = (numbers.max() ?? 1) + 1
    if number < 2 { number = 2 }
    while existing.contains("\(name) \(number)") {
        number += 1
    }
    return "\(name) \(number)"
}

func openPageChildIndex(in notebook: Project) -> Int? {
    notebook.children.lastIndex { block in
        if case .project(let page) = block { return hasTag(page.tags, "open") }
        return false
    }
}

public func repair(_ document: Document) -> Document {
    var copy = document
    copy.blocks = copy.blocks.map { block in
        guard case .project(let notebook) = block else { return block }
        return .project(repairNotebook(notebook))
    }
    return copy
}

private func repairNotebook(_ notebook: Project) -> Project {
    var notebook = notebook
    var orphans: [Task] = []
    notebook.children = notebook.children.compactMap { child in
        if case .task(let task) = child {
            orphans.append(task)
            return nil
        }
        return child
    }

    let openIndexes = notebook.children.indices.filter { index in
        if case .project(let page) = notebook.children[index] { return hasTag(page.tags, "open") }
        return false
    }
    if openIndexes.count > 1 {
        for index in openIndexes.dropLast() {
            if case .project(var page) = notebook.children[index] {
                page.tags.removeAll { $0.name == "open" }
                notebook.children[index] = .project(page)
            }
        }
    }

    if openPageChildIndex(in: notebook) == nil {
        let page = Project(name: nextPageName(pages(of: notebook)), tags: [Tag(name: "open")])
        notebook.children.append(.project(page))
    }

    if !orphans.isEmpty, let index = openPageChildIndex(in: notebook),
       case .project(var page) = notebook.children[index] {
        page.children.append(contentsOf: orphans.map { Block.task($0) })
        notebook.children[index] = .project(page)
    }
    return notebook
}

public func outstandingTasks(of project: Project) -> [Task] {
    directTasks(of: project).filter(isOutstanding)
}

public func isBlank(_ task: Task) -> Bool {
    task.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

public func isOutstanding(_ task: Task) -> Bool {
    !isBlank(task) && !hasTag(task.tags, "done") && !hasTag(task.tags, "dismissed")
}

public func isActivePage(_ page: Project) -> Bool {
    !hasTag(page.tags, "dismissed") && !outstandingTasks(of: page).isEmpty
}

func mapNotebook(named name: String, id: UUID? = nil, in document: Document, _ body: (Project) -> Project) -> Document {
    let target: UUID? = {
        if let id, notebooks(in: document).contains(where: { $0.id == id }) { return id }
        return notebooks(in: document).first { $0.name == name }?.id
    }()
    guard let target else { return document }
    var didEdit = false
    var copy = document
    copy.blocks = copy.blocks.map { block in
        guard !didEdit, case .project(let notebook) = block, notebook.id == target else { return block }
        didEdit = true
        return .project(body(notebook))
    }
    return copy
}

func ensureOpenPage(_ notebook: Project) -> Project {
    if openPageChildIndex(in: notebook) != nil { return notebook }
    var notebook = notebook
    let page = Project(name: nextPageName(pages(of: notebook)), tags: [Tag(name: "open")])
    notebook.children.append(.project(page))
    return notebook
}

func addedTask(_ text: String, today: String) -> Task {
    Task(text: text, tags: [Tag(name: "added", value: today)])
}

public func capture(_ text: String, notebook name: String, today: String, in document: Document) -> Document {
    capture(text, notebook: name, notebookID: nil, today: today, in: document)
}

public func capture(
    _ text: String,
    notebook name: String,
    notebookID: UUID?,
    today: String,
    in document: Document
) -> Document {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return document }
    let task = addedTask(trimmed, today: today)
    return mapNotebook(named: name, id: notebookID, in: document) { notebook in
        var notebook = ensureOpenPage(notebook)
        guard let index = openPageChildIndex(in: notebook),
              case .project(var page) = notebook.children[index] else { return notebook }
        if directTasks(of: page).count >= openPageLimit {
            page.tags.removeAll { $0.name == "open" }
            notebook.children[index] = .project(page)
            let fresh = Project(
                name: nextPageName(pages(of: notebook)),
                tags: [Tag(name: "open")],
                children: [.task(task)]
            )
            notebook.children.append(.project(fresh))
        } else {
            page.children.append(.task(task))
            if directTasks(of: page).count >= openPageLimit {
                page.tags.removeAll { $0.name == "open" }
            }
            notebook.children[index] = .project(page)
        }
        return notebook
    }
}

public func startNewPage(notebook name: String, in document: Document) -> Document {
    startNewPage(notebook: name, notebookID: nil, in: document)
}

public func startNewPage(notebook name: String, notebookID: UUID?, in document: Document) -> Document {
    mapNotebook(named: name, id: notebookID, in: document) { notebook in
        var notebook = notebook
        if let index = openPageChildIndex(in: notebook),
           case .project(var page) = notebook.children[index] {
            page.tags.removeAll { $0.name == "open" }
            notebook.children[index] = .project(page)
        }
        let page = Project(name: nextPageName(pages(of: notebook)), tags: [Tag(name: "open")])
        notebook.children.append(.project(page))
        return notebook
    }
}

public func addNotebook(name: String, in document: Document) -> Document {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let requested = trimmed.isEmpty ? "Notebook" : trimmed
    let notebookName = unusedNotebookName(requested, existing: notebooks(in: document).map(\.name))
    var copy = document
    let page = Project(name: "Page 1", tags: [Tag(name: "open")])
    copy.blocks.append(.project(Project(name: notebookName, children: [.project(page)])))
    return copy
}

func settingTag(_ tags: [Tag], name: String, value: String) -> [Tag] {
    var tags = tags.filter { $0.name != name }
    tags.append(Tag(name: name, value: value))
    return tags
}

func updateTask(id: UUID, in blocks: [Block], _ body: (inout Task) -> Void) -> [Block] {
    blocks.map { block in
        switch block {
        case .task(var task):
            task.children = updateTask(id: id, in: task.children, body)
            if task.id == id { body(&task) }
            return .task(task)
        case .project(var project):
            project.children = updateTask(id: id, in: project.children, body)
            return .project(project)
        default:
            return block
        }
    }
}

public func task(id: UUID, in document: Document) -> Task? {
    func walk(_ blocks: [Block]) -> Task? {
        for block in blocks {
            switch block {
            case .task(let task):
                if task.id == id { return task }
                if let found = walk(task.children) { return found }
            case .project(let project):
                if let found = walk(project.children) { return found }
            default:
                break
            }
        }
        return nil
    }
    return walk(document.blocks)
}

public func markDone(taskID: UUID, today: String, in document: Document) -> Document {
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.tags = settingTag(task.tags, name: "done", value: today)
    }
    return copy
}

public func clearDone(taskID: UUID, in document: Document) -> Document {
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.tags.removeAll { $0.name == "done" }
    }
    return copy
}

public func reenter(_ text: String, notebook name: String, today: String, in document: Document) -> Document {
    capture(text, notebook: name, today: today, in: document)
}

func closingFullOpenPages(_ document: Document) -> Document {
    var copy = document
    copy.blocks = copy.blocks.map { block in
        guard case .project(var notebook) = block else { return block }
        for index in notebook.children.indices {
            guard case .project(var page) = notebook.children[index], hasTag(page.tags, "open") else { continue }
            if directTasks(of: page).count >= openPageLimit {
                page.tags.removeAll { $0.name == "open" }
                notebook.children[index] = .project(page)
            }
        }
        return .project(notebook)
    }
    return copy
}

public func appendEmptyTask(on pageID: UUID, today: String, in document: Document) -> (document: Document, taskID: UUID?) {
    guard let location = pageLocation(pageID, in: document) else { return (document, nil) }
    let tasks = directTasks(of: location.page)
    if let last = tasks.last, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return (document, last.id)
    }
    let newID = UUID()
    let task = Task(id: newID, text: "", tags: [Tag(name: "added", value: today)])
    if tasks.count >= openPageLimit {
        return (placeOnOpenPage(task, notebook: location.notebook, in: document), newID)
    }
    let updated = mapNotebook(named: location.notebook.name, id: location.notebook.id, in: document) { notebook in
        var notebook = notebook
        for index in notebook.children.indices {
            guard case .project(var page) = notebook.children[index], page.id == pageID else { continue }
            page.children.append(.task(task))
            notebook.children[index] = .project(page)
            break
        }
        return notebook
    }
    return (closingFullOpenPages(updated), newID)
}

public func insertSibling(after taskID: UUID, today: String, in document: Document) -> (document: Document, taskID: UUID?) {
    let newID = UUID()
    let sibling = Task(id: newID, text: "", tags: [Tag(name: "added", value: today)])
    if let location = directPage(of: taskID, in: document),
       directTasks(of: location.page).count >= openPageLimit {
        let updated = placeOnOpenPage(sibling, notebook: location.notebook, in: document)
        return (updated, newID)
    }
    var inserted = false
    func walk(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        for block in blocks {
            switch block {
            case .task(var task):
                task.children = walk(task.children)
                result.append(.task(task))
                if task.id == taskID {
                    result.append(.task(sibling))
                    inserted = true
                }
            case .project(var project):
                project.children = walk(project.children)
                result.append(.project(project))
            default:
                result.append(block)
            }
        }
        return result
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    copy = closingFullOpenPages(copy)
    return (copy, inserted ? newID : nil)
}

private func pageLocation(_ pageID: UUID, in document: Document) -> (notebook: Project, page: Project)? {
    for notebook in notebooks(in: document) {
        if let page = pages(of: notebook).first(where: { $0.id == pageID }) {
            return (notebook, page)
        }
    }
    return nil
}

private func directPage(of taskID: UUID, in document: Document) -> (notebook: Project, page: Project)? {
    for notebook in notebooks(in: document) {
        for page in pages(of: notebook) where directTasks(of: page).contains(where: { $0.id == taskID }) {
            return (notebook, page)
        }
    }
    return nil
}

private func placeOnOpenPage(_ task: Task, notebook: Project, in document: Document) -> Document {
    mapNotebook(named: notebook.name, id: notebook.id, in: document) { notebook in
        var notebook = ensureOpenPage(notebook)
        guard let index = openPageChildIndex(in: notebook),
              case .project(var page) = notebook.children[index] else { return notebook }
        if directTasks(of: page).count >= openPageLimit {
            page.tags.removeAll { $0.name == "open" }
            notebook.children[index] = .project(page)
            let fresh = Project(
                name: nextPageName(pages(of: notebook)),
                tags: [Tag(name: "open")],
                children: [.task(task)]
            )
            notebook.children.append(.project(fresh))
        } else {
            page.children.append(.task(task))
            if directTasks(of: page).count >= openPageLimit {
                page.tags.removeAll { $0.name == "open" }
            }
            notebook.children[index] = .project(page)
        }
        return notebook
    }
}

public func paste(_ text: String, onto pageID: UUID, in document: Document) -> Document {
    let pasted = pastedBlocks(text)
    guard !pasted.isEmpty, let location = pageLocation(pageID, in: document) else { return document }
    return mapNotebook(named: location.notebook.name, id: location.notebook.id, in: document) { notebook in
        var notebook = notebook
        for index in notebook.children.indices {
            guard case .project(var page) = notebook.children[index], page.id == pageID else { continue }
            page.children.append(contentsOf: pasted)
            notebook.children[index] = .project(page)
            break
        }
        return flowPageOverflow(notebook, startingAt: pageID)
    }
}

public func copiedText(taskIDs: Set<UUID>, in document: Document) -> String {
    var rows: [String] = []
    func walk(_ blocks: [Block]) {
        for block in blocks {
            switch block {
            case .task(let task):
                if taskIDs.contains(task.id) {
                    rows.append("- " + taskLine(task))
                    rows.append(contentsOf: serializeBlocks(task.children, indent: 1))
                } else {
                    walk(task.children)
                }
            case .project(let project):
                walk(project.children)
            default:
                break
            }
        }
    }
    walk(document.blocks)
    if rows.isEmpty { return "" }
    return rows.joined(separator: "\n") + "\n"
}

public func paste(_ text: String, after taskID: UUID, in document: Document) -> Document {
    let pasted = pastedBlocks(text)
    guard !pasted.isEmpty else { return document }
    let targetPage = directPage(of: taskID, in: document)
    func walk(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        for block in blocks {
            switch block {
            case .task(var task):
                task.children = walk(task.children)
                if task.id == taskID, task.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append(contentsOf: pasted)
                } else {
                    result.append(.task(task))
                    if task.id == taskID { result.append(contentsOf: pasted) }
                }
            case .project(var project):
                project.children = walk(project.children)
                result.append(.project(project))
            default:
                result.append(block)
            }
        }
        return result
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    if let targetPage {
        copy = mapNotebook(named: targetPage.notebook.name, id: targetPage.notebook.id, in: copy) { notebook in
            flowPageOverflow(notebook, startingAt: targetPage.page.id)
        }
    }
    return copy
}

/// Moves direct tasks past the page limit onto the following pages.
/// Overflow continues onto the next page, and a new page is added when there is none.
func flowPageOverflow(_ notebook: Project, startingAt pageID: UUID) -> Project {
    var notebook = notebook
    guard var index = notebook.children.firstIndex(where: { block in
        if case .project(let page) = block { return page.id == pageID }
        return false
    }) else { return notebook }

    var moved = false
    while index < notebook.children.count {
        guard case .project(var page) = notebook.children[index] else {
            index += 1
            continue
        }
        guard let split = overflowSplitIndex(page.children) else { break }
        let overflow = Array(page.children[split...])
        page.children = Array(page.children[..<split])
        page.tags.removeAll { $0.name == "open" }
        notebook.children[index] = .project(page)
        moved = true

        let nextIndex = notebook.children[(index + 1)...].firstIndex { block in
            if case .project = block { return true }
            return false
        }
        if let nextIndex, case .project(var next) = notebook.children[nextIndex] {
            next.children.insert(contentsOf: overflow, at: 0)
            notebook.children[nextIndex] = .project(next)
            index = nextIndex
        } else {
            let fresh = Project(
                name: nextPageName(pages(of: notebook)),
                tags: [Tag(name: "open")],
                children: overflow
            )
            notebook.children.insert(.project(fresh), at: index + 1)
            index += 1
        }
    }

    guard moved else { return notebook }
    for childIndex in notebook.children.indices {
        guard case .project(var page) = notebook.children[childIndex] else { continue }
        if directTasks(of: page).count >= openPageLimit {
            page.tags.removeAll { $0.name == "open" }
            notebook.children[childIndex] = .project(page)
        }
    }
    let openIndexes = notebook.children.indices.filter { childIndex in
        if case .project(let page) = notebook.children[childIndex] { return hasTag(page.tags, "open") }
        return false
    }
    if openIndexes.count > 1 {
        for childIndex in openIndexes.dropLast() {
            if case .project(var page) = notebook.children[childIndex] {
                page.tags.removeAll { $0.name == "open" }
                notebook.children[childIndex] = .project(page)
            }
        }
    } else if openIndexes.isEmpty,
              let lastIndex = notebook.children.lastIndex(where: { if case .project = $0 { return true }; return false }),
              case .project(var last) = notebook.children[lastIndex],
              directTasks(of: last).count < openPageLimit {
        last.tags.append(Tag(name: "open"))
        notebook.children[lastIndex] = .project(last)
    }
    return notebook
}

private func overflowSplitIndex(_ children: [Block]) -> Int? {
    var tasks = 0
    var split: Int?
    for (index, child) in children.enumerated() {
        guard case .task = child else { continue }
        tasks += 1
        if tasks == openPageLimit {
            split = index + 1
        } else if tasks > openPageLimit, let start = split {
            var end = start
            while end < index {
                switch children[end] {
                case .note, .blank:
                    end += 1
                default:
                    return end
                }
            }
            return end
        }
    }
    return nil
}

func pastedBlocks(_ text: String) -> [Block] {
    let normalized = text
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
    let lines = normalized
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
    if lines.allSatisfy(isPlainListLine) {
        return lines.compactMap { line in
            let content = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { return nil }
            let (body, tags) = splitTags(from: content)
            return .task(Task(text: body, tags: tags))
        }
    }
    if let document = parseTaskPaper(normalized).document {
        return document.blocks
    }
    return lines.map { line in
        let content = String(line.drop(while: { $0 == " " || $0 == "\t" }))
        if content.isEmpty { return Block.blank(UUID()) }
        return block(from: content)
    }
}

private func isPlainListLine(_ line: String) -> Bool {
    if line.hasPrefix("\t") || line.hasPrefix(" ") { return false }
    let content = line.trimmingCharacters(in: .whitespaces)
    if content.isEmpty { return true }
    if content == "-" || content.hasPrefix("- ") { return false }
    if content.hasSuffix(":") { return false }
    return true
}

public func deleteBlock(id: UUID, in document: Document) -> Document {
    func walk(_ blocks: [Block]) -> [Block] {
        blocks.compactMap { block in
            if block.id == id { return nil }
            switch block {
            case .task(var task):
                task.children = walk(task.children)
                return .task(task)
            case .project(var project):
                project.children = walk(project.children)
                return .project(project)
            default:
                return block
            }
        }
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

public struct NoteParent: Equatable {
    public var id: UUID
    public var depth: Int

    public init(id: UUID, depth: Int) {
        self.id = id
        self.depth = depth
    }
}

public func noteParent(forTask taskID: UUID, in document: Document) -> NoteParent? {
    for notebook in notebooks(in: document) {
        for page in pages(of: notebook) {
            let tasks = directTasks(of: page)
            if let index = tasks.firstIndex(where: { $0.id == taskID }) {
                if index > 0 {
                    return NoteParent(id: tasks[index - 1].id, depth: 3)
                }
                return NoteParent(id: page.id, depth: 2)
            }
        }
    }
    return nil
}

public func addNote(_ text: String, to taskID: UUID, in document: Document) -> Document {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return document }
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.children.append(.note(Note(text: trimmed)))
    }
    return copy
}

public struct NoteConversion: Equatable {
    public var document: Document
    public var noteID: UUID?
    public var parentID: UUID?

    public init(document: Document, noteID: UUID? = nil, parentID: UUID? = nil) {
        self.document = document
        self.noteID = noteID
        self.parentID = parentID
    }
}

public struct TaskConversion: Equatable {
    public var document: Document
    public var taskID: UUID?

    public init(document: Document, taskID: UUID? = nil) {
        self.document = document
        self.taskID = taskID
    }
}

public func convertTaskToNote(_ taskID: UUID, in document: Document) -> NoteConversion {
    var converted: NoteConversion?
    func walk(_ blocks: [Block], parentID: UUID?) -> [Block] {
        var result: [Block] = []
        var previousTaskID: UUID?
        for block in blocks {
            switch block {
            case .task(var task) where task.id == taskID:
                let parent = previousTaskID ?? parentID
                let note = Note(id: task.id, text: task.text, tags: task.tags.filter { $0.name != "added" && $0.name != "done" && $0.name != "dismissed" })
                if let previousTaskID,
                   let index = result.lastIndex(where: { block in
                       if case .task(let candidate) = block { return candidate.id == previousTaskID }
                       return false
                   }),
                   case .task(var previous) = result[index] {
                    previous.children.append(.note(note))
                    previous.children.append(contentsOf: task.children)
                    result[index] = .task(previous)
                } else {
                    result.append(.note(note))
                    result.append(contentsOf: task.children)
                }
                converted = NoteConversion(document: document, noteID: note.id, parentID: parent)
            case .task(var task):
                task.children = walk(task.children, parentID: task.id)
                result.append(.task(task))
                previousTaskID = task.id
            case .project(var project):
                project.children = walk(project.children, parentID: project.id)
                result.append(.project(project))
            default:
                result.append(block)
            }
        }
        return result
    }
    var copy = document
    copy.blocks = walk(copy.blocks, parentID: nil)
    guard var converted else { return NoteConversion(document: document) }
    converted.document = copy
    return converted
}

public func convertNoteToTask(_ noteID: UUID, today: String, in document: Document) -> TaskConversion {
    func task(from note: Note) -> Task {
        var tags = note.tags
        if !hasTag(tags, "added") {
            tags.append(Tag(name: "added", value: today))
        }
        return Task(id: note.id, text: note.text, tags: tags)
    }

    func walk(_ blocks: [Block]) -> (blocks: [Block], promoted: Task?) {
        var result: [Block] = []
        var promoted: Task?
        for block in blocks {
            switch block {
            case .note(let note) where note.id == noteID:
                let created = task(from: note)
                promoted = created
                result.append(.task(created))
            case .task(var task):
                let nested = walk(task.children)
                task.children = nested.blocks.filter { child in
                    if case .task(let childTask) = child, childTask.id == noteID { return false }
                    return true
                }
                result.append(.task(task))
                if let nestedTask = nested.promoted {
                    result.append(.task(nestedTask))
                    promoted = nestedTask
                }
            case .project(var project):
                let nested = walk(project.children)
                project.children = nested.blocks
                result.append(.project(project))
                if nested.promoted != nil {
                    promoted = nested.promoted
                }
            default:
                result.append(block)
            }
        }
        return (result, promoted)
    }

    var copy = document
    let walked = walk(copy.blocks)
    copy.blocks = walked.blocks
    return TaskConversion(document: copy, taskID: walked.promoted?.id)
}

public func appendNote(_ note: Note, to parentID: UUID, in document: Document) -> Document {
    func walk(_ blocks: [Block]) -> [Block] {
        blocks.map { block in
            switch block {
            case .task(var task):
                if task.id == parentID {
                    task.children.append(.note(note))
                    return .task(task)
                }
                task.children = walk(task.children)
                return .task(task)
            case .project(var project):
                if project.id == parentID {
                    project.children.append(.note(note))
                    return .project(project)
                }
                project.children = walk(project.children)
                return .project(project)
            default:
                return block
            }
        }
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

public func replaceNoteText(_ text: String, noteID: UUID, in document: Document) -> Document {
    func walk(_ blocks: [Block]) -> [Block] {
        blocks.map { block in
            switch block {
            case .note(var note):
                if note.id == noteID { note.text = text }
                return .note(note)
            case .task(var task):
                task.children = walk(task.children)
                return .task(task)
            case .project(var project):
                project.children = walk(project.children)
                return .project(project)
            default:
                return block
            }
        }
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

public func replaceTaskText(_ text: String, taskID: UUID, in document: Document) -> Document {
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return removeTaskKeepingChildren(taskID, in: document)
    }
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.text = text
    }
    return copy
}

public func removeEmptyTasks(in document: Document) -> Document {
    func walk(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        for block in blocks {
            switch block {
            case .task(var task):
                task.children = walk(task.children)
                if isBlank(task) {
                    result.append(contentsOf: task.children)
                } else {
                    result.append(.task(task))
                }
            case .project(var project):
                project.children = walk(project.children)
                result.append(.project(project))
            case .note, .blank:
                result.append(block)
            }
        }
        return result
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

private func removeTaskKeepingChildren(_ taskID: UUID, in document: Document) -> Document {
    func walk(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        for block in blocks {
            switch block {
            case .task(var task):
                if task.id == taskID {
                    result.append(contentsOf: walk(task.children))
                } else {
                    task.children = walk(task.children)
                    result.append(.task(task))
                }
            case .project(var project):
                project.children = walk(project.children)
                result.append(.project(project))
            case .note, .blank:
                result.append(block)
            }
        }
        return result
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

public func replaceProjectName(_ name: String, id: UUID, in document: Document) -> Document {
    let topLevel = notebooks(in: document).contains { $0.id == id }
    let resolved: String
    if topLevel {
        let others = notebooks(in: document).filter { $0.id != id }.map(\.name)
        resolved = unusedNotebookName(name, existing: others)
    } else {
        resolved = name
    }
    func walk(_ blocks: [Block]) -> [Block] {
        blocks.map { block in
            switch block {
            case .project(var project):
                project.children = walk(project.children)
                if project.id == id { project.name = resolved }
                return .project(project)
            case .task(var task):
                task.children = walk(task.children)
                return .task(task)
            default:
                return block
            }
        }
    }
    var copy = document
    copy.blocks = walk(copy.blocks)
    return copy
}

public func visibleIDs(in document: Document, matching query: String) -> Set<UUID>? {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if needle.isEmpty { return nil }
    var ids = Set<UUID>()
    func walk(_ blocks: [Block], ancestors: [UUID]) {
        for block in blocks {
            switch block {
            case .blank:
                break
            case .project(let project):
                let hay = (project.name + " " + project.tags.map(serializeTag).joined(separator: " ")).lowercased()
                if hay.contains(needle) { ids.formUnion(ancestors + [project.id]) }
                walk(project.children, ancestors: ancestors + [project.id])
            case .task(let task):
                let hay = (task.text + " " + task.tags.map(serializeTag).joined(separator: " ")).lowercased()
                if hay.contains(needle) { ids.formUnion(ancestors + [task.id]) }
                walk(task.children, ancestors: ancestors + [task.id])
            case .note(let note):
                let hay = (note.text + " " + note.tags.map(serializeTag).joined(separator: " ")).lowercased()
                if hay.contains(needle) { ids.formUnion(ancestors + [note.id]) }
            }
        }
    }
    walk(document.blocks, ancestors: [])
    return ids
}
