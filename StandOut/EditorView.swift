import AppKit
import CoreText
import SwiftUI
import StandOutCore

struct EditorView: View {
    let document: StandOutDocument
    @ObservedObject private var state: EditorState
    @State private var focusedID: UUID?
    @State private var renamingNotebookID: UUID?
    @State private var rememberedEditors: [ExternalEditor] = ExternalEditorStore.resolved()
    @State private var editing = false
    @State private var checked: Set<UUID> = []
    @FocusState private var noteID: UUID?
    @State private var paperScroll: CGFloat = 0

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
            if let model = state.file.document {
                let notebooks = notebookGroups(outlineItems(in: model, search: ""))
                let visible = visibleNotebook(in: notebooks)
                let matched = Set(notebookGroups(outlineItems(in: model, search: state.search)).map(\.id))
                ZStack(alignment: .topLeading) {
                    if let visible {
                        notebookCard(pageGroup(for: visible, in: model), model: model)
                            .padding(.horizontal, 28)
                            .padding(.top, 40)
                            .padding(.bottom, 16)
                    }
                    NotebookTabBar(
                        notebooks: notebooks.map(\.notebook),
                        selectedID: visible?.id,
                        dimmedIDs: searching ? Set(notebooks.map(\.id).filter { !matched.contains($0) }) : [],
                        editingID: $renamingNotebookID,
                        onSelect: showNotebook,
                        onRename: { item, title in commit(title, item: item) },
                        onCreate: newNotebook
                    )
                    .padding(.horizontal, 28)
                    .zIndex(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WoodBackground())
        .onAppear(perform: showFirstNotebookIfNeeded)
        .searchable(text: $state.search, prompt: "Search")
    }

    private var openInMenu: some View {
        let taskPaper = TaskPaperApp.url()
        let others = rememberedEditors.filter { editor in
            if let bundleID = editor.bundleID, TaskPaperApp.bundleIDs.contains(bundleID) { return false }
            if let taskPaper, editor.url.standardizedFileURL == taskPaper.standardizedFileURL { return false }
            return true
        }
        return Menu {
            if let taskPaper {
                Button("Open in TaskPaper") {
                    document.openInEditor(at: taskPaper)
                }
            }
            ForEach(others) { editor in
                Button("Open in \(editor.name)") {
                    document.openInEditor(at: editor.url)
                }
            }
            if taskPaper != nil || !others.isEmpty {
                Divider()
            }
            Button("Open in…") {
                chooseEditor()
            }
        } label: {
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: Paper.ink))
                .frame(width: 28, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Open in")
        .help("Open in another app")
        .onAppear { rememberedEditors = ExternalEditorStore.resolved() }
    }

    private func chooseEditor() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.application]
        panel.prompt = "Choose"
        panel.message = "Choose an editor to open this file."
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            ExternalEditorStore.remember(url: url)
            rememberedEditors = ExternalEditorStore.resolved()
            document.openInEditor(at: url)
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
            document.editDocument(actionName: "Edit") { doc in
                doc = replaceTaskText(title, taskID: item.id, in: doc)
            }
        case .notebook, .page, .project:
            guard let current = projectName(id: item.id, in: model) else { return }
            guard current != title else { return }
            let previousName = item.notebookName
            document.editDocument(actionName: "Rename") { doc in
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

    private func beginBlankLine(on pageID: UUID?, notebook: OutlineItem) {
        guard !searching, let model = state.file.document else { return }
        let notebookModel = notebooks(in: model).first { $0.id == notebook.id }
        let resolved = pageID ?? notebookModel.flatMap { pages(of: $0).first { hasTag($0.tags, "open") }?.id }
        guard let resolved, let page = notebookModel.flatMap({ pages(of: $0).first { $0.id == resolved } }) else { return }
        if let last = directTasks(of: page).last, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state.caretID = last.id
            focusedID = last.id
            noteID = nil
            return
        }
        var newID: UUID?
        document.editDocument(actionName: "New Task") { doc in
            let inserted = appendEmptyTask(on: resolved, today: todayStamp(), in: doc)
            doc = inserted.document
            newID = inserted.taskID
        }
        guard let newID else { return }
        showPage(containing: newID)
        state.caretID = newID
        focusedID = newID
        noteID = nil
    }

    private func submitTask(_ id: UUID) {
        var newID: UUID?
        document.editDocument(actionName: "New Task") { doc in
            let inserted = insertSibling(after: id, today: todayStamp(), in: doc)
            doc = inserted.document
            newID = inserted.taskID
        }
        guard let newID else { return }
        showPage(containing: newID)
        state.caretID = newID
        focusedID = newID
        noteID = nil
    }

