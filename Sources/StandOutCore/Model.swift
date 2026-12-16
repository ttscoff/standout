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

func mapNotebook(named name: String, in document: Document, _ body: (Project) -> Project) -> Document {
    var didEdit = false
    var copy = document
    copy.blocks = copy.blocks.map { block in
        guard !didEdit, case .project(let notebook) = block, notebook.name == name else { return block }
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
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return document }
    let task = addedTask(trimmed, today: today)
    return mapNotebook(named: name, in: document) { notebook in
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
    mapNotebook(named: name, in: document) { notebook in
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
    let notebookName = trimmed.isEmpty ? "Notebook" : trimmed
    var copy = document
    let page = Project(name: "Page 1", tags: [Tag(name: "open")])
    copy.blocks.append(.project(Project(name: notebookName, children: [.project(page)])))
    return copy
}
