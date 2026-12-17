import SwiftUI
import StandOutCore

struct ReviewView: View {
    let document: StandOutDocument
    @ObservedObject private var state: EditorState

    init(document: StandOutDocument) {
        self.document = document
        _state = ObservedObject(wrappedValue: document.state)
    }

    var body: some View {
        if let review = state.review {
            screen(review)
        }
    }

    private func screen(_ review: ReviewState) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch review.phase {
                    case .clear:
                        Text("The list is clear.")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    case .quickRead, .list:
                        quickRead(review)
                    case .lap, .working, .rephrase:
                        pageLines(review)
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
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(toolbarTitle(review))
                    .font(.headline)
                    .lineLimit(1)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("End") {
                    document.performReview(.end)
                }
            }
        }
    }

    private func toolbarTitle(_ review: ReviewState) -> String {
        if review.pageName.isEmpty { return review.notebookName }
        return "\(review.notebookName) · \(review.pageName)"
    }

    @ViewBuilder
    private func quickRead(_ review: ReviewState) -> some View {
        let model = state.file.document
        let tasks = model.flatMap { page(in: $0, review: review) }.map { outstandingTasks(of: $0) } ?? []
        ForEach(tasks) { task in
            Text(task.text.isEmpty ? " " : task.text)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        }
        Button("I've read them") {
            document.performReview(.read)
        }
        .buttonStyle(.borderedProminent)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func pageLines(_ review: ReviewState) -> some View {
        if let model = state.file.document, let page = page(in: model, review: review) {
            ForEach(directChildren(of: page)) { block in
                row(block, review: review)
            }
        }
    }

    private func page(in model: StandOutCore.Document, review: ReviewState) -> Project? {
        let notebook: Project?
        if let id = review.notebookID, let match = notebooks(in: model).first(where: { $0.id == id }) {
            notebook = match
        } else {
            notebook = notebooks(in: model).first { $0.name == review.notebookName }
        }
        guard let notebook else { return nil }
        let found = pages(of: notebook)
        guard found.indices.contains(review.pageIndex) else { return nil }
        return found[review.pageIndex]
    }

    private func directChildren(of page: Project) -> [Block] {
        page.children.filter { block in
            if case .blank = block { return false }
            return true
        }
    }

    @ViewBuilder
    private func row(_ block: Block, review: ReviewState) -> some View {
        switch block {
        case .blank:
            EmptyView()
        case .project(let project):
            Text(project.name.isEmpty ? " " : project.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        case .note(let note):
            Text(note.text.isEmpty ? " " : note.text)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
        case .task(let task):
            taskRow(task, review: review)
        }
    }

    private func taskRow(_ task: Task, review: ReviewState) -> some View {
        let outstandingIndex = review.taskIDs.firstIndex(of: task.id)
        let isCurrent = outstandingIndex == review.currentIndex && review.taskIDs.indices.contains(review.currentIndex)
        let passed = outstandingIndex.map { review.passed.contains($0) } ?? false
        let dismissed = hasTag(task.tags, "dismissed")
        let done = hasTag(task.tags, "done")
        let dimmed = dismissed || passed
        let open = isCurrent && (review.phase == .working || review.phase == .rephrase)

        return VStack(alignment: .leading, spacing: 8) {
            Text(task.text.isEmpty ? " " : task.text)
                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                .strikethrough(done)
                .foregroundStyle(dimmed ? .tertiary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if open {
                ForEach(detailLines(of: task)) { line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if review.phase == .lap && isCurrent {
                HStack(spacing: 8) {
                    Button("This stands out") {
                        document.performReview(.standsOut)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Keep going") {
                        document.performReview(.keepGoing)
                    }
                    .buttonStyle(.bordered)
                }
            }
            if review.phase == .working && isCurrent {
                TextField(text: $state.note, prompt: Text("Add a note…")) {
                    Text("Add a note…")
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit(submitNote)
                HStack(spacing: 8) {
                    Button("Done") {
                        document.performReview(.done)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Done for now") {
                        doneForNow(task)
                    }
                    .buttonStyle(.bordered)
                }
            }
            if review.phase == .rephrase && isCurrent {
                TextField(text: $state.rephrase) {
                    Text("Rephrase")
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    document.performReview(.confirmRephrase(state.rephrase))
                }
                HStack(spacing: 8) {
                    Button("Confirm") {
                        document.performReview(.confirmRephrase(state.rephrase))
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Cancel") {
                        document.performReview(.cancelRephrase)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .background(alignment: .leading) {
            Rectangle()
                .fill(isCurrent ? Color.accentColor : Color.clear)
                .frame(width: 3)
        }
    }

    private func detailLines(of task: Task) -> [DetailLine] {
        task.children.compactMap { child in
            switch child {
            case .note(let note):
                return DetailLine(id: note.id, text: note.text)
            case .task(let subtask):
                return DetailLine(id: subtask.id, text: subtask.text)
            default:
                return nil
            }
        }
    }

    private func doneForNow(_ task: Task) {
        state.rephrase = task.text
        document.performReview(.beginRephrase)
    }

    private func submitNote() {
        let text = state.note
        document.performReview(.addNote(text))
        state.note = ""
    }

    private func submitCapture() {
        let text = state.capture
        document.performReview(.capture(text))
        state.capture = ""
    }
}

private struct DetailLine: Identifiable {
    let id: UUID
    let text: String
}
