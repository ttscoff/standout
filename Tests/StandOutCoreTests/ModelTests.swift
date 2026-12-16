import Testing
@testable import StandOutCore

private func lines(_ rows: [String]) -> String {
    rows.joined(separator: "\n") + "\n"
}

func opened(_ text: String) throws -> Document {
    try #require(openFile(text).document)
}

@Test func repairMovesAnOrphanAddsAnOpenPageAndClearsTheExtraOpen() throws {
    let orphan = try opened(lines([
        "Home:",
        "\t- Orphan",
        "\tPage 1:",
        "\t\t- Stay"
    ]))
    let home = try #require(notebooks(in: orphan).first)
    let repairedPages = pages(of: home)
    #expect(repairedPages.map(\.name) == ["Page 1", "Page 2"])
    #expect(hasTag(repairedPages[1].tags, "open"))
    #expect(directTasks(of: repairedPages[1]).map(\.text) == ["Orphan"])
    #expect(directTasks(of: repairedPages[0]).map(\.text) == ["Stay"])

    let missing = try opened(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Stay"
    ]))
    let missingPages = pages(of: try #require(notebooks(in: missing).first))
    #expect(missingPages.map(\.name) == ["Page 1", "Page 2"])
    #expect(!hasTag(missingPages[0].tags, "open"))
    #expect(hasTag(missingPages[1].tags, "open"))

    let doubled = try opened(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- First",
        "\tPage 2 @open:",
        "\t\t- Second"
    ]))
    let doubledPages = pages(of: try #require(notebooks(in: doubled).first))
    #expect(!hasTag(doubledPages[0].tags, "open"))
    #expect(hasTag(doubledPages[1].tags, "open"))
    #expect(directTasks(of: doubledPages[0]).map(\.text) == ["First"])
}

@Test func openLeavesASpaceIndentedFileRaw() {
    let text = "Home:\n    - Alpha\n"
    let file = openFile(text)
    #expect(writeBack(file) == nil)
    if case .raw(let raw) = file.body {
        #expect(raw == text)
    } else {
        Issue.record("expected raw text")
    }
}
