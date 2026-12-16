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

@Test func openPageKeepsTheThirtiethTaskThenRolls() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:"]))
    for number in 1...30 {
        document = capture("Task \(number)", notebook: "Home", today: "2026-12-16", in: document)
    }
    let home = try #require(notebooks(in: document).first)
    #expect(pages(of: home).count == 1)
    #expect(!hasTag(pages(of: home)[0].tags, "open"))
    #expect(directTasks(of: pages(of: home)[0]).count == 30)
    #expect(directTasks(of: pages(of: home)[0]).last?.text == "Task 30")
    #expect(directTasks(of: pages(of: home)[0]).last?.tags == [Tag(name: "added", value: "2026-12-16")])

    document = capture("Task 31", notebook: "Home", today: "2026-12-16", in: document)
    let rolled = pages(of: try #require(notebooks(in: document).first))
    #expect(rolled.map(\.name) == ["Page 1", "Page 2"])
    #expect(!hasTag(rolled[0].tags, "open"))
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(hasTag(rolled[1].tags, "open"))
    #expect(directTasks(of: rolled[1]).map(\.text) == ["Task 31"])
}

@Test func startingAPageEarlyClosesTheOpenPage() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    document = startNewPage(notebook: "Home", in: document)
    let homePages = pages(of: try #require(notebooks(in: document).first))
    #expect(homePages.map(\.name) == ["Page 1", "Page 2"])
    #expect(!hasTag(homePages[0].tags, "open"))
    #expect(directTasks(of: homePages[0]).map(\.text) == ["Alpha"])
    #expect(hasTag(homePages[1].tags, "open"))
    #expect(directTasks(of: homePages[1]).isEmpty)
}

@Test func captureIgnoresBlankText() throws {
    let document = try opened(newDocumentText)
    let again = capture("   ", notebook: "List", today: "2026-12-16", in: document)
    #expect(serialize(again) == newDocumentText)
}
