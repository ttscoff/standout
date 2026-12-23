import Foundation
import Testing
@testable import StandOutCore

struct Harness {
    var document: Document
    var state: ReviewState
    var ended = false
}

private func lines(_ rows: [String]) -> String {
    rows.joined(separator: "\n") + "\n"
}

func beginReview(_ text: String) throws -> Harness {
    let document = try opened(text)
    return Harness(
        document: document,
        state: startReview(document: document, notebookName: nil, stored: nil)
    )
}

func act(_ harness: inout Harness, _ action: ReviewAction, today: String = "2026-12-16") {
    let update = applyReview(action, to: harness.document, state: harness.state, today: today)
    harness.document = update.document
    harness.state = update.state
    harness.ended = update.ended
}

@Test func arrivalIsAListOfTheFirstActivePage() throws {
    let harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 1")
    #expect(harness.state.lines == ["Alpha"])
    #expect(harness.state.finishedSomething == false)
}

@Test func clickingAnOutstandingTaskOpensItAndADoneTaskDoesNot() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta @done(2026-12-15)"
    ]))
    let alpha = harness.state.taskIDs[0]
    let beta = directTasks(of: pages(of: notebooks(in: harness.document)[0])[0])[1].id
    act(&harness, .open(beta))
    #expect(harness.state.phase == .list)
    act(&harness, .open(alpha))
    #expect(harness.state.phase == .working)
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
}

@Test func backLeavesTheTaskOutstandingOnTheFirstLook() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    let alpha = harness.state.taskIDs[0]
    act(&harness, .open(alpha))
    act(&harness, .back)
    #expect(harness.state.phase == .list)
    #expect(harness.state.finishedSomething == false)
    #expect(!serialize(harness.document).contains("@done"))
    act(&harness, .nothingStandsOut)
    #expect(harness.state.pageName == "Page 2")
    #expect(serialize(harness.document).contains("Page 1 @dismissed(2026-12-16):"))
    #expect(serialize(harness.document).contains("- Alpha @dismissed(2026-12-16)"))
}

@Test func nothingStandsOutReportsHowManyTasksItWouldDismiss() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Done already @done",
        "\t\t- Beta",
        "\t\t- Old @dismissed(2026-12-01)",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    #expect(tasksDismissedByNothingStandsOut(in: harness.document, state: harness.state) == 2)
    act(&harness, .nothingStandsOut)
    #expect(tasksDismissedByNothingStandsOut(in: harness.document, state: harness.state) == 0)
    #expect(harness.state.pageName == "Page 2")
}

@Test func nothingStandsOutReportsNoDismissalsAfterWork() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .done)
    #expect(harness.state.finishedSomething == true)
    #expect(tasksDismissedByNothingStandsOut(in: harness.document, state: harness.state) == 0)
}

@Test func nothingStandsOutDismissesAClosedPageAndLeavesTheOpenPage() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .nothingStandsOut)
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 2")
    #expect(harness.state.finishedSomething == false)
    let text = serialize(harness.document)
    #expect(text.contains("Page 1 @dismissed(2026-12-16):"))
    #expect(text.contains("- Alpha @dismissed(2026-12-16)"))
    #expect(text.contains("- Beta @dismissed(2026-12-16)"))
    #expect(text.contains("Page 2 @open:"))
    act(&harness, .nothingStandsOut)
    #expect(harness.ended)
    #expect(!serialize(harness.document).contains("Page 2 @dismissed"))
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[1].tags, "open"))
}

@Test func nothingStandsOutAfterWorkLeavesThePageActive() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .done)
    #expect(harness.state.phase == .list)
    #expect(harness.state.finishedSomething == true)
    #expect(harness.state.pageName == "Page 1")
    #expect(harness.state.lines == ["Beta"])
    act(&harness, .nothingStandsOut)
    #expect(harness.state.pageName == "Page 2")
    let page = pages(of: notebooks(in: harness.document)[0])[0]
    #expect(!hasTag(page.tags, "dismissed"))
    #expect(isActivePage(page))
    #expect(hasTag(directTasks(of: page)[0].tags, "done"))
}

@Test func subtasksAreNotTasksYouCanOpen() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Parent",
        "\t\t\t- Child"
    ]))
    #expect(harness.state.lines == ["Parent"])
    act(&harness, .nothingStandsOut)
    #expect(harness.ended)
    #expect(!serialize(harness.document).contains("@dismissed"))
    #expect(serialize(harness.document).contains("- Parent"))
}

@Test func nothingStandsOutEndsReviewWhenTheOpenPageIsTheOnlyActivePage() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha"
    ]))
    act(&harness, .nothingStandsOut)
    #expect(harness.ended)
    let text = serialize(harness.document)
    #expect(text.contains("Page 1 @open:"))
    #expect(text.contains("- Alpha"))
    #expect(!text.contains("@dismissed"))
    #expect(!text.contains("@done"))
}