    private func showPage(containing taskID: UUID) {
        guard let model = state.file.document else { return }
        for notebook in notebooks(in: model) {
            for page in pages(of: notebook) where directTasks(of: page).contains(where: { $0.id == taskID }) {
                let tabs = pageTabs(for: notebook.id, in: model)
                let current = displayPage(notebookID: notebook.id, tabs: tabs, sheets: [])
                guard current != page.id else { return }
                commitTurn(
                    notebookID: notebook.id,
                    notebookName: notebook.name,
                    from: current,
                    to: page.id
                )
                return
            }
        }
    }

    private func pasteAfter(_ id: UUID, text: String) {
        revealPaste {
            doc in
            doc = paste(text, after: id, in: doc)
        }
    }

    private func revealPaste(_ apply: (inout StandOutCore.Document) -> Void) {
        var reveal: UUID?
        document.editDocument(actionName: "Paste") { doc in
            let before = Set(taskIDs(in: doc))
            apply(&doc)
            reveal = taskIDs(in: doc).last { !before.contains($0) }
        }
        if let reveal {
            showPage(containing: reveal)
            state.caretID = reveal
        }
    }

    private func taskIDs(in document: StandOutCore.Document) -> [UUID] {
        var ids: [UUID] = []
        func walk(_ blocks: [Block]) {
            for block in blocks {
                switch block {
                case .task(let task):
                    ids.append(task.id)
                    walk(task.children)
                case .project(let project):
                    walk(project.children)
                default:
                    break
                }
            }
        }
        walk(document.blocks)
        return ids
    }

    private func resignFocus(_ id: UUID) {
        if focusedID == id { focusedID = nil }
    }

    private func delete(_ id: UUID) {
        document.editDocument(actionName: "Delete") { doc in
            doc = deleteBlock(id: id, in: doc)
        }
        if state.caretID == id { state.caretID = nil }
        if focusedID == id { focusedID = nil }
        if noteID == id { noteID = nil }
        checked.remove(id)
    }

    private func toggleChecked(_ id: UUID) {
        if checked.contains(id) {
            checked.remove(id)
        } else {
            checked.insert(id)
        }
    }

