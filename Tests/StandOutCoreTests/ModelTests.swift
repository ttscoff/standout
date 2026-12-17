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

@Test func doneStaysOnItsPageAndReenterAppendsANewLine() throws {
    var document = try opened(lines([
        "Home:",
        "\tPage 1 @dismissed(2026-12-16):",
        "\t\t- Old wording @dismissed(2026-12-16)",
        "\tPage 2 @open:"
    ]))
    let old = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    document = markDone(taskID: old.id, today: "2026-12-16", in: document)
    document = reenter("New wording", notebook: "Home", today: "2026-12-16", in: document)
    let text = serialize(document)
    #expect(text.contains("\t\t- Old wording @dismissed(2026-12-16) @done(2026-12-16)"))
    #expect(text.contains("\t\t- New wording @added(2026-12-16)"))
    let homePages = pages(of: notebooks(in: document)[0])
    #expect(directTasks(of: homePages[0]).map(\.text) == ["Old wording"])
    #expect(directTasks(of: homePages[1]).map(\.text) == ["New wording"])
}

@Test func returnInsertsASiblingAndPasteDoesNotStampAdded() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let inserted = insertSibling(after: alpha.id, today: "2026-12-16", in: document)
    document = inserted.document
    #expect(serialize(document).contains("- Alpha\n\t\t- @added(2026-12-16)"))
    document = paste("- Beta @waiting(Dana)\nA note", after: alpha.id, in: document)
    let text = serialize(document)
    #expect(text.contains("- Beta @waiting(Dana)"))
    #expect(text.contains("\t\tA note"))
    #expect(!text.contains("Beta @waiting(Dana) @added"))
}

@Test func deleteAndNoteAndRename() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t- Beta"]))
    let home = notebooks(in: document)[0]
    let alpha = directTasks(of: pages(of: home)[0])[0]
    document = addNote("A detail", to: alpha.id, in: document)
    #expect(serialize(document).contains("\t\t\tA detail"))
    document = replaceTaskText("Alpha revised", taskID: alpha.id, in: document)
    document = replaceProjectName("House", id: home.id, in: document)
    #expect(serialize(document).contains("House:"))
    #expect(serialize(document).contains("- Alpha revised"))
    document = deleteBlock(id: alpha.id, in: document)
    #expect(!serialize(document).contains("Alpha"))
    #expect(serialize(document).contains("- Beta"))
}

@Test func addingNotebookTwiceNumbersTheSecondAndCaptureLandsThere() {
    var document = addNotebook(name: "Notebook", in: Document())
    document = addNotebook(name: "Notebook", in: document)
    #expect(notebooks(in: document).map(\.name) == ["Notebook", "Notebook 2"])
    document = capture("Hello", notebook: "Notebook 2", today: "2026-12-16", in: document)
    let found = notebooks(in: document)
    let firstTasks = directTasks(of: pages(of: found[0])[0])
    let secondTasks = directTasks(of: pages(of: found[1])[0])
    #expect(firstTasks.isEmpty)
    #expect(secondTasks.map(\.text) == ["Hello"])

    let third = addNotebook(name: "Notebook", in: document)
    #expect(notebooks(in: third).map(\.name) == ["Notebook", "Notebook 2", "Notebook 3"])

    var work = addNotebook(name: "Work", in: Document())
    work = addNotebook(name: "Work", in: work)
    #expect(notebooks(in: work).map(\.name) == ["Work", "Work 2"])
}

@Test func renamingANotebookTakesTheNextFreeNumber() {
    var document = addNotebook(name: "Notebook", in: Document())
    document = addNotebook(name: "Elsewhere", in: document)
    let elsewhere = notebooks(in: document)[1]
    document = replaceProjectName("Notebook", id: elsewhere.id, in: document)
    #expect(notebooks(in: document).map(\.name) == ["Notebook", "Notebook 2"])
}

@Test func searchHidesNonMatchingIds() throws {
    let document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t- Beta"]))
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    let visible = try #require(visibleIDs(in: document, matching: "Beta"))
    #expect(!visible.contains(tasks[0].id))
    #expect(visible.contains(tasks[1].id))
    #expect(visibleIDs(in: document, matching: "  ") == nil)
}
