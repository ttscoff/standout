import SwiftUI
import StandOutCore

struct ReviewView: View {
    let document: StandOutDocument
    @ObservedObject private var state: EditorState
    @Namespace private var cards
    @State private var hoveredTask: UUID?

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
        ZStack {
            reviewBackground
            VStack(spacing: 0) {
                phase(review)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                captureBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            if review.phase == .working {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back") {
                        leaveTask()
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
                    perform(.end)
                }
            }
        }
    }

    private var reviewBackground: some View {
        WoodBackground()
            .ignoresSafeArea()
    }

    @ViewBuilder
    private func phase(_ review: ReviewState) -> some View {
        switch review.phase {
        case .clear:
            clearState
        case .list, .quickRead, .lap:
            taskList(review)
        case .working:
            taskScreen(review)
        case .rephrase:
            rephraseScreen(review)
        }
    }

    private var clearState: some View {
        VStack {
            Text("The list is clear.")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(ReviewGlass.ink)
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
                .modifier(GlassPanel(tint: ReviewGlass.tint))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toolbarTitle(_ review: ReviewState) -> String {
        if review.pageName.isEmpty { return review.notebookName }
        return "\(review.notebookName) · \(review.pageName)"
    }

    private func taskList(_ review: ReviewState) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    if let model = state.file.document, let page = page(in: model, review: review) {
                        ForEach(directTasks(of: page)) { task in
                            taskCard(task, review: review)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollContentBackground(.hidden)
            .scrollClipDisabled()
            Button {
                document.performReview(.nothingStandsOut)
            } label: {
                VStack(spacing: 2) {
                    Text("Nothing stands out")
                        .font(.system(size: 15, weight: .medium))
                    if let model = state.file.document {
                        let count = tasksDismissedByNothingStandsOut(in: model, state: review)
                        if count > 0 {
                            Text(count == 1 ? "1 task will be dismissed" : "\(count) tasks will be dismissed")
                                .font(.system(size: 12))
                        }
                    }
                }
                .foregroundStyle(ReviewGlass.ink.opacity(0.72))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 28)
                    .background {
                        Capsule(style: .continuous)
                            .fill(.regularMaterial)
                            .overlay {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.55))
                            }
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                            }
                    }
                    .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 28)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private func taskCard(_ task: Task, review: ReviewState) -> some View {
        let done = hasTag(task.tags, "done")
        let dismissed = hasTag(task.tags, "dismissed")
        let openable = !done && !dismissed
        let lifted = openable && hoveredTask == task.id
        let card = taskBody(task, done: done, dismissed: dismissed, prominent: false)
            .modifier(GlassPanel(tint: done ? ReviewGlass.quiet : ReviewGlass.tint, lifted: lifted))
            .opacity(done ? 0.68 : 1)
            .scaleEffect(lifted ? 1.03 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: lifted)
            .matchedGeometryEffect(id: task.id, in: cards)
        if openable {
            Button {
                choose(task.id)
            } label: {
                card
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovering in
                hoveredTask = hovering ? task.id : (hoveredTask == task.id ? nil : hoveredTask)
            }
        } else {
            card
        }
    }

    private func taskBody(_ task: Task, done: Bool, dismissed: Bool, prominent: Bool) -> some View {
        VStack(alignment: .leading, spacing: prominent ? 10 : 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if dismissed {
                    Circle()
                        .fill(Color(red: 0.93, green: 0.45, blue: 0.08))
                        .frame(width: 8, height: 8)
                        .accessibilityLabel("Dismissed")
                }
                Text(task.text.isEmpty ? " " : task.text)
                    .font(.system(size: prominent ? 26 : 16, weight: prominent ? .semibold : .medium))
                    .foregroundStyle(ReviewGlass.ink)
                    .strikethrough(done)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if prominent {
                ForEach(detailLines(of: task)) { line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(.system(size: 15))
                        .foregroundStyle(ReviewGlass.ink.opacity(0.62))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func taskScreen(_ review: ReviewState) -> some View {
        stage {
            if let task = openTask(review) {
                taskBody(task, done: false, dismissed: false, prominent: true)
                    .modifier(GlassPanel(tint: ReviewGlass.tint, lifted: true))
                    .matchedGeometryEffect(id: task.id, in: cards)
                noteField
                actionButtons(task)
            }
        }
    }

    private func rephraseScreen(_ review: ReviewState) -> some View {
        stage {
            if let task = openTask(review) {
                taskBody(task, done: false, dismissed: false, prominent: true)
                    .modifier(GlassPanel(tint: ReviewGlass.tint, lifted: true))
                    .matchedGeometryEffect(id: task.id, in: cards)
            }
            glassField(text: $state.rephrase, prompt: "Rephrase") {
                confirmDoneForNow()
            }
            noteField
            HStack(spacing: 12) {
                ReviewActionButton(title: "Confirm", prominent: true) {
                    confirmDoneForNow()
                }
                ReviewActionButton(title: "Cancel", prominent: false) {
                    document.performReview(.cancelRephrase)
                }
            }
        }
    }

    private func stage<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content()
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        .scrollClipDisabled()
    }

    private var noteField: some View {
        glassField(text: $state.note, prompt: "Add a note…", submit: submitNote)
    }

    private func actionButtons(_ task: Task) -> some View {
        HStack(spacing: 12) {
            ReviewActionButton(title: "Done", prominent: true) {
                perform(.done)
            }
            ReviewActionButton(title: "Done for now", prominent: false) {
                state.rephrase = task.text
                document.performReview(.beginRephrase)
            }
        }
    }

    private func glassField(text: Binding<String>, prompt: String, submit: @escaping () -> Void) -> some View {
        TextField(text: text, prompt: Text(prompt).foregroundStyle(ReviewGlass.ink.opacity(0.45))) {
            Text(prompt)
        }
        .textFieldStyle(.plain)
        .font(.system(size: 16))
        .foregroundStyle(ReviewGlass.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.55))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                }
        }
        .onSubmit(submit)
    }

    private var captureBar: some View {
        glassField(text: $state.capture, prompt: "Add to the list…", submit: submitCapture)
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
    }

    private func choose(_ id: UUID) {
        hoveredTask = nil
        withAnimation(.spring(response: 0.48, dampingFraction: 0.84)) {
            document.performReview(.open(id))
        }
    }

    private func leaveTask() {
        withAnimation(.spring(response: 0.48, dampingFraction: 0.84)) {
            perform(.back)
        }
    }

    private func perform(_ action: ReviewAction) {
        let typed = state.note
        state.note = ""
        for step in reviewActions(saving: typed, before: action) {
            document.performReview(step)
        }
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

    private func confirmDoneForNow() {
        let note = state.note
        state.note = ""
        document.performReview(.confirmRephrase(state.rephrase, note: note))
    }

    private func submitNote() {
        if state.review?.phase == .rephrase { return }
        perform(.addNote(state.note))
    }

    private func submitCapture() {
        let text = state.capture
        document.performReview(.capture(text))
        state.capture = ""
    }
}

private enum ReviewGlass {
    static let ink = Color(red: 0.13, green: 0.16, blue: 0.22)
    static let tint = Color(red: 0.45, green: 0.62, blue: 0.92).opacity(0.20)
    static let quiet = Color.white.opacity(0.28)
}

private struct GlassPanel: ViewModifier {
    var tint: Color
    var lifted = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.52))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(tint)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    }
            }
            .shadow(color: .black.opacity(lifted ? 0.16 : 0.08), radius: lifted ? 18 : 10, y: lifted ? 10 : 5)
    }
}

private struct ReviewActionButton: View {
    var title: String
    var prominent: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : ReviewGlass.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(prominent
                            ? AnyShapeStyle(Color(red: 0.27, green: 0.45, blue: 0.86))
                            : AnyShapeStyle(.regularMaterial))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(prominent ? 0 : 0.50))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(prominent ? 0 : 0.45), lineWidth: 1)
                        }
                }
        }
        .buttonStyle(.plain)
    }
}

private struct DetailLine: Identifiable {
    let id: UUID
    let text: String
}