    private func editBar(pageID: UUID?) -> some View {
        HStack(spacing: 8) {
            Button("Delete", action: deleteChecked)
                .disabled(checked.isEmpty)
            Button("Check off", action: checkOffChecked)
                .disabled(checked.isEmpty)
            Button("Uncheck", action: uncheckChecked)
                .disabled(checked.isEmpty)
            Button("Copy", action: copyChecked)
                .disabled(checked.isEmpty)
            Button("Paste") { pasteChecked(onto: pageID) }
                .keyboardShortcut("v", modifiers: .command)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func deleteChecked() {
        let ids = checked
        document.editDocument(actionName: "Delete") { doc in
            for id in ids {
                doc = deleteBlock(id: id, in: doc)
            }
        }
        checked = []
        if let caret = state.caretID, ids.contains(caret) { state.caretID = nil }
    }

    private func checkOffChecked() {
        let ids = checked
        let today = todayStamp()
        document.editDocument(actionName: "Check Off") { doc in
            for id in ids {
                doc = markDone(taskID: id, today: today, in: doc)
            }
        }
    }

    private func uncheckChecked() {
        let ids = checked
        document.editDocument(actionName: "Uncheck") { doc in
            for id in ids {
                doc = clearDone(taskID: id, in: doc)
            }
        }
    }

    private func copyChecked() {
        guard let model = state.file.document else { return }
        let text = copiedText(taskIDs: checked, in: model)
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func pasteChecked(onto pageID: UUID?) {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if checked.count == 1, let id = checked.first {
            pasteAfter(id, text: text)
        } else if let pageID {
            revealPaste { doc in
                doc = paste(text, onto: pageID, in: doc)
            }
        }
    }

    private func reenter(_ item: OutlineItem) {
        guard let model = state.file.document else { return }
        guard let target = addressedNotebook(
            caretName: item.notebookName ?? state.caretNotebook,
            caretID: item.notebookID ?? state.caretNotebookID,
            in: model
        ) else { return }
        let before = target.id.flatMap { storedOrOpenPage(notebookID: $0, tabs: pageTabs(for: $0, in: model)) }
        document.editDocument(actionName: "Re-enter") { doc in
            doc = StandOutCore.reenter(item.title, notebook: target.name, today: todayStamp(), in: doc)
        }
        showOpenPage(notebookID: target.id, name: target.name, from: before)
        guard let updated = state.file.document,
              let notebook = notebooks(in: updated).first(where: { $0.id == target.id || $0.name == target.name }),
              let page = pages(of: notebook).first(where: { hasTag($0.tags, "open") }),
              let last = directTasks(of: page).last else { return }
        state.caretNotebook = notebook.name
        state.caretNotebookID = notebook.id
        state.caretID = last.id
        focusedID = last.id
        noteID = nil
    }

    private func newPage(_ item: OutlineItem) {
        guard let model = state.file.document else { return }
        let name = item.notebookName ?? item.title
        let before = storedOrOpenPage(notebookID: item.id, tabs: pageTabs(for: item.id, in: model))
        select(item)
        document.editDocument(actionName: "New Page") { doc in
            doc = startNewPage(notebook: name, notebookID: item.id, in: doc)
        }
        showOpenPage(notebookID: item.id, name: name, from: before)
    }

    private func newNotebook() {
        document.editDocument(actionName: "New Notebook") { doc in
            doc = addNotebook(name: "Notebook", in: doc)
        }
        guard let model = state.file.document, let last = notebooks(in: model).last else { return }
        state.caretNotebook = last.name
        state.caretNotebookID = last.id
        state.caretID = last.id
        focusedID = nil
        noteID = nil
        renamingNotebookID = last.id
    }

    private func showNotebook(_ item: OutlineItem) {
        state.caretID = item.id
        state.caretNotebook = item.notebookName ?? item.title
        state.caretNotebookID = item.notebookID ?? item.id
        focusedID = nil
        noteID = nil
    }

    private func pageGroup(for visible: NotebookGroup, in model: StandOutCore.Document) -> NotebookGroup {
        guard searching else { return visible }
        let filtered = notebookGroups(outlineItems(in: model, search: state.search))
        return filtered.first { $0.id == visible.id } ?? NotebookGroup(notebook: visible.notebook, rows: [])
    }

    private func visibleNotebook(in groups: [NotebookGroup]) -> NotebookGroup? {
        if let id = state.caretNotebookID, let match = groups.first(where: { $0.id == id }) {
            return match
        }
        return groups.first
    }

    private func showFirstNotebookIfNeeded() {
        guard let model = state.file.document else { return }
        let known = notebooks(in: model)
        if let id = state.caretNotebookID, known.contains(where: { $0.id == id }) { return }
        guard let first = known.first else { return }
        state.caretNotebook = first.name
        state.caretNotebookID = first.id
        state.caretID = first.id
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
            focused: !editing && focusedID == item.id,
            editing: editing && item.role == .task,
            checked: checked.contains(item.id),
            noteFocus: $noteID,
            onSelect: {
                if editing, item.role == .task {
                    toggleChecked(item.id)
                } else {
                    select(item)
                }
            },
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
                    .background(Paper.yellow)
                GeometryReader { geo in
                    ScrollView {
                        scrollingPaper(rows: rows, current: current, notebook: group.notebook, minHeight: geo.size.height)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: PaperScrollKey.self,
                                        value: -proxy.frame(in: .named("paperScroll")).minY
                                    )
                                }
                            }
                    }
                    .coordinateSpace(name: "paperScroll")
                    .scrollContentBackground(.hidden)
                    .onPreferenceChange(PaperScrollKey.self) { paperScroll = $0 }
                    .mask {
                        PunchedPage(originY: Paper.header - paperScroll)
                            .fill(style: FillStyle(eoFill: true))
                    }
                    .overlay(alignment: .topLeading) {
                        PunchRims(originY: Paper.header - paperScroll)
                    }
                }
                .overlay(alignment: .bottom) {
                    if editing {
                        editBar(pageID: current)
                            .padding(.bottom, 10)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    openInMenu
                        .padding(.trailing, 14)
                        .padding(.bottom, editing ? 48 : 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(PageSwipe { delta in
                self.turn(group.notebook, tabs: tabs, sheets: sheets, by: delta)
            })
        }
    }

    private func scrollingPaper(rows: [OutlineItem], current: UUID?, notebook: OutlineItem, minHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { item in
                outlineRow(item, contentDepth: 2)
            }
            Color.clear
                .frame(maxWidth: .infinity, minHeight: Paper.line, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !editing else { return }
                    beginBlankLine(on: current, notebook: notebook)
                }
                .accessibilityLabel("New line")
                .accessibilityAddTraits(.isButton)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .top)
        .background {
            ZStack {
                Paper.yellow
                RuledLines(startY: Paper.line - 0.5)
            }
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
        HStack(alignment: .center, spacing: 8) {
            Spacer(minLength: 0)
            if tabs.count > 1 {
                HStack(spacing: 2) {
                    ForEach(tabs) { tab in
                        PageNumberButton(
                            tab: tab,
                            current: tab.id == current,
                            dimmed: searching && !sheets.contains { $0.id == tab.id }
                        ) {
                            go(to: tab.id, notebook: item, from: current)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            }
            Button {
                newPage(item)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: Paper.ink))
                    .frame(minWidth: 22, minHeight: Paper.line)
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityLabel("New page in \(item.title)")
            .help("New Page")
            Button("Review") {
                reviewNotebook(item)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(height: Paper.line)
            .fixedSize()
            .layoutPriority(1)
            .accessibilityLabel("Review \(item.title)")
            Button(editing ? "Done" : "Edit") {
                editing.toggle()
                checked = []
                focusedID = nil
                noteID = nil
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(height: Paper.line)
            .fixedSize()
            .layoutPriority(1)
            .accessibilityLabel(editing ? "Finish editing \(item.title)" : "Edit \(item.title)")
        }
        .padding(.leading, 56)
        .padding(.trailing, 12)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, minHeight: Paper.line * 2, alignment: .topTrailing)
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

    private func go(to pageID: UUID, notebook: OutlineItem, from currentID: UUID?) {
        guard pageID != currentID else { return }
        commitTurn(
            notebookID: notebook.id,
            notebookName: notebook.notebookName,
            from: currentID,
            to: pageID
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
            to: tabs[next].id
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
            to: open.id
        )
    }

    private func commitTurn(notebookID: UUID, notebookName: String?, from currentID: UUID?, to pageID: UUID) {
        guard pageID != currentID else { return }
        checked = []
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

enum NotebookFont {
    static let name = "Gochi Hand"
    static let body: CGFloat = 20
    static let title: CGFloat = 22

    static func register() {
        guard let url = Bundle.main.url(forResource: "GochiHand-Regular", withExtension: "otf") else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    static func font(emphasized: Bool) -> NSFont {
        let size = emphasized ? title : body
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: emphasized ? .semibold : .regular)
    }
}

private struct PaperScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private enum Paper {
    static let line: CGFloat = 28
    static let header: CGFloat = line * 2
    static let yellow = Color(red: 1.0, green: 0.953, blue: 0.64)
    static let rule = Color(red: 0.36, green: 0.60, blue: 0.86)
    static let ink = NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 1)
    static let fadedInk = NSColor(srgbRed: 0.15, green: 0.17, blue: 0.22, alpha: 0.42)
    static let noteInk = NSColor(srgbRed: 0.28, green: 0.32, blue: 0.40, alpha: 1)
    static let dismissedMark = Color(red: 0.93, green: 0.45, blue: 0.08)

    static var paragraph: NSParagraphStyle { paragraph(hanging: false) }

    static func paragraph(hanging: Bool) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.lineBreakMode = .byWordWrapping
        if hanging {
            style.headIndent = 24
        }
        return style
    }
}

private struct NotebookTabBar: View {
    var notebooks: [OutlineItem]
    var selectedID: UUID?
    var dimmedIDs: Set<UUID>
    @Binding var editingID: UUID?
    var onSelect: (OutlineItem) -> Void
    var onRename: (OutlineItem, String) -> Void
    var onCreate: () -> Void

    private let plastics: [Color] = [
        Color(red: 1.00, green: 0.62, blue: 0.58),
        Color(red: 1.00, green: 0.80, blue: 0.42),
        Color(red: 0.58, green: 0.84, blue: 0.62),
        Color(red: 0.52, green: 0.76, blue: 0.98),
        Color(red: 0.80, green: 0.68, blue: 0.96)
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 8) {
                    newTab
                    ForEach(Array(notebooks.enumerated()), id: \.element.id) { index, item in
                        tab(item, index: index)
                            .id(item.id)
                    }
                }
                .padding(.leading, 22)
                .padding(.trailing, 16)
                .padding(.top, 4)
            }
            .fixedSize(horizontal: false, vertical: true)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                }
            }
            .onAppear { reveal(proxy) }
            .onChange(of: selectedID) { _, _ in reveal(proxy) }
        }
    }

    private func reveal(_ proxy: ScrollViewProxy) {
        guard let selectedID else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(selectedID, anchor: .center)
        }
    }

