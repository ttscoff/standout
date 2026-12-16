import SwiftUI
import StandOutCore

struct EditorView: View {
    @ObservedObject var state: EditorState

    init(document: StandOutDocument) {
        _state = ObservedObject(wrappedValue: document.state)
    }

    var body: some View {
        Group {
            if state.file.document == nil {
                Text("This file isn't TaskPaper, so StandOut won't change it.")
                    .padding()
            } else if let document = state.file.document {
                Text(serialize(document))
                    .font(.system(.body, design: .monospaced))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding()
            }
        }
    }
}
