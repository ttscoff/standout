import Foundation

public struct Tag: Equatable, Hashable {
    public var name: String
    public var value: String?

    public init(name: String, value: String? = nil) {
        self.name = name
        self.value = value
    }
}

public struct Note: Equatable, Identifiable {
    public var id: UUID
    public var text: String
    public var tags: [Tag]

    public init(id: UUID = UUID(), text: String, tags: [Tag] = []) {
        self.id = id
        self.text = text
        self.tags = tags
    }
}

public struct Task: Equatable, Identifiable {
    public var id: UUID
    public var text: String
    public var tags: [Tag]
    public var children: [Block]

    public init(id: UUID = UUID(), text: String, tags: [Tag] = [], children: [Block] = []) {
        self.id = id
        self.text = text
        self.tags = tags
        self.children = children
    }
}

public struct Project: Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var tags: [Tag]
    public var children: [Block]

    public init(id: UUID = UUID(), name: String, tags: [Tag] = [], children: [Block] = []) {
        self.id = id
        self.name = name
        self.tags = tags
        self.children = children
    }
}

public enum Block: Equatable, Identifiable {
    case blank(UUID)
    case project(Project)
    case task(Task)
    case note(Note)

    public var id: UUID {
        switch self {
        case .blank(let id): return id
        case .project(let project): return project.id
        case .task(let task): return task.id
        case .note(let note): return note.id
        }
    }
}

public struct Document: Equatable {
    public var blocks: [Block]

    public init(blocks: [Block] = []) {
        self.blocks = blocks
    }
}

public enum FileBody: Equatable {
    case taskpaper(Document)
    case raw(String)
}

public struct OpenedFile: Equatable {
    public var body: FileBody

    public init(body: FileBody) {
        self.body = body
    }

    public var document: Document? {
        if case .taskpaper(let document) = body { return document }
        return nil
    }
}

public let newDocumentText = "List:\n\tPage 1 @open:\n"
public let openPageLimit = 30

public func hasTag(_ tags: [Tag], _ name: String) -> Bool {
    tags.contains { $0.name == name }
}

func serializeTag(_ tag: Tag) -> String {
    if let value = tag.value {
        return "@\(tag.name)(\(value))"
    }
    return "@\(tag.name)"
}

func joinedLine(_ text: String, tags: [Tag]) -> String {
    let rendered = tags.map(serializeTag).joined(separator: " ")
    if rendered.isEmpty { return text }
    if text.isEmpty { return rendered }
    return text + " " + rendered
}

func taskLine(_ task: Task) -> String {
    joinedLine(task.text, tags: task.tags)
}

private let tagExpression: NSRegularExpression = {
    let pattern = #"(?:^|[ \t])@([A-Za-z0-9_-]+)(?:\(([^)]*)\))?"#
    return try! NSRegularExpression(pattern: pattern)
}()

func splitTags(from content: String) -> (text: String, tags: [Tag]) {
    let ns = content as NSString
    let range = NSRange(location: 0, length: ns.length)
    let matches = tagExpression.matches(in: content, range: range)
    var tags: [Tag] = []
    for match in matches {
        let name = ns.substring(with: match.range(at: 1))
        let valueRange = match.range(at: 2)
        let value = valueRange.location == NSNotFound ? nil : ns.substring(with: valueRange)
        tags.append(Tag(name: name, value: value))
    }
    let stripped = tagExpression.stringByReplacingMatches(
        in: content,
        range: range,
        withTemplate: ""
    )
    return (stripped.trimmingCharacters(in: .whitespaces), tags)
}

func block(from content: String) -> Block {
    let (text, tags) = splitTags(from: content)
    if text == "-" || text.hasPrefix("- ") {
        let body = text == "-" ? "" : String(text.dropFirst(2))
        return .task(Task(text: body, tags: tags))
    }
    if text.hasSuffix(":") {
        let name = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        return .project(Project(name: name, tags: tags))
    }
    return .note(Note(text: text, tags: tags))
}