    private var newTab: some View {
        Button(action: onCreate) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: Paper.ink))
                .frame(width: 22, height: 22)
                .padding(.horizontal, 10)
                .padding(.top, 7)
                .padding(.bottom, 5)
                .background {
                    tabChrome(color: Color(red: 0.93, green: 0.90, blue: 0.84), prominent: true)
                }
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel("New notebook")
        .help("New Notebook")
    }

    private func tab(_ item: OutlineItem, index: Int) -> some View {
        let selected = item.id == selectedID
        let color = plastics[index % plastics.count]
        return Group {
            if editingID == item.id {
                TabNameField(text: item.title, onFocus: { onSelect(item) }, onCommit: { onRename(item, $0) }, onResign: {
                    if editingID == item.id { editingID = nil }
                })
            } else {
                Text(item.title)
                    .font(.custom(NotebookFont.name, size: 17))
                    .foregroundStyle(Color(nsColor: Paper.ink))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        onSelect(item)
                        editingID = item.id
                    }
                    .onTapGesture {
                        if item.id == selectedID {
                            editingID = item.id
                        } else {
                            onSelect(item)
                        }
                    }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 7)
        .padding(.bottom, selected ? 10 : 5)
        .frame(minWidth: 72, maxWidth: 180)
        .background {
            tabChrome(color: color, prominent: selected)
                .onTapGesture { onSelect(item) }
        }
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 3 : 1, y: 1)
        .focusEffectDisabled()
        .opacity(dimmedIDs.contains(item.id) ? 0.38 : 1)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("Rename \(item.title)")
        .zIndex(selected ? 1 : 0)
    }

    private func tabChrome(color: Color, prominent: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 9, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 9)
        return shape
            .fill(color.opacity(prominent ? 1 : 0.78))
            .overlay(alignment: .top) {
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.7), .white.opacity(0.05)],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            }
            .overlay {
                shape.strokeBorder(.white.opacity(0.7), lineWidth: 1)
            }
    }
}