@Test func doneForNowWritesTheNewLineAndCancelReturnsToTheTask() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .beginRephrase)
    act(&harness, .cancelRephrase)
    #expect(harness.state.phase == .working)
    #expect(!serialize(harness.document).contains("@done"))
    act(&harness, .beginRephrase)
    act(&harness, .confirmRephrase("Alpha again", note: ""))
    #expect(harness.state.phase == .list)
    #expect(harness.state.finishedSomething == true)
    let text = serialize(harness.document)
    #expect(text.contains("- Alpha @done(2026-12-16)"))
    #expect(text.contains("- Alpha again @added(2026-12-16)"))
    let openPage = pages(of: notebooks(in: harness.document)[0])[1]
    #expect(directTasks(of: openPage).map(\.text) == ["Gamma", "Alpha again"])
}

@Test func doneForNowPutsAConfirmationNoteOnTheNewTask() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    #expect(reviewActions(saving: "Ask Dana", before: .beginRephrase) == [.beginRephrase])
    for action in reviewActions(saving: "Ask Dana", before: .beginRephrase) {
        act(&harness, action)
    }
    for action in reviewActions(saving: "Ask Dana", before: .confirmRephrase("Alpha again", note: "Ask Dana")) {
        act(&harness, action)
    }
    let original = try #require(directTasks(of: pages(of: notebooks(in: harness.document)[0])[0]).first)
    #expect(original.text == "Alpha")
    #expect(hasTag(original.tags, "done"))
    #expect(original.children.isEmpty)
    let rewritten = try #require(directTasks(of: pages(of: notebooks(in: harness.document)[0])[1]).last)
    #expect(rewritten.text == "Alpha again")
    let note = try #require(rewritten.children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    #expect(note.text == "Ask Dana")
}

@Test func emptyDoneForNowKeepsAConfirmationNoteOnTheOriginalTask() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .beginRephrase)
    act(&harness, .confirmRephrase("   ", note: "Ask Dana"))
    let original = try #require(directTasks(of: pages(of: notebooks(in: harness.document)[0])[0]).first)
    #expect(hasTag(original.tags, "done"))
    let note = try #require(original.children.compactMap { block -> Note? in
        if case .note(let note) = block { return note }
        return nil
    }.first)
    #expect(note.text == "Ask Dana")
    #expect(!serialize(harness.document).contains("@added"))
}

@Test func emptyDoneForNowAddsNothing() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .beginRephrase)
    act(&harness, .confirmRephrase("   ", note: ""))
    #expect(harness.state.phase == .list)
    let text = serialize(harness.document)
    #expect(text.contains("- Alpha @done(2026-12-16)"))
    #expect(!text.contains("@added"))
}

@Test func finishingTheLastTaskReturnsToTheList() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .done)
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 1")
    #expect(harness.state.lines.isEmpty)
    act(&harness, .nothingStandsOut)
    #expect(harness.state.pageName == "Page 2")
    #expect(!hasTag(pages(of: notebooks(in: harness.document)[0])[0].tags, "dismissed"))
}

@Test func afterTheLastActivePageTheSessionArrivesAtTheFirst() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\tPage 2:",
        "\t\t- Beta"
    ]))
    act(&harness, .nothingStandsOut)
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 2")
    act(&harness, .nothingStandsOut)
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 1")
    #expect(harness.state.finishedSomething == false)
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[0].tags, "open"))
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[1].tags, "dismissed"))
}

@Test func storedPlaceReopensTheTaskWhenTheLineStillMatches() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .open(harness.state.taskIDs[1]))
    let stored = harness.state
    let resumed = startReview(document: harness.document, notebookName: "Home", stored: stored)
    #expect(resumed.phase == .working)
    #expect(offeredLine(document: harness.document, state: resumed) == "Beta")

    let alpha = harness.state.taskIDs[0]
    let edited = replaceTaskText("Alpha edited", taskID: alpha, in: harness.document)
    let restarted = startReview(document: edited, notebookName: "Home", stored: stored)
    #expect(restarted.phase == .list)
    #expect(restarted.currentIndex == 0)
    #expect(restarted.lines != stored.lines)
}

@Test func anOlderPlaceLoadsOnTheList() throws {
    let json = """
    {"notebookName":"Home","pageIndex":0,"pageName":"Page 1","phase":"lap","taskIDs":[],"lines":["Alpha"],"currentIndex":1,"passed":[0],"lapStart":0,"finishedSomething":false}
    """
    let stored = try JSONDecoder().decode(ReviewState.self, from: Data(json.utf8))
    let document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let resumed = startReview(document: document, notebookName: "Home", stored: stored)
    #expect(resumed.phase == .list)
    #expect(resumed.lines == ["Alpha"])
    #expect(resumed.currentIndex == 0)
    #expect(resumed.passed.isEmpty)
}

@Test func searchDoesNotChangeTheOpenTask() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
    let visible = try #require(visibleIDs(in: harness.document, matching: "Beta"))
    #expect(!visible.contains(harness.state.taskIDs[harness.state.currentIndex]))
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
}

@Test func captureOnTheListStaysOnTheList() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha"
    ]))
    let page = harness.state.pageIndex
    act(&harness, .capture("Gamma"))
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageIndex == page)
    #expect(harness.state.finishedSomething == false)
    #expect(harness.state.lines.last == "Gamma @added(2026-12-16)")
}

