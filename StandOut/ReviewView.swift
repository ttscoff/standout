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
            switch review.phase {
            case .clear:
                Text("The list is clear.")
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(12)
            case .list, .quickRead, .lap:
                taskList(review)
                Button("Nothing stands out") {
                    document.performReview(.nothingStandsOut)
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            case .working:
                taskScreen(review)
            case .rephrase:
                rephraseScreen(review)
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
            if review.phase == .working {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") {
                        document.performReview(.back)
                    }
                }
            }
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
    private func taskList(_ review: ReviewState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let model = state.file.document, let page = page(in: model, review: review) {
                    ForEach(directTasks(of: page)) { task in
                        taskRow(task, review: review)
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func taskRow(_ task: Task, review: ReviewState) -> some View {
        let done = hasTag(task.tags, "done")
        let dismissed = hasTag(task.tags, "dismissed")
        let title = Text(task.text.isEmpty ? " " : task.text)
            .font(.system(size: 13))
            .strikethrough(done)
            .foregroundStyle(dismissed ? .tertiary : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
        if done || dismissed {
            title
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
        } else {
            Button {
                document.performReview(.open(task.id))
            } label: {
                title
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func taskScreen(_ review: ReviewState) -> some View {
        if let task = openTask(review) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(task.text.isEmpty ? " " : task.text)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(detailLines(of: task)) { line in
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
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
                            state.rephrase = task.text
                            document.performReview(.beginRephrase)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func rephraseScreen(_ review: ReviewState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let task = openTask(review) {
                Text(task.text.isEmpty ? " " : task.text)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func openTask(_ review: ReviewState) -> Task? {
        guard let model = state.file.document,
              review.taskIDs.indices.contains(review.currentIndex) else { return nil }
        return StandOutCore.task(id: review.taskIDs[review.currentIndex], in: model)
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