private struct TabNameField: NSViewRepresentable {
    var text: String
    var onFocus: () -> Void
    var onCommit: (String) -> Void
    var onResign: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont(name: NotebookFont.name, size: 17) ?? .systemFont(ofSize: 17)
        field.textColor = Paper.ink
        field.alignment = .center
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        context.coordinator.field = field
        DispatchQueue.main.async {
            guard let window = field.window else { return }
            window.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: (field.stringValue as NSString).length)
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.field = field
        field.font = NSFont(name: NotebookFont.name, size: 17) ?? .systemFont(ofSize: 17)
        field.textColor = Paper.ink
        guard field.currentEditor() == nil, field.stringValue != text else { return }
        field.stringValue = text
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let font = nsView.font ?? NSFont(name: NotebookFont.name, size: 17) ?? .systemFont(ofSize: 17)
        let sample = nsView.stringValue.isEmpty ? text : nsView.stringValue
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        let proposed = proposal.width ?? width
        return CGSize(width: min(max(width + 8, 40), proposed), height: 22)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TabNameField
        weak var field: NSTextField?

        init(_ parent: TabNameField) {
            self.parent = parent
        }

        nonisolated func controlTextDidBeginEditing(_ obj: Notification) {
            MainActor.assumeIsolated {
                self.parent.onFocus()
            }
        }

        nonisolated func controlTextDidEndEditing(_ obj: Notification) {
            nonisolated(unsafe) let obj = obj
            MainActor.assumeIsolated {
                guard let field = obj.object as? NSTextField else { return }
                let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    field.stringValue = self.parent.text
                } else {
                    self.parent.onCommit(trimmed)
                }
                self.parent.onResign()
            }
        }

        nonisolated func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            MainActor.assumeIsolated {
                guard let field = self.field else { return false }
                if commandSelector == #selector(NSText.insertNewline(_:)) {
                    field.window?.makeFirstResponder(nil)
                    return true
                }
                if commandSelector == #selector(NSText.cancelOperation(_:)) {
                    field.stringValue = self.parent.text
                    field.window?.makeFirstResponder(nil)
                    return true
                }
                return false
            }
        }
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

private func ruledHeight(for text: String, width: CGFloat, font: NSFont, paragraph: NSParagraphStyle = Paper.paragraph) -> CGFloat {
    let sample = text.isEmpty ? " " : text
    let bounds = (sample as NSString).boundingRect(
        with: CGSize(width: max(width, 28), height: 10_000),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        attributes: [
            .font: font,
            .paragraphStyle: paragraph
        ]
    )
    let lines = max(1, Int((bounds.height / Paper.line).rounded(.up)))
    return CGFloat(lines) * Paper.line
}