@Test func captureDuringATaskStaysOnThatTask() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .capture("Gamma"))
    #expect(harness.state.phase == .working)
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
    #expect(harness.state.lines.last == "Gamma @added(2026-12-16)")
}

@Test func noActivePageSaysTheListIsClearAndCaptureStillWorks() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:"]))
    #expect(harness.state.phase == .clear)
    act(&harness, .capture("Later"))
    #expect(harness.state.phase == .clear)
    #expect(serialize(harness.document).contains("- Later @added(2026-12-16)"))
    act(&harness, .nothingStandsOut)
    #expect(harness.state.phase == .clear)
}

@Test func sameNameNotebooksFollowTheGivenIDForCaptureAndDismiss() throws {
    let source = try opened(lines([
        "Notebook:",
        "\tPage 1:",
        "\t\t- Keep",
        "Notebook:",
        "\tPage 1:",
        "\t\t- Drop"
    ]))
    let first = notebooks(in: source)[0]
    let second = notebooks(in: source)[1]
    #expect(first.name == second.name)
    #expect(first.id != second.id)

    let captured = capture("Added", notebook: "Notebook", notebookID: second.id, today: "2026-12-16", in: source)
    let capturedNotebooks = notebooks(in: captured)
    let firstTasks = pages(of: capturedNotebooks[0]).flatMap { directTasks(of: $0).map(\.text) }
    let secondTasks = pages(of: capturedNotebooks[1]).flatMap { directTasks(of: $0).map(\.text) }
    #expect(firstTasks == ["Keep"])
    #expect(secondTasks == ["Drop", "Added"])

    let state = startReview(document: source, notebookID: second.id, notebookName: "Notebook", stored: nil)
    #expect(state.notebookID == second.id)
    #expect(state.phase == .list)
    #expect(state.lines == ["Drop"])
    let dismissed = applyReview(.nothingStandsOut, to: source, state: state, today: "2026-12-16")
    let after = notebooks(in: dismissed.document)
    #expect(directTasks(of: pages(of: after[0])[0]).map(\.text) == ["Keep"])
    #expect(!hasTag(pages(of: after[0])[0].tags, "dismissed"))
    #expect(hasTag(pages(of: after[1])[0].tags, "dismissed"))
    #expect(directTasks(of: pages(of: after[1])[0]).allSatisfy { hasTag($0.tags, "dismissed") })
}

@Test func olderReviewStateDecodesWithoutNotebookID() throws {
    let json = """
    {"notebookName":"Home","pageIndex":0,"pageName":"Page 1","phase":"lap","taskIDs":[],"lines":["Alpha"],"currentIndex":0,"passed":[],"lapStart":0,"finishedSomething":false}
    """
    let stored = try JSONDecoder().decode(ReviewState.self, from: Data(json.utf8))
    #expect(stored.notebookID == nil)
    let document = try opened(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let resumed = startReview(document: document, notebookName: "Home", stored: stored)
    #expect(resumed.phase == .list)
    #expect(resumed.lines == ["Alpha"])
    #expect(resumed.notebookID != nil)
    let again = try JSONDecoder().decode(ReviewState.self, from: JSONEncoder().encode(resumed))
    #expect(again.phase == .list)
    #expect(again.lines == resumed.lines)
}

@Test func addNoteStaysOnTheOpenTask() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .addNote("Called Tuesday"))
    #expect(harness.state.phase == .working)
    #expect(harness.state.finishedSomething == false)
    let alpha = try #require(task(id: harness.state.taskIDs[harness.state.currentIndex], in: harness.document))
    #expect(alpha.children.contains { block in
        if case .note(let note) = block { return note.text == "Called Tuesday" }
        return false
    })
}

@Test func aTypedNoteIsSavedWhenLeavingTheTask() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    for action in reviewActions(saving: "Called Tuesday", before: .done) {
        act(&harness, action)
    }
    let text = serialize(harness.document)
    #expect(text.contains("Called Tuesday"))
    #expect(harness.state.phase == .list)
}

@Test func endingReviewKeepsATypedNote() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    for action in reviewActions(saving: "Called Tuesday", before: .end) {
        act(&harness, action)
    }
    #expect(harness.ended)
    #expect(serialize(harness.document).contains("Called Tuesday"))
}

@Test func reviewDropsEmptyTasksBeforeTheList() throws {
    var document = try opened(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t-",
        "\t\t- Beta"
    ]))
    document = removeEmptyTasks(in: document)
    let state = startReview(document: document, notebookName: nil, stored: nil)
    #expect(state.lines == ["Alpha", "Beta"])
    #expect(directTasks(of: pages(of: notebooks(in: document)[0])[0]).map(\.text) == ["Alpha", "Beta"])
}

@Test func aBlankNoteFieldAddsNothing() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    for action in reviewActions(saving: "   ", before: .back) {
        act(&harness, action)
    }
    #expect(harness.state.phase == .list)
    #expect(!serialize(harness.document).contains("   "))
    let alpha = try #require(task(id: harness.state.taskIDs[0], in: harness.document))
    #expect(alpha.children.isEmpty)
}
