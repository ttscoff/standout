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

public func isOutstanding(_ task: Task) -> Bool {
    !hasTag(task.tags, "done") && !hasTag(task.tags, "dismissed")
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

public func insertSibling(after taskID: UUID, today: String, in document: Document) -> (document: Document, taskID: UUID?) {
    let newID = UUID()
    let sibling = Task(id: newID, text: "", tags: [Tag(name: "added", value: today)])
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

public func paste(_ text: String, after taskID: UUID, in document: Document) -> Document {
    let pasted = pastedBlocks(text)
    guard !pasted.isEmpty else { return document }
    func walk(_ blocks: [Block]) -> [Block] {
        var result: [Block] = []
        for block in blocks {
            switch block {
            case .task(var task):
                task.children = walk(task.children)
                result.append(.task(task))
                if task.id == taskID { result.append(contentsOf: pasted) }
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
    return copy
}

func pastedBlocks(_ text: String) -> [Block] {
    text.replacingOccurrences(of: "\r\n", with: "\n")
        .split(separator: "\n", omittingEmptySubsequences: false)
        .map(String.init)
        .map { line in
            let content = String(line.drop(while: { $0 == " " || $0 == "\t" }))
            if content.isEmpty { return Block.blank(UUID()) }
            return block(from: content)
        }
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

public func addNote(_ text: String, to taskID: UUID, in document: Document) -> Document {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return document }
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.children.append(.note(Note(text: trimmed)))
    }
    return copy
}

public func replaceTaskText(_ text: String, taskID: UUID, in document: Document) -> Document {
    var copy = document
    copy.blocks = updateTask(id: taskID, in: copy.blocks) { task in
        task.text = text
    }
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