private func ruledString(
        _ text: String,
        font: NSFont,
        color: NSColor,
        strikethrough: Bool,
        paragraph: NSParagraphStyle = Paper.paragraph
    ) -> NSAttributedString {
    var attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraph
    ]
    if strikethrough {
        attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
    }
    return NSAttributedString(string: text, attributes: attributes)
}

private struct RuledLines: View {
    var startY: CGFloat = Paper.line * 2 - 0.5

    var body: some View {
        Canvas { context, size in
            var y = startY
            while y < size.height {
                var path = Path()
                path.move(to: CGPoint(x: 56, y: y))
                path.addLine(to: CGPoint(x: size.width - 12, y: y))
                context.stroke(path, with: .color(Paper.rule), lineWidth: 1)
                y += Paper.line
            }
        }
        .allowsHitTesting(false)
    }
}

private struct WoodBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> WoodView { WoodView() }
    func updateNSView(_ view: WoodView, context: Context) {}
}

private final class WoodView: NSView {
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let named = NSImage(named: "wood"),
              let image = named.copy() as? NSImage else { return }
        // Draw the tile larger than its point size so the dark knot repeats less often.
        image.size = NSSize(width: named.size.width * Self.scale, height: named.size.height * Self.scale)
        NSGraphicsContext.current?.patternPhase = convert(NSPoint.zero, to: nil)
        NSColor(patternImage: image).setFill()
        dirtyRect.fill()
    }

    private static let scale: CGFloat = 2.5
}

private enum Punch {
    static let radius: CGFloat = 8
    static let x: CGFloat = 28

    static func holes(in size: CGSize, originY: CGFloat = 0) -> [CGRect] {
        let sheet: CGFloat = 11 * 72
        return [1.25, 5.5, 9.75].compactMap { inches in
            let y = inches / 11 * sheet - originY
            let hole = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            guard hole.minY < size.height, hole.maxY > 0 else { return nil }
            return hole
        }
    }
}

private struct PunchedPage: Shape {
    var originY: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        for hole in Punch.holes(in: rect.size, originY: originY) {
            path.addEllipse(in: hole)
        }
        return path
    }
}

private struct PunchRims: View {
    var originY: CGFloat = 0

    var body: some View {
        Canvas { context, size in
            for hole in Punch.holes(in: size, originY: originY) {
                context.stroke(
                    Path(ellipseIn: hole),
                    with: .color(.black.opacity(0.16)),
                    lineWidth: 1
                )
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(selected ? 0.2 : 0.14))
                    .blur(radius: selected ? 14 : 10)
                    .offset(y: 8)
                    .mask {
                        Rectangle()
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)
            }
    }
}

