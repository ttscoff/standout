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

@Test func returnOnAFullPageMovesTheNewTaskToTheNextPage() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...30 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try opened(lines(rows))
    let last = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).last)
    let inserted = insertSibling(after: last.id, today: "2026-12-16", in: document)
    document = inserted.document
    let rolled = pages(of: try #require(notebooks(in: document).first))
    #expect(rolled.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(!hasTag(rolled[0].tags, "open"))
    #expect(hasTag(rolled[1].tags, "open"))
    #expect(directTasks(of: rolled[1]).map(\.id) == [inserted.taskID].compactMap { $0 })
    #expect(directTasks(of: rolled[1]).first?.tags == [Tag(name: "added", value: "2026-12-16")])
}

@Test func clickingABlankLineAppendsAnEmptyTask() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let page = pages(of: notebooks(in: document)[0])[0]
    let inserted = appendEmptyTask(on: page.id, today: "2026-12-18", in: document)
    document = inserted.document
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", ""])
    #expect(tasks.last?.id == inserted.taskID)
    #expect(tasks.last?.tags == [Tag(name: "added", value: "2026-12-18")])
    let again = appendEmptyTask(on: page.id, today: "2026-12-18", in: document)
    #expect(again.document == document)
    #expect(again.taskID == inserted.taskID)
}

@Test func clickingABlankLineOnAnEmptyPageStartsTheFirstLine() throws {
    let document = try opened(lines(["Home:", "\tPage 1 @open:"]))
    let page = pages(of: notebooks(in: document)[0])[0]
    let inserted = appendEmptyTask(on: page.id, today: "2026-12-18", in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: inserted.document)[0])[0])
    #expect(tasks.map(\.text) == [""])
    #expect(tasks.first?.tags == [Tag(name: "added", value: "2026-12-18")])
}

@Test func clickingABlankLineOnAFullPageRollsForward() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...30 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try opened(lines(rows))
    let page = pages(of: notebooks(in: document)[0])[0]
    let inserted = appendEmptyTask(on: page.id, today: "2026-12-18", in: document)
    document = inserted.document
    let rolled = pages(of: notebooks(in: document)[0])
    #expect(rolled.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(directTasks(of: rolled[1]).map(\.id) == [inserted.taskID].compactMap { $0 })
    #expect(hasTag(rolled[1].tags, "open"))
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

@Test func taskPaperPasteDropsTheLeadingDash() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    document = paste("- Milk @waiting(Dana)\n- Eggs\n", after: alpha.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Milk", "Eggs"])
    #expect(tasks[1].tags.contains { $0.name == "waiting" && $0.value == "Dana" })
    #expect(!serialize(document).contains("- - "))
}

@Test func taskPaperPasteKeepsAnIndentedNoteOnItsTask() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    document = paste("- Task 2\n\tThis is a quick note.\n- Next\n", after: alpha.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Task 2", "Next"])
    let note = try #require(tasks[1].children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    #expect(note.text == "This is a quick note.")
    #expect(serialize(document).contains("\t\t- Task 2\n\t\t\tThis is a quick note.\n"))
}

@Test func plainLinesPasteAsTasksAndDoneCanBeCleared() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let page = pages(of: notebooks(in: document)[0])[0]
    let alpha = try #require(directTasks(of: page).first)
    document = paste("Milk\nEggs", after: alpha.id, in: document)
    #expect(directTasks(of: pages(of: notebooks(in: document)[0])[0]).map(\.text) == ["Alpha", "Milk", "Eggs"])
    document = paste("Bread", onto: page.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Milk", "Eggs", "Bread"])
    document = markDone(taskID: tasks[1].id, today: "2026-12-19", in: document)
    #expect(hasTag(directTasks(of: pages(of: notebooks(in: document)[0])[0])[1].tags, "done"))
    document = clearDone(taskID: tasks[1].id, in: document)
    #expect(!hasTag(directTasks(of: pages(of: notebooks(in: document)[0])[0])[1].tags, "done"))
    let copied = copiedText(taskIDs: [tasks[1].id, tasks[2].id], in: document)
    #expect(copied == "- Milk\n- Eggs\n")
}

@Test func pasteBeyondThirtyTasksStartsTheNextPage() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...25 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try opened(lines(rows))
    let page = pages(of: notebooks(in: document)[0])[0]
    let pasted = (1...12).map { "- Pasted \($0)" }.joined(separator: "\n")
    document = paste(pasted, onto: page.id, in: document)
    let rolled = pages(of: notebooks(in: document)[0])
    #expect(rolled.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(directTasks(of: rolled[0]).last?.text == "Pasted 5")
    #expect(!hasTag(rolled[0].tags, "open"))
    #expect(directTasks(of: rolled[1]).map(\.text) == (6...12).map { "Pasted \($0)" })
    #expect(hasTag(rolled[1].tags, "open"))
}

@Test func pasteAfterATaskSpillsAcrossAsManyPagesAsNeeded() throws {
    let rows = ["Home:", "\tPage 1 @open:", "\t\t- Alpha"]
    var document = try opened(lines(rows))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let pasted = (1...65).map { "- Pasted \($0)" }.joined(separator: "\n")
    document = paste(pasted, after: alpha.id, in: document)
    let rolled = pages(of: notebooks(in: document)[0])
    #expect(rolled.count == 3)
    #expect(rolled.map { directTasks(of: $0).count } == [30, 30, 6])
    #expect(directTasks(of: rolled[0]).first?.text == "Alpha")
    #expect(directTasks(of: rolled[1]).first?.text == "Pasted 30")
    #expect(directTasks(of: rolled[2]).map(\.text) == (60...65).map { "Pasted \($0)" })
    #expect(!hasTag(rolled[0].tags, "open"))
    #expect(!hasTag(rolled[1].tags, "open"))
    #expect(hasTag(rolled[2].tags, "open"))
}

