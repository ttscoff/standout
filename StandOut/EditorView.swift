import AppKit
import SwiftUI
import StandOutCore

struct EditorView: View {
    let document: StandOutDocument
    @ObservedObject private var state: EditorState
    @State private var focusedID: UUID?
    @State private var turns: [UUID: Int] = [:]
    @State private var turnForward: [UUID: Bool] = [:]
    @FocusState private var noteID: UUID?

    init(document: StandOutDocument) {
        self.document = document
        _state = ObservedObject(wrappedValue: document.state)
    }

    var body: some View {
        VStack(spacing: 0) {
            if state.showConflict {
                conflictBanner
            }
            if state.file.document == nil {
                Text("This file isn't TaskPaper, so StandOut won't change it.")
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if state.showingReview, state.review != nil {
                ReviewView(document: document)
            } else {
                outline
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var conflictBanner: some View {
        HStack(spacing: 12) {
            Text("This file changed on disk.")
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Save", action: document.saveOverDisk)
            Button("Revert", action: document.revertFromDisk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
    }

    private var searching: Bool {
        !state.search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var outline: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    if let model = state.file.document {
                        let items = outlineItems(in: model, search: state.search)
                        ForEach(notebookGroups(items)) { group in
                            notebookCard(group, model: model)
                        }
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollContentBackground(.hidden)
            Rectangle()
                .fill(Color.black.opacity(0.06))
                .frame(height: 1)
            TextField(text: $state.capture, prompt: Text("Add to the list…")) {
                Text("Add to the list…")
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .onSubmit(submitCapture)
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .searchable(text: $state.search, prompt: "Search")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("New Page", action: newPage)
                Button("New Notebook", action: newNotebook)
            }
        }
    }

    private func select(_ item: OutlineItem) {
        if state.caretID != item.id {
            state.caretID = item.id
        }
        if state.caretNotebook != item.notebookName {
            state.caretNotebook = item.notebookName
        }
        if state.caretNotebookID != item.notebookID {
            state.caretNotebookID = item.notebookID
        }
        if item.role == .note {
            if focusedID != nil { focusedID = nil }
            if noteID != item.id { noteID = item.id }
        } else {
            if noteID != nil { noteID = nil }
            if focusedID != item.id { focusedID = item.id }
        }
    }

    private func commit(_ title: String, item: OutlineItem) {
        guard let model = state.file.document else { return }
        switch item.role {
        case .task:
            guard let existing = StandOutCore.task(id: item.id, in: model) else { return }
            guard existing.text != title else { return }
            document.editDocument { doc in
                doc = replaceTaskText(title, taskID: item.id, in: doc)
            }
        case .notebook, .page, .project:
            guard let current = projectName(id: item.id, in: model) else { return }
            guard current != title else { return }
            let previousName = item.notebookName
            document.editDocument { doc in
                doc = replaceProjectName(title, id: item.id, in: doc)
            }
            if item.role == .notebook,
               state.caretNotebookID == item.id || (state.caretNotebookID == nil && state.caretNotebook == previousName) {
                let resolved = state.file.document.flatMap { notebooks(in: $0).first { $0.id == item.id }?.name }
                if let resolved {
                    state.caretNotebook = resolved
                }
                state.caretNotebookID = item.id
            }
        case .note:
            break
        }
    }

    private func submitTask(_ id: UUID) {
        var newID: UUID?
        document.editDocument { doc in
            let inserted = insertSibling(after: id, today: todayStamp(), in: doc)
            doc = inserted.document
            newID = inserted.taskID
        }
        guard let newID else { return }
        state.caretID = newID
        focusedID = newID
        noteID = nil
    }

    private func pasteAfter(_ id: UUID, text: String) {
        document.editDocument { doc in
            doc = paste(text, after: id, in: doc)
        }
    }

    private func resignFocus(_ id: UUID) {
        if focusedID == id { focusedID = nil }
    }

    private func delete(_ id: UUID) {
        document.editDocument { doc in
            doc = deleteBlock(id: id, in: doc)
        }
        if state.caretID == id { state.caretID = nil }
        if focusedID == id { focusedID = nil }
        if noteID == id { noteID = nil }
    }

    private func reenter(_ item: OutlineItem) {
        state.capture = item.title
    }

    private func submitCapture() {
        guard let model = state.file.document else { return }
        guard let target = addressedNotebook(caretName: state.caretNotebook, caretID: state.caretNotebookID, in: model) else { return }
        let before = target.id.flatMap { storedOrOpenPage(notebookID: $0, tabs: pageTabs(for: $0, in: model)) }
        let typed = state.capture
        let updated = capture(typed, notebook: target.name, notebookID: target.id, today: todayStamp(), in: model)
        if updated != model {
            document.editDocument { doc in
                doc = updated
            }
            showOpenPage(notebookID: target.id, name: target.name, from: before)
        }
        state.capture = ""
    }

    private func newPage() {
        guard let model = state.file.document else { return }
        guard let target = addressedNotebook(caretName: state.caretNotebook, caretID: state.caretNotebookID, in: model) else { return }
        let before = target.id.flatMap { storedOrOpenPage(notebookID: $0, tabs: pageTabs(for: $0, in: model)) }
        document.editDocument { doc in
            doc = startNewPage(notebook: target.name, notebookID: target.id, in: doc)
        }
        showOpenPage(notebookID: target.id, name: target.name, from: before)
    }

    private func newNotebook() {
        document.editDocument { doc in
            doc = addNotebook(name: "Notebook", in: doc)
        }
    }

    private func reviewNotebook(_ item: OutlineItem) {
        select(item)
        document.beginReview(notebookID: item.id)
    }

    private func outlineRow(_ item: OutlineItem, contentDepth: Int = 1) -> OutlineRowView {
        OutlineRowView(
            item: item,
            selected: state.caretID == item.id
                || (item.role == .notebook && item.id == state.caretNotebookID),
            contentDepth: contentDepth,
            focused: focusedID == item.id,
            noteFocus: $noteID,
            onSelect: { select(item) },
            onCommit: { commit($0, item: item) },
            onSubmit: { submitTask(item.id) },
            onPaste: { pasteAfter(item.id, text: $0) },
            onDelete: { delete(item.id) },
            onResign: { resignFocus(item.id) },
            onReenter: { reenter(item) }
        )
    }

    private func notebookCard(_ group: NotebookGroup, model: StandOutCore.Document) -> some View {
        let tabs = pageTabs(for: group.notebook.id, in: model)
        let sheets = paperPages(group.rows)
        let current = displayPage(notebookID: group.notebook.id, tabs: tabs, sheets: sheets)
        let rows = pageRows(current: current, sheets: sheets, loose: group.rows, hasPages: !tabs.isEmpty)
        return NotebookPaper(selected: group.notebook.id == state.caretNotebookID) {
            VStack(spacing: 0) {
                notebookHeader(group.notebook, tabs: tabs, sheets: sheets, current: current)
                VStack(spacing: 0) {
                    ForEach(rows) { item in
                        outlineRow(item, contentDepth: 2)
                    }
                }
                .frame(minHeight: Paper.line * 8, alignment: .top)
            }
            .background(PageCurl(turn: turns[group.notebook.id] ?? 0, forward: turnForward[group.notebook.id] ?? true))
            .background(PageSwipe { delta in
                self.turn(group.notebook, tabs: tabs, sheets: sheets, by: delta)
            })
        }
    }

    private func pageRows(current: UUID?, sheets: [PaperPage], loose: [OutlineItem], hasPages: Bool) -> [OutlineItem] {
        if let current, let sheet = sheets.first(where: { $0.id == current }) {
            return sheet.rows
        }
        if !hasPages {
            return loose.filter { $0.role != .page }
        }
        return []
    }

    private func notebookHeader(_ item: OutlineItem, tabs: [PageTab], sheets: [PaperPage], current: UUID?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            OutlineTextField(
                text: item.title,
                emphasized: true,
                strikethrough: false,
                dimmed: false,
                focused: focusedID == item.id,
                onFocus: { select(item) },
                onCommit: { commit($0, item: item) },
                onSubmit: nil,
                onMultilinePaste: nil,
                onDelete: nil,
                onResign: { resignFocus(item.id) }
            )
            .frame(minWidth: 72)
            if !tabs.isEmpty {
                HStack(spacing: 2) {
                    ForEach(tabs) { tab in
                        PageNumberButton(
                            tab: tab,
                            current: tab.id == current,
                            dimmed: searching && !sheets.contains { $0.id == tab.id }
                        ) {
                            go(to: tab.id, notebook: item, tabs: tabs, from: current)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }
            Button("Review") {
                reviewNotebook(item)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(height: Paper.line)
            .fixedSize()
            .layoutPriority(1)
            .accessibilityLabel("Review \(item.title)")
        }
        .padding(.leading, 40)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((state.caretID == item.id || item.id == state.caretNotebookID) ? Paper.rule.opacity(0.18) : Color.clear)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { select(item) }
        }
    }

    private func storedOrOpenPage(notebookID: UUID, tabs: [PageTab]) -> UUID? {
        if let saved = state.shownPage[notebookID], tabs.contains(where: { $0.id == saved }) {
            return saved
        }
        return tabs.first(where: \.isOpen)?.id ?? tabs.first?.id
    }

    private func displayPage(notebookID: UUID, tabs: [PageTab], sheets: [PaperPage]) -> UUID? {
        let chosen = storedOrOpenPage(notebookID: notebookID, tabs: tabs)
        guard searching, !sheets.isEmpty else { return chosen }
        if let chosen, sheets.contains(where: { $0.id == chosen }) { return chosen }
        return sheets.first?.id ?? chosen
    }

    private func go(to pageID: UUID, notebook: OutlineItem, tabs: [PageTab], from currentID: UUID?) {
        guard pageID != currentID else { return }
        let oldIndex = tabs.firstIndex(where: { $0.id == currentID }) ?? 0
        let newIndex = tabs.firstIndex(where: { $0.id == pageID }) ?? oldIndex
        commitTurn(
            notebookID: notebook.id,
            notebookName: notebook.notebookName,
            from: currentID,
            to: pageID,
            forward: newIndex >= oldIndex
        )
    }

    private func turn(_ notebook: OutlineItem, tabs: [PageTab], sheets: [PaperPage], by delta: Int) {
        guard delta != 0, !tabs.isEmpty else { return }
        let current = displayPage(notebookID: notebook.id, tabs: tabs, sheets: sheets)
        guard let current, let index = tabs.firstIndex(where: { $0.id == current }) else { return }
        let next = index + delta
        guard tabs.indices.contains(next) else { return }
        commitTurn(
            notebookID: notebook.id,
            notebookName: notebook.notebookName,
            from: current,
            to: tabs[next].id,
            forward: delta > 0
        )
    }

    private func showOpenPage(notebookID: UUID?, name: String?, from previous: UUID?) {
        guard let model = state.file.document else { return }
        let notebook = notebooks(in: model).first { candidate in
            if let notebookID, candidate.id == notebookID { return true }
            if let name, candidate.name == name { return true }
            return false
        }
        guard let notebook,
              let open = pages(of: notebook).first(where: { hasTag($0.tags, "open") }) else { return }
        let origin = previous ?? state.shownPage[notebook.id]
        commitTurn(
            notebookID: notebook.id,
            notebookName: notebook.name,
            from: origin,
            to: open.id,
            forward: true
        )
    }

    private func commitTurn(notebookID: UUID, notebookName: String?, from currentID: UUID?, to pageID: UUID, forward: Bool) {
        guard pageID != currentID else { return }
        var nextTurns = turns
        nextTurns[notebookID] = (nextTurns[notebookID] ?? 0) + 1
        turns = nextTurns
        var directions = turnForward
        directions[notebookID] = forward
        turnForward = directions
        var shown = state.shownPage
        shown[notebookID] = pageID
        state.shownPage = shown
        if state.caretNotebook != notebookName {
            state.caretNotebook = notebookName
        }
        if state.caretNotebookID != notebookID {
            state.caretNotebookID = notebookID
        }
        if state.caretID != notebookID {
            state.caretID = notebookID
        }
        if focusedID != nil { focusedID = nil }
        if noteID != nil { noteID = nil }
    }
}

private struct OutlineItem: Identifiable {
    enum Role {
        case notebook
        case page
        case project
        case task
        case note
    }

    let id: UUID
    let role: Role
    let depth: Int
    let notebookName: String?
    let notebookID: UUID?
    let title: String
    let extraTags: String
    let pageStatus: String
    let done: Bool
    let dismissedTask: Bool

    var editable: Bool { role != .note }
    var showsReenter: Bool { role == .task && dismissedTask }
}

private func outlineItems(in model: StandOutCore.Document, search: String) -> [OutlineItem] {
    let visible = visibleIDs(in: model, matching: search)
    var items: [OutlineItem] = []

    func shown(_ id: UUID) -> Bool {
        visible?.contains(id) ?? true
    }

    func walk(_ blocks: [Block], depth: Int, notebook: String?, notebookID: UUID?, parentIsNotebook: Bool) {
        for block in blocks {
            switch block {
            case .blank:
                continue
            case .project(let project):
                let isNotebook = depth == 0
                let isPage = parentIsNotebook
                let role: OutlineItem.Role = isNotebook ? .notebook : (isPage ? .page : .project)
                let notebookName = isNotebook ? project.name : notebook
                let containingID = isNotebook ? project.id : notebookID
                if shown(project.id) {
                    items.append(OutlineItem(
                        id: project.id,
                        role: role,
                        depth: depth,
                        notebookName: notebookName,
                        notebookID: containingID,
                        title: project.name,
                        extraTags: displayedTags(project.tags),
                        pageStatus: isPage ? pageStatus(project.tags) : "",
                        done: false,
                        dismissedTask: false
                    ))
                }
                walk(
                    project.children,
                    depth: depth + 1,
                    notebook: notebookName,
                    notebookID: containingID,
                    parentIsNotebook: isNotebook
                )
            case .task(let modelTask):
                if shown(modelTask.id) {
                    items.append(OutlineItem(
                        id: modelTask.id,
                        role: .task,
                        depth: depth,
                        notebookName: notebook,
                        notebookID: notebookID,
                        title: modelTask.text,
                        extraTags: displayedTags(modelTask.tags),
                        pageStatus: "",
                        done: hasTag(modelTask.tags, "done"),
                        dismissedTask: hasTag(modelTask.tags, "dismissed")
                    ))
                }
                walk(modelTask.children, depth: depth + 1, notebook: notebook, notebookID: notebookID, parentIsNotebook: false)
            case .note(let note):
                if shown(note.id) {
                    items.append(OutlineItem(
                        id: note.id,
                        role: .note,
                        depth: depth,
                        notebookName: notebook,
                        notebookID: notebookID,
                        title: note.text,
                        extraTags: displayedTags(note.tags),
                        pageStatus: "",
                        done: false,
                        dismissedTask: false
                    ))
                }
            }
        }
    }

    walk(model.blocks, depth: 0, notebook: nil, notebookID: nil, parentIsNotebook: false)
    return items
}

private let suppressedTagNames: Set<String> = ["done", "dismissed", "added", "open"]

private func displayedTags(_ tags: [Tag]) -> String {
    tags.filter { !suppressedTagNames.contains($0.name) }.map { tag in
        if let value = tag.value {
            "@\(tag.name)(\(value))"
        } else {
            "@\(tag.name)"
        }
    }.joined(separator: " ")
}

private func pageStatus(_ tags: [Tag]) -> String {
    var labels: [String] = []
    if hasTag(tags, "open") { labels.append("open") }
    if hasTag(tags, "dismissed") { labels.append("dismissed") }
    return labels.joined(separator: " ")
}

private func projectName(id: UUID, in model: StandOutCore.Document) -> String? {
    func walk(_ blocks: [Block]) -> String? {
        for block in blocks {
            switch block {
            case .project(let project):
                if project.id == id { return project.name }
                if let found = walk(project.children) { return found }
            case .task(let modelTask):
                if let found = walk(modelTask.children) { return found }
            default:
                break
            }
        }
        return nil
    }
    return walk(model.blocks)
}

private enum Paper {
    static let line: CGFloat = 28
    static let yellow = Color(red: 1.0, green: 0.953, blue: 0.64)
    static let rule = Color(red: 0.36, green: 0.60, blue: 0.86)
    static let ink = NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 1)
    static let fadedInk = NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 0.42)
    static let noteInk = NSColor(srgbRed: 0.28, green: 0.32, blue: 0.40, alpha: 1)

    static var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.lineBreakMode = .byWordWrapping
        return style
    }
}

private struct NotebookGroup: Identifiable {
    let notebook: OutlineItem
    let rows: [OutlineItem]
    var id: UUID { notebook.id }
}

private func notebookGroups(_ items: [OutlineItem]) -> [NotebookGroup] {
    var groups: [NotebookGroup] = []
    var notebook: OutlineItem?
    var rows: [OutlineItem] = []
    for item in items {
        if item.role == .notebook {
            if let notebook {
                groups.append(NotebookGroup(notebook: notebook, rows: rows))
            }
            notebook = item
            rows = []
        } else {
            rows.append(item)
        }
    }
    if let notebook {
        groups.append(NotebookGroup(notebook: notebook, rows: rows))
    }
    return groups
}

private struct PageNumberButton: View {
    let tab: PageTab
    let current: Bool
    let dimmed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(tab.number)")
                .font(.system(size: 13, weight: current ? .bold : .regular))
                .foregroundStyle(color)
                .frame(minWidth: 22, minHeight: Paper.line)
                .background(
                    current ? Paper.rule.opacity(0.22) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.35 : 1)
        .accessibilityLabel("Page \(tab.number)")
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private var color: Color {
        if tab.dismissed { return Color(nsColor: Paper.fadedInk) }
        if tab.isOpen { return Paper.rule }
        return Color(nsColor: Paper.ink)
    }
}

private struct PageTab: Identifiable, Equatable {
    let id: UUID
    let number: Int
    let isOpen: Bool
    let dismissed: Bool
}

private struct PaperPage: Identifiable {
    let id: UUID
    let rows: [OutlineItem]
}

private func pageTabs(for notebookID: UUID, in model: StandOutCore.Document) -> [PageTab] {
    guard let notebook = notebooks(in: model).first(where: { $0.id == notebookID }) else { return [] }
    return pages(of: notebook).enumerated().map { index, page in
        PageTab(
            id: page.id,
            number: pageNumber(page.name, fallback: index + 1),
            isOpen: hasTag(page.tags, "open"),
            dismissed: hasTag(page.tags, "dismissed")
        )
    }
}

private func pageNumber(_ name: String, fallback: Int) -> Int {
    guard name.hasPrefix("Page ") else { return fallback }
    return Int(name.dropFirst("Page ".count)) ?? fallback
}

private func paperPages(_ rows: [OutlineItem]) -> [PaperPage] {
    var pages: [PaperPage] = []
    var pageID: UUID?
    var body: [OutlineItem] = []
    var leading: [OutlineItem] = []
    func flush() {
        guard let pageID else { return }
        pages.append(PaperPage(id: pageID, rows: body))
        body = []
    }
    for item in rows {
        if item.role == .page {
            flush()
            pageID = item.id
            body = []
        } else if pageID == nil {
            leading.append(item)
        } else {
            body.append(item)
        }
    }
    flush()
    if !leading.isEmpty {
        if pages.isEmpty {
            let id = leading.first?.notebookID ?? UUID()
            return [PaperPage(id: id, rows: leading)]
        }
        pages[0] = PaperPage(id: pages[0].id, rows: leading + pages[0].rows)
    }
    return pages
}

private func ruledHeight(for text: String, width: CGFloat, font: NSFont) -> CGFloat {
    let sample = text.isEmpty ? " " : text
    let bounds = (sample as NSString).boundingRect(
        with: CGSize(width: max(width, 28), height: 10_000),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: [
            .font: font,
            .paragraphStyle: Paper.paragraph
        ]
    )
    let lines = max(1, Int((bounds.height / Paper.line).rounded(.up)))
    return CGFloat(lines) * Paper.line
}

private func ruledString(_ text: String, font: NSFont, color: NSColor, strikethrough: Bool) -> NSAttributedString {
    var attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: Paper.paragraph
    ]
    if strikethrough {
        attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    return NSAttributedString(string: text, attributes: attributes)
}

private struct RuledLines: View {
    var body: some View {
        Canvas { context, size in
            var y = Paper.line - 0.5
            while y < size.height {
                var path = Path()
                path.move(to: CGPoint(x: 28, y: y))
                path.addLine(to: CGPoint(x: size.width - 12, y: y))
                context.stroke(path, with: .color(Paper.rule), lineWidth: 1)
                y += Paper.line
            }
        }
        .allowsHitTesting(false)
    }
}

private struct SpiralRings: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 24
            var y = step + 4
            while y < size.height - 10 {
                let ring = CGRect(x: 1, y: y - 7, width: 24, height: 14)
                let loop = Path(ellipseIn: ring)
                context.stroke(loop, with: .color(Color(white: 0.78)), lineWidth: 3.5)
                context.stroke(loop, with: .color(Color(white: 0.42)), lineWidth: 1.4)
                let hole = CGRect(x: 16, y: y - 3.5, width: 7, height: 7)
                context.fill(Path(ellipseIn: hole), with: .color(Color(red: 0.55, green: 0.46, blue: 0.18).opacity(0.55)))
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}

private struct NotebookPaper<Content: View>: View {
    var selected: Bool
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .background {
                ZStack {
                    Paper.yellow
                    RuledLines()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .leading) {
                SpiralRings()
                    .frame(width: 36)
                    .offset(x: -14)
            }
            .shadow(color: .black.opacity(selected ? 0.18 : 0.12), radius: selected ? 16 : 10, y: 6)
            .padding(.leading, 18)
    }
}

private struct OutlineRowView: View {
    let item: OutlineItem
    let selected: Bool
    var contentDepth: Int = 1
    let focused: Bool
    var noteFocus: FocusState<UUID?>.Binding
    let onSelect: () -> Void
    let onCommit: (String) -> Void
    let onSubmit: () -> Void
    let onPaste: (String) -> Void
    let onDelete: () -> Void
    let onResign: () -> Void
    let onReenter: () -> Void

    var body: some View {
        let row = HStack(alignment: .top, spacing: 6) {
            if item.editable {
                OutlineTextField(
                    text: item.title,
                    emphasized: item.role == .notebook,
                    strikethrough: item.done,
                    dimmed: item.dismissedTask,
                    focused: focused,
                    onFocus: onSelect,
                    onCommit: onCommit,
                    onSubmit: item.role == .task ? onSubmit : nil,
                    onMultilinePaste: item.role == .task ? onPaste : nil,
                    onDelete: item.role == .task ? onDelete : nil,
                    onResign: onResign
                )
            } else {
                OutlineTextField(
                    text: item.title,
                    emphasized: false,
                    strikethrough: false,
                    dimmed: false,
                    focused: false,
                    allowsEditing: false,
                    onFocus: onSelect,
                    onCommit: { _ in },
                    onSubmit: nil,
                    onMultilinePaste: nil,
                    onDelete: nil,
                    onResign: {}
                )
            }
            if !item.pageStatus.isEmpty {
                Text(item.pageStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(Paper.rule)
                    .frame(height: Paper.line)
                    .fixedSize()
                    .onTapGesture(perform: onSelect)
            }
            if !item.extraTags.isEmpty {
                Text(item.extraTags)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: Paper.fadedInk))
                    .lineLimit(1)
                    .frame(height: Paper.line)
                    .onTapGesture(perform: onSelect)
            }
            if item.showsReenter {
                Button("Re-enter", action: onReenter)
                    .controlSize(.small)
                    .frame(height: Paper.line)
                    .layoutPriority(1)
            }
        }
        .padding(.leading, 40 + CGFloat(max(item.depth - contentDepth, 0)) * 16)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Paper.rule.opacity(0.18) : Color.clear)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)
        }

        if item.role == .note {
            row.focusable()
                .focused(noteFocus, equals: item.id)
                .focusEffectDisabled()
                .onDeleteCommand(perform: onDelete)
        } else if item.role == .task {
            row.onDeleteCommand(perform: onDelete)
        } else {
            row
        }
    }
}

private struct OutlineTextField: NSViewRepresentable {
    var text: String
    var emphasized: Bool
    var strikethrough: Bool
    var dimmed: Bool
    var focused: Bool
    var allowsEditing: Bool = true
    var onFocus: () -> Void
    var onCommit: (String) -> Void
    var onSubmit: (() -> Void)?
    var onMultilinePaste: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onResign: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusOnWindowField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.cell?.isScrollable = false
        field.cell?.wraps = true
        field.cell?.usesSingleLineMode = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.focusIfNeeded = { [weak coordinator = context.coordinator] in
            coordinator?.focusOnce()
        }
        field.onBecameFirstResponder = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onFocus()
        }
        context.coordinator.field = field
        context.coordinator.apply(self, to: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.field = field
        context.coordinator.apply(self, to: field)
        if focused {
            context.coordinator.focusOnce()
        } else {
            context.coordinator.appliedFocus = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let font = nsView.font ?? NSFont.systemFont(ofSize: 15, weight: emphasized ? .semibold : .regular)
        let width = max(proposal.width ?? 240, 28)
        let sample = nsView.stringValue.isEmpty ? text : nsView.stringValue
        let height = ruledHeight(for: sample.isEmpty ? " " : sample, width: width, font: font)
        return CGSize(width: width, height: height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OutlineTextField
        weak var field: NSTextField?
        var appliedFocus = false
        private var applying = false

        init(_ parent: OutlineTextField) {
            self.parent = parent
        }

        func focusOnce() {
            guard parent.focused, !appliedFocus else { return }
            guard let field, let window = field.window else { return }
            let editor = field.currentEditor()
            appliedFocus = true
            if window.firstResponder !== field, window.firstResponder !== editor {
                window.makeFirstResponder(field)
            }
        }

        func apply(_ parent: OutlineTextField, to field: NSTextField) {
            let font = NSFont.systemFont(ofSize: 15, weight: parent.emphasized ? .semibold : .regular)
            let color: NSColor = parent.allowsEditing
                ? (parent.dimmed ? Paper.fadedInk : Paper.ink)
                : Paper.noteInk
            field.font = font
            field.textColor = color
            field.isEditable = parent.allowsEditing
            field.isSelectable = parent.allowsEditing
            if field.bounds.width > 1 {
                field.preferredMaxLayoutWidth = field.bounds.width
            }
            guard field.currentEditor() == nil else {
                field.invalidateIntrinsicContentSize()
                return
            }
            let next = ruledString(parent.text, font: font, color: color, strikethrough: parent.strikethrough)
            guard field.attributedStringValue != next else { return }
            applying = true
            field.attributedStringValue = next
            applying = false
            field.invalidateIntrinsicContentSize()
        }

        nonisolated func controlTextDidBeginEditing(_ obj: Notification) {
            MainActor.assumeIsolated {
                self.parent.onFocus()
            }
        }

        nonisolated func controlTextDidChange(_ obj: Notification) {
            nonisolated(unsafe) let obj = obj
            MainActor.assumeIsolated {
                guard !self.applying, let field = obj.object as? NSTextField else { return }
                field.invalidateIntrinsicContentSize()
            }
        }

        nonisolated func controlTextDidEndEditing(_ obj: Notification) {
            nonisolated(unsafe) let obj = obj
            MainActor.assumeIsolated {
                if let field = obj.object as? NSTextField {
                    self.parent.onCommit(field.stringValue)
                }
                self.parent.onResign()
            }
        }

        nonisolated func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            return MainActor.assumeIsolated {
                if commandSelector == #selector(NSText.insertNewline(_:)) {
                    self.parent.onCommit(textView.string)
                    self.parent.onSubmit?()
                    return true
                }
                if commandSelector == #selector(NSText.deleteBackward(_:))
                    || commandSelector == #selector(NSText.deleteForward(_:))
                    || commandSelector == #selector(OutlineDeleteCommand.delete(_:)) {
                    guard let delete = self.parent.onDelete else { return false }
                    let range = textView.selectedRange
                    let length = (textView.string as NSString).length
                    guard range.location == 0, range.length == length else { return false }
                    delete()
                    return true
                }
                if commandSelector == #selector(NSText.paste(_:)) {
                    let pasted = NSPasteboard.general.string(forType: .string) ?? ""
                    guard pasted.contains(where: \.isNewline), let paste = self.parent.onMultilinePaste else {
                        return false
                    }
                    paste(pasted)
                    return true
                }
                return false
            }
        }
    }
}