private struct OutlineRowView: View {
    let item: OutlineItem
    let selected: Bool
    var contentDepth: Int = 1
    let focused: Bool
    var editing: Bool = false
    var checked: Bool = false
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
            if editing {
                Button(action: onSelect) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(nsColor: Paper.ink))
                        .frame(width: 18, height: Paper.line)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(checked ? "Uncheck \(item.title)" : "Check \(item.title)")
            }
            if item.editable {
                OutlineTextField(
                    text: item.title,
                    emphasized: item.role == .notebook,
                    strikethrough: item.done,
                    dimmed: false,
                    hanging: item.role == .task || item.role == .note,
                    focused: focused,
                    allowsEditing: !editing,
                    onFocus: onSelect,
                    onCommit: onCommit,
                    onSubmit: item.role == .task ? onSubmit : nil,
                    onMultilinePaste: item.role == .task && !editing ? onPaste : nil,
                    onDelete: item.role == .task && !editing ? onDelete : nil,
                    onResign: onResign
                )
            } else {
                OutlineTextField(
                    text: item.title,
                    emphasized: false,
                    strikethrough: false,
                    dimmed: false,
                    hanging: item.role == .task || item.role == .note,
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
        .padding(.leading, 56 + CGFloat(max(item.depth - contentDepth, 0)) * 16)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if item.dismissedTask {
                Circle()
                    .fill(Paper.dismissedMark)
                    .frame(width: 8, height: 8)
                    .padding(.leading, 42 + CGFloat(max(item.depth - contentDepth, 0)) * 16)
                    .frame(height: Paper.line, alignment: .center)
                    .accessibilityLabel("Dismissed")
            }
        }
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
    var hanging: Bool = false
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
        field.handlePaste = { [weak coordinator = context.coordinator] text in
            coordinator?.handlePaste(text) ?? false
        }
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
        field.onEditingEnded = { [weak coordinator = context.coordinator] in
            coordinator?.restoreRuledText()
        }
        context.coordinator.field = field
        context.coordinator.apply(self, to: field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        context.coordinator.field = field
        (field as? FocusOnWindowField)?.handlePaste = { [weak coordinator = context.coordinator] text in
            coordinator?.handlePaste(text) ?? false
        }
        context.coordinator.apply(self, to: field)
        if focused {
            context.coordinator.focusOnce()
        } else {
            context.coordinator.appliedFocus = false
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let font = nsView.font ?? NotebookFont.font(emphasized: emphasized)
        let width = max(proposal.width ?? 240, 28)
        let sample = nsView.stringValue.isEmpty ? text : nsView.stringValue
        let height = ruledHeight(
            for: sample.isEmpty ? " " : sample,
            width: width,
            font: font,
            paragraph: Paper.paragraph(hanging: hanging)
        )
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

        func handlePaste(_ text: String) -> Bool {
            guard let paste = parent.onMultilinePaste, shouldPasteAsTasks(text) else { return false }
            paste(text)
            return true
        }

        func restoreRuledText() {
            guard let field, field.currentEditor() == nil else { return }
            let font = NotebookFont.font(emphasized: parent.emphasized)
            let color: NSColor = parent.allowsEditing
                ? (parent.dimmed ? Paper.fadedInk : Paper.ink)
                : Paper.noteInk
            let paragraph = Paper.paragraph(hanging: parent.hanging)
            let next = ruledString(field.stringValue, font: font, color: color, strikethrough: parent.strikethrough, paragraph: paragraph)
            guard field.attributedStringValue != next else { return }
            applying = true
            field.attributedStringValue = next
            applying = false
            field.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { [weak self] in
                guard let self, let field = self.field, field.currentEditor() == nil else { return }
                let again = ruledString(
                    field.stringValue,
                    font: font,
                    color: color,
                    strikethrough: self.parent.strikethrough,
                    paragraph: Paper.paragraph(hanging: self.parent.hanging)
                )
                guard field.attributedStringValue != again else { return }
                self.applying = true
                field.attributedStringValue = again
                self.applying = false
            }
        }

        func apply(_ parent: OutlineTextField, to field: NSTextField) {
            let font = NotebookFont.font(emphasized: parent.emphasized)
            let color: NSColor = parent.allowsEditing
                ? (parent.dimmed ? Paper.fadedInk : Paper.ink)
                : Paper.noteInk
            let paragraph = Paper.paragraph(hanging: parent.hanging)
            (field as? FocusOnWindowField)?.ruledParagraph = paragraph
            field.font = font
            field.textColor = color
            field.isEditable = parent.allowsEditing
            field.isSelectable = parent.allowsEditing
            if field.bounds.width > 1 {
                field.preferredMaxLayoutWidth = field.bounds.width
            }
            guard field.currentEditor() == nil else {
                (field as? FocusOnWindowField)?.alignEditor()
                field.invalidateIntrinsicContentSize()
                return
            }
            let next = ruledString(parent.text, font: font, color: color, strikethrough: parent.strikethrough, paragraph: paragraph)
            guard field.attributedStringValue != next else { return }
            applying = true
            field.attributedStringValue = next
            applying = false
            field.invalidateIntrinsicContentSize()
        }

        nonisolated func controlTextDidBeginEditing(_ obj: Notification) {
            MainActor.assumeIsolated {
                (self.field as? FocusOnWindowField)?.alignEditor()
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
                (self.field as? FocusOnWindowField)?.restoreEditor()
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
                    return self.handlePaste(pasted)
                }
                return false
            }
        }
    }
}

@objc private protocol OutlineDeleteCommand {
    func delete(_ sender: Any?)
}

private func shouldPasteAsTasks(_ text: String) -> Bool {
    if text.contains(where: \.isNewline) { return true }
    let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return content == "-" || content.hasPrefix("- ")
}

private final class OutlinePasteEditor: NSTextView {
    var handlePaste: ((String) -> Bool)?

    override func paste(_ sender: Any?) {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        if handlePaste?(text) == true { return }
        super.paste(sender)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        paste(sender)
    }

    @objc func undo(_ sender: Any?) {
        if let document = window?.windowController?.document as? StandOutDocument {
            document.undo(sender)
        } else {
            undoManager?.undo()
        }
    }

    @objc func redo(_ sender: Any?) {
        if let document = window?.windowController?.document as? StandOutDocument {
            document.redo(sender)
        } else {
            undoManager?.redo()
        }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) || item.action == #selector(redo(_:)),
           let document = window?.windowController?.document as? StandOutDocument,
           let menuItem = item as? NSMenuItem {
            return document.validateMenuItem(menuItem)
        }
        return super.validateUserInterfaceItem(item)
    }
}

