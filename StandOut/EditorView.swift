import AppKit
import SwiftUI
import StandOutCore

struct EditorView: View {
    let document: StandOutDocument
    @ObservedObject private var state: EditorState
    @State private var focusedID: UUID?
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
                VStack(alignment: .leading, spacing: 0) {
                    if let model = state.file.document {
                        ForEach(outlineItems(in: model, search: state.search, collapsed: state.collapsed)) { item in
                            OutlineRowView(
                                item: item,
                                selected: state.caretID == item.id,
                                childrenHidden: item.role == .page && state.collapsed.contains(item.id) && !searching,
                                focused: focusedID == item.id,
                                noteFocus: $noteID,
                                onSelect: { select(item) },
                                onToggle: { toggle(item) },
                                onCommit: { commit($0, item: item) },
                                onSubmit: { submitTask(item.id) },
                                onPaste: { pasteAfter(item.id, text: $0) },
                                onDelete: { delete(item.id) },
                                onResign: { resignFocus(item.id) },
                                onReenter: { reenter(item) }
                            )
                        }
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            TextField(text: $state.capture, prompt: Text("Add to the list…")) {
                Text("Add to the list…")
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .onSubmit(submitCapture)
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .searchable(text: $state.search, prompt: "Search")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Review", action: document.beginReview)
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

    private func toggle(_ item: OutlineItem) {
        var next = state.collapsed
        if next.contains(item.id) {
            next.remove(item.id)
        } else {
            next.insert(item.id)
        }
        state.collapsed = next
        select(item)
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
        let typed = state.capture
        let updated = capture(typed, notebook: target.name, notebookID: target.id, today: todayStamp(), in: model)
        if updated != model {
            document.editDocument { doc in
                doc = updated
            }
        }
        state.capture = ""
    }

    private func newPage() {
        guard let model = state.file.document else { return }
        guard let target = addressedNotebook(caretName: state.caretNotebook, caretID: state.caretNotebookID, in: model) else { return }
        document.editDocument { doc in
            doc = startNewPage(notebook: target.name, notebookID: target.id, in: doc)
        }
    }

    private func newNotebook() {
        document.editDocument { doc in
            doc = addNotebook(name: "Notebook", in: doc)
        }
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

private func outlineItems(in model: StandOutCore.Document, search: String, collapsed: Set<UUID>) -> [OutlineItem] {
    let visible = visibleIDs(in: model, matching: search)
    let searching = visible != nil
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
                let hideChildren = isPage && collapsed.contains(project.id) && !searching
                if !hideChildren {
                    walk(
                        project.children,
                        depth: depth + 1,
                        notebook: notebookName,
                        notebookID: containingID,
                        parentIsNotebook: isNotebook
                    )
                }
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

private struct OutlineRowView: View {
    let item: OutlineItem
    let selected: Bool
    let childrenHidden: Bool
    let focused: Bool
    var noteFocus: FocusState<UUID?>.Binding
    let onSelect: () -> Void
    let onToggle: () -> Void
    let onCommit: (String) -> Void
    let onSubmit: () -> Void
    let onPaste: (String) -> Void
    let onDelete: () -> Void
    let onResign: () -> Void
    let onReenter: () -> Void

    var body: some View {
        let row = HStack(alignment: .firstTextBaseline, spacing: 6) {
            if item.role == .page {
                Button(action: onToggle) {
                    Image(systemName: childrenHidden ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(childrenHidden ? "Expand" : "Collapse")
            }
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
                Text(item.title.isEmpty ? " " : item.title)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .onTapGesture(perform: onSelect)
            }
            if !item.pageStatus.isEmpty {
                Text(item.pageStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .onTapGesture(perform: onSelect)
            }
            if !item.extraTags.isEmpty {
                Text(item.extraTags)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .onTapGesture(perform: onSelect)
            }
            Spacer(minLength: 0)
            if item.showsReenter {
                Button("Re-enter", action: onReenter)
                    .controlSize(.small)
                    .layoutPriority(1)
            }
        }
        .padding(.leading, 12 + CGFloat(item.depth) * 18)
        .padding(.trailing, 12)
        .padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
                .padding(.horizontal, 6)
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
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.focusIfNeeded = { [weak coordinator = context.coordinator] in
            coordinator?.focusOnce()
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
        let font = nsView.font ?? NSFont.systemFont(ofSize: 13)
        let sample = nsView.stringValue.isEmpty ? " " : nsView.stringValue
        let measured = (sample as NSString).size(withAttributes: [.font: font]).width
        var width = max(ceil(measured) + 8, 28)
        if let proposed = proposal.width, proposed.isFinite {
            width = min(width, max(proposed, 28))
        }
        let height = max(ceil(nsView.cell?.cellSize.height ?? 18), 18)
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
            let font = NSFont.systemFont(ofSize: 13, weight: parent.emphasized ? .semibold : .regular)
            let color: NSColor = parent.dimmed ? .tertiaryLabelColor : .labelColor
            field.font = font
            field.textColor = color
            guard field.currentEditor() == nil else {
                field.invalidateIntrinsicContentSize()
                return
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color
            ]
            if parent.strikethrough {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            let next = NSAttributedString(string: parent.text, attributes: attributes)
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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded?()
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        guard became else { return false }
        let field = self
        DispatchQueue.main.async {
            guard let editor = field.currentEditor() as? NSTextView else { return }
            let length = (editor.string as NSString).length
            guard length > 0, editor.selectedRange == NSRange(location: 0, length: length) else { return }
            editor.setSelectedRange(NSRange(location: length, length: 0))
        }
        return true
    }
}