@objc private protocol OutlineDeleteCommand {
    func delete(_ sender: Any?)
}

private final class FocusOnWindowField: NSTextField {
    var focusIfNeeded: (() -> Void)?
    var onBecameFirstResponder: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded?()
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        guard became else { return false }
        let field = self
        let select = onBecameFirstResponder
        DispatchQueue.main.async {
            select?()
            guard let editor = field.currentEditor() as? NSTextView else { return }
            editor.textContainer?.lineFragmentPadding = 0
            editor.textContainerInset = .zero
            editor.defaultParagraphStyle = Paper.paragraph
            var typing = editor.typingAttributes
            typing[.paragraphStyle] = Paper.paragraph
            editor.typingAttributes = typing
            let length = (editor.string as NSString).length
            guard length > 0, editor.selectedRange == NSRange(location: 0, length: length) else { return }
            editor.setSelectedRange(NSRange(location: length, length: 0))
        }
        return true
    }
}

private struct PageCurl: NSViewRepresentable {
    var turn: Int
    var forward: Bool

    func makeNSView(context: Context) -> CurlAnchor {
        let view = CurlAnchor()
        view.turn = turn
        return view
    }

    func updateNSView(_ view: CurlAnchor, context: Context) {
        view.note(turn: turn, forward: forward)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CurlAnchor, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

private final class CurlAnchor: NSView {
    var turn: Int?
    private var forward = true
    private var pending = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func note(turn: Int, forward: Bool) {
        let changed = self.turn != nil && self.turn != turn
        self.turn = turn
        self.forward = forward
        guard changed else { return }
        pending = true
        needsLayout = true
        layoutSubtreeIfNeeded()
        if pending { curl() }
    }

    override func layout() {
        super.layout()
        guard pending else { return }
        curl()
    }

    private func curl() {
        guard bounds.width > 80, bounds.height > 40, let layer = paperLayer() else { return }
        pending = false
        let transition = CATransition()
        transition.duration = 0.65
        transition.type = CATransitionType(rawValue: forward ? "pageCurl" : "pageUnCurl")
        transition.subtype = forward ? .fromRight : .fromLeft
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(transition, forKey: "pageCurl")
    }

    private func paperLayer() -> CALayer? {
        let size = bounds.size
        var view: NSView? = superview
        var hops = 0
        var clipped: CALayer?
        var matched: CALayer?
        while let current = view, hops < 10 {
            current.wantsLayer = true
            if let layer = current.layer {
                let wide = current.bounds.width > 120
                let tall = current.bounds.height > 80
                if wide, tall, layer.masksToBounds || layer.cornerRadius > 1 {
                    clipped = clipped ?? layer
                }
                let sameWidth = abs(current.bounds.width - size.width) < 12
                let sameHeight = abs(current.bounds.height - size.height) < 12
                if sameWidth, sameHeight, matched == nil { matched = layer }
            }
            view = current.superview
            hops += 1
        }
        return clipped ?? matched ?? superview?.layer
    }
}

private struct PageSwipe: NSViewRepresentable {
    var onTurn: (Int) -> Void

    func makeNSView(context: Context) -> SwipeCatcher {
        let view = SwipeCatcher()
        view.onTurn = onTurn
        return view
    }

    func updateNSView(_ view: SwipeCatcher, context: Context) {
        view.onTurn = onTurn
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SwipeCatcher, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

private final class SwipeCatcher: NSView {
    var onTurn: ((Int) -> Void)?
    private var monitor: Any?
    private var tracking = false
    private var lastTurn = Date.distantPast

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { stopMonitoring() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    private func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        tracking = false
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return event }
        if event.type == .swipe {
            // A rightward swipe turns back. A leftward swipe turns forward.
            if event.deltaX > 0 { emit(-1) }
            else if event.deltaX < 0 { emit(1) }
            return nil
        }
        let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && abs(event.scrollingDeltaX) > 0.5
        if (event.phase == .began || event.phase == .mayBegin), horizontal, !tracking {
            tracking = true
            let options: NSEvent.SwipeTrackingOptions = [.lockDirection, .clampGestureAmount]
            event.trackSwipeEvent(
                options: options,
                dampenAmountThresholdMin: -1,
                max: 1
            ) { [weak self] amount, phase, complete, _ in
                if phase == .cancelled {
                    self?.tracking = false
                    return
                }
                guard complete else { return }
                self?.tracking = false
                if amount <= -0.5 { self?.emit(1) }
                else if amount >= 0.5 { self?.emit(-1) }
            }
            return nil
        }
        if tracking, horizontal { return nil }
        if event.phase == .ended || event.phase == .cancelled {
            tracking = false
        }
        return event
    }

    private func emit(_ step: Int) {
        let now = Date()
        guard now.timeIntervalSince(lastTurn) > 0.4 else { return }
        lastTurn = now
        onTurn?(step)
    }
}