private enum LineKind {
    case blank
    case illegal
    case content(indent: Int, text: String)
}

private func classify(_ line: String) -> LineKind {
    if line.isEmpty { return .blank }
    var index = line.startIndex
    while index < line.endIndex {
        let character = line[index]
        if character == "\t" {
            index = line.index(after: index)
            continue
        }
        if character == " " {
            let rest = line[index...]
            if rest.allSatisfy({ $0 == " " || $0 == "\t" }) { return .blank }
            return .illegal
        }
        break
    }
    if index == line.endIndex { return .blank }
    let indent = line.distance(from: line.startIndex, to: index)
    return .content(indent: indent, text: String(line[index...]))
}

private struct OpenNode {
    var indent: Int
    var block: Block
    var children: [Block]
}

private func finish(_ node: OpenNode) -> Block {
    switch node.block {
    case .project(var project):
        project.children = node.children
        return .project(project)
    case .task(var task):
        task.children = node.children
        return .task(task)
    default:
        return node.block
    }
}

public func parseTaskPaper(_ text: String) -> OpenedFile {
    let normalized = text
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
    var rows = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if rows.last == "" { rows.removeLast() }

    var root: [Block] = []
    var stack: [OpenNode] = []
    var pendingBlanks = 0

    func close(downTo indent: Int) {
        while let last = stack.last, last.indent >= indent {
            stack.removeLast()
            let finished = finish(last)
            if stack.isEmpty {
                root.append(finished)
            } else {
                stack[stack.count - 1].children.append(finished)
            }
        }
    }

    func flushBlanks() {
        guard pendingBlanks > 0 else { return }
        let blanks = (0..<pendingBlanks).map { _ in Block.blank(UUID()) }
        pendingBlanks = 0
        if stack.isEmpty {
            root.append(contentsOf: blanks)
        } else {
            stack[stack.count - 1].children.append(contentsOf: blanks)
        }
    }

    for row in rows {
        switch classify(row) {
        case .illegal:
            return OpenedFile(body: .raw(text))
        case .blank:
            pendingBlanks += 1
        case .content(let indent, let content):
            close(downTo: indent)
            flushBlanks()
            let parsed = block(from: content)
            switch parsed {
            case .project, .task:
                stack.append(OpenNode(indent: indent, block: parsed, children: []))
            default:
                if stack.isEmpty {
                    root.append(parsed)
                } else {
                    stack[stack.count - 1].children.append(parsed)
                }
            }
        }
    }
    close(downTo: 0)
    flushBlanks()
    return OpenedFile(body: .taskpaper(Document(blocks: root)))
}

public func serialize(_ document: Document) -> String {
    let rows = serializeBlocks(document.blocks, indent: 0)
    if rows.isEmpty { return "" }
    return rows.joined(separator: "\n") + "\n"
}

private func serializeBlocks(_ blocks: [Block], indent: Int) -> [String] {
    let pad = String(repeating: "\t", count: indent)
    var rows: [String] = []
    for block in blocks {
        switch block {
        case .blank:
            rows.append("")
        case .note(let note):
            rows.append(pad + joinedLine(note.text, tags: note.tags))
        case .task(let task):
            rows.append(pad + "- " + taskLine(task))
            rows.append(contentsOf: serializeBlocks(task.children, indent: indent + 1))
        case .project(let project):
            rows.append(pad + joinedLine(project.name, tags: project.tags) + ":")
            rows.append(contentsOf: serializeBlocks(project.children, indent: indent + 1))
        }
    }
    return rows
}

public func writeBack(_ file: OpenedFile) -> String? {
    guard let document = file.document else { return nil }
    return serialize(document)
}

public func openFile(_ text: String) -> OpenedFile {
    let parsed = parseTaskPaper(text)
    guard let document = parsed.document else { return parsed }
    return OpenedFile(body: .taskpaper(repair(document)))
}
