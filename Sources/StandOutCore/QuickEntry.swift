import Foundation

public func quickEntry(
    _ text: String,
    notebook name: String,
    notebookID: UUID?,
    in document: Document
) -> Document {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return document }
    let blocks = pastedBlocks(text).filter { block in
        if case .blank = block { return false }
        if case .task(let task) = block { return !isBlank(task) }
        return true
    }
    guard !blocks.isEmpty else { return document }
    return mapNotebook(named: name, id: notebookID, in: document) { notebook in
        var notebook = ensureOpenPage(notebook)
        guard let index = openPageChildIndex(in: notebook),
              case .project(var page) = notebook.children[index] else { return notebook }
        let pageID = page.id
        page.children.append(contentsOf: blocks)
        notebook.children[index] = .project(page)
        return flowPageOverflow(notebook, startingAt: pageID)
    }
}