private final class RuledTextFieldCell: NSTextFieldCell {
    private let pasteEditor: OutlinePasteEditor = {
        let editor = OutlinePasteEditor()
        editor.isFieldEditor = true
        return editor
    }()

    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        pasteEditor.handlePaste = { [weak controlView] text in
            (controlView as? FocusOnWindowField)?.handlePaste?(text) ?? false
        }
        return pasteEditor
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let font = self.font ?? NotebookFont.font(emphasized: false)
        let color = textColor ?? Paper.ink
        let existing = attributedStringValue
        let strikethrough = existing.length > 0
            && existing.attribute(.strikethroughStyle, at: 0, effectiveRange: nil) != nil
        let paragraph = (controlView as? FocusOnWindowField)?.ruledParagraph ?? Paper.paragraph
        let text = ruledString(stringValue, font: font, color: color, strikethrough: strikethrough, paragraph: paragraph)
        text.draw(with: titleRect(forBounds: cellFrame), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

private final class FocusOnWindowField: NSTextField {
    var focusIfNeeded: (() -> Void)?
    var onBecameFirstResponder: (() -> Void)?
    var onEditingEnded: (() -> Void)?
    var handlePaste: ((String) -> Bool)?
    var ruledParagraph: NSParagraphStyle = Paper.paragraph
    private var savedPadding: CGFloat?
    private var savedInset: NSSize?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        installRuledCell()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        installRuledCell()
    }

    private func installRuledCell() {
        let ruled = RuledTextFieldCell(textCell: stringValue)
        ruled.isBordered = false
        ruled.isBezeled = false
        ruled.drawsBackground = false
        ruled.font = font
        ruled.lineBreakMode = .byWordWrapping
        ruled.wraps = true
        ruled.usesSingleLineMode = false
        ruled.isScrollable = false
        cell = ruled
    }

    override var intrinsicContentSize: NSSize {
        let font = font ?? NotebookFont.font(emphasized: false)
        let width = bounds.width > 1 ? bounds.width : max(preferredMaxLayoutWidth, 28)
        let sample = (currentEditor() as? NSTextView)?.string ?? stringValue
        return NSSize(width: NSView.noIntrinsicMetric, height: ruledHeight(for: sample, width: width, font: font, paragraph: ruledParagraph))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded?()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onEditingEnded?()
    }

    @objc func undo(_ sender: Any?) {
        (window?.windowController?.document as? StandOutDocument)?.undo(sender)
    }

    @objc func redo(_ sender: Any?) {
        (window?.windowController?.document as? StandOutDocument)?.redo(sender)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == Selector(("undo:")) || item.action == Selector(("redo:")),
           let document = window?.windowController?.document as? StandOutDocument,
           let menuItem = item as? NSMenuItem {
            return document.validateMenuItem(menuItem)
        }
        return super.validateUserInterfaceItem(item)
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        guard became else { return false }
        alignEditor()
        let field = self
        let select = onBecameFirstResponder
        DispatchQueue.main.async {
            select?()
            field.alignEditor()
            guard let editor = field.currentEditor() as? NSTextView else { return }
            let length = (editor.string as NSString).length
            guard length > 0, editor.selectedRange == NSRange(location: 0, length: length) else { return }
            editor.setSelectedRange(NSRange(location: length, length: 0))
        }
        return true
    }

    func alignEditor() {
        guard let editor = currentEditor() as? NSTextView else { return }
        if savedPadding == nil {
            savedPadding = editor.textContainer?.lineFragmentPadding
            savedInset = editor.textContainerInset
        }
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainerInset = .zero
        editor.defaultParagraphStyle = ruledParagraph
        if let storage = editor.textStorage, storage.length > 0 {
            let style = storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            if style?.minimumLineHeight != Paper.line || style?.headIndent != ruledParagraph.headIndent {
                let range = NSRange(location: 0, length: storage.length)
                storage.addAttribute(.paragraphStyle, value: ruledParagraph, range: range)
                editor.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            }
        }
        var typing = editor.typingAttributes
        typing[.paragraphStyle] = ruledParagraph
        if let font { typing[.font] = font }
        editor.typingAttributes = typing
    }

    func restoreEditor() {
        guard let editor = currentEditor() as? NSTextView else { return }
        if let savedPadding {
            editor.textContainer?.lineFragmentPadding = savedPadding
        }
        if let savedInset {
            editor.textContainerInset = savedInset
        }
        editor.defaultParagraphStyle = nil
        savedPadding = nil
        savedInset = nil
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