@Test func pasteOverflowMovesAheadOfTasksAlreadyOnTheNextPage() throws {
    var rows = ["Home:", "\tPage 1:"]
    for number in 1...28 {
        rows.append("\t\t- Task \(number)")
    }
    rows.append("\tPage 2 @open:")
    rows.append("\t\t- Later")
    var document = try opened(lines(rows))
    let page = pages(of: notebooks(in: document)[0])[0]
    document = paste("One\nTwo\nThree\nFour\nFive", onto: page.id, in: document)
    let rolled = pages(of: notebooks(in: document)[0])
    #expect(rolled.count == 2)
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(directTasks(of: rolled[0]).suffix(2).map(\.text) == ["One", "Two"])
    #expect(directTasks(of: rolled[1]).map(\.text) == ["Three", "Four", "Five", "Later"])
    #expect(hasTag(rolled[1].tags, "open"))
}

@Test func pasteNotesStayWithTheirTaskAndDoNotCountTowardThirty() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...29 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try opened(lines(rows))
    let page = pages(of: notebooks(in: document)[0])[0]
    document = paste("- Pasted\n\tA note\n- Overflow", onto: page.id, in: document)
    let rolled = pages(of: notebooks(in: document)[0])
    #expect(rolled.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: rolled[0]).count == 30)
    #expect(directTasks(of: rolled[0]).last?.text == "Pasted")
    let note = try #require(directTasks(of: rolled[0]).last?.children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    #expect(note.text == "A note")
    #expect(directTasks(of: rolled[1]).map(\.text) == ["Overflow"])
    #expect(hasTag(rolled[1].tags, "open"))
}

@Test func pasteIntoABlankLineUsesThatLineForTheFirstItem() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let inserted = insertSibling(after: alpha.id, today: "2026-12-19", in: document)
    document = inserted.document
    let blank = try #require(inserted.taskID)
    document = paste("- Milk\n- Eggs\n", after: blank, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Milk", "Eggs"])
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

@Test func committingAnEmptyTaskRemovesTheLine() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t-"]))
    let blank = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).last)
    document = replaceTaskText("   ", taskID: blank.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha"])
}

@Test func removingEmptyTasksKeepsTheirNotes() throws {
    var document = try opened(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t-",
        "\t\t\tKeep this note",
        "\t\t- Beta"
    ]))
    document = removeEmptyTasks(in: document)
    let page = pages(of: notebooks(in: document)[0])[0]
    #expect(directTasks(of: page).map(\.text) == ["Alpha", "Beta"])
    #expect(serialize(document).contains("\t\tKeep this note"))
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

@Test func tabConvertsATaskIntoANoteUnderThePreviousTask() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t- Beta"]))
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    let converted = convertTaskToNote(tasks[1].id, in: document)
    document = converted.document
    #expect(serialize(document).contains("\t\t- Alpha\n\t\t\tBeta\n"))
    #expect(directTasks(of: pages(of: notebooks(in: document)[0])[0]).map(\.text) == ["Alpha"])
    #expect(converted.noteID == tasks[1].id)
    #expect(converted.parentID == tasks[0].id)
}

@Test func tabOnTheFirstTaskMakesAPageNote() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let converted = convertTaskToNote(alpha.id, in: document)
    document = converted.document
    #expect(serialize(document).contains("\t\tAlpha\n"))
    #expect(directTasks(of: pages(of: notebooks(in: document)[0])[0]).isEmpty)
    #expect(converted.parentID == pages(of: notebooks(in: document)[0])[0].id)
}

@Test func tabMovesATaskNotesOntoThePreviousTask() throws {
    var document = try opened(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\t\t\tA detail"
    ]))
    let beta = directTasks(of: pages(of: notebooks(in: document)[0])[0])[1]
    document = convertTaskToNote(beta.id, in: document).document
    #expect(serialize(document).contains("\t\t- Alpha\n\t\t\tBeta\n\t\t\tA detail\n"))
}

@Test func shiftTabConvertsANoteBackIntoATask() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t\tBeta"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let note = try #require(alpha.children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    let converted = convertNoteToTask(note.id, today: "2026-12-20", in: document)
    document = converted.document
    #expect(directTasks(of: pages(of: notebooks(in: document)[0])[0]).map(\.text) == ["Alpha", "Beta"])
    #expect(converted.taskID == note.id)
}

@Test func emptyTaskNoteBelongsToThePreviousTask() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t- Bravo"]))
    let bravo = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).last)
    let inserted = insertSibling(after: bravo.id, today: "2026-12-20", in: document)
    document = inserted.document
    let emptyID = try #require(inserted.taskID)
    let parent = try #require(noteParent(forTask: emptyID, in: document))
    #expect(parent.id == bravo.id)
    #expect(parent.depth == 3)
    document = deleteBlock(id: emptyID, in: document)
    #expect(noteParent(forTask: emptyID, in: document) == nil)
}

@Test func editingANoteRewritesThatLine() throws {
    var document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha", "\t\t\tOld"]))
    let alpha = try #require(directTasks(of: pages(of: notebooks(in: document)[0])[0]).first)
    let note = try #require(alpha.children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    document = replaceNoteText("New detail", noteID: note.id, in: document)
    #expect(serialize(document).contains("\t\t\tNew detail\n"))
    #expect(!serialize(document).contains("Old"))
}
