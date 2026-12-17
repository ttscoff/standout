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

@Test func quietFirstLapDismissesAClosedPageAndItsOutstandingTasks() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    #expect(harness.state.phase == .quickRead)
    #expect(harness.state.pageName == "Page 1")
    act(&harness, .read)
    act(&harness, .keepGoing)
    #expect(!canAnswer(harness.state, index: 0))
    act(&harness, .keepGoing)
    #expect(harness.state.phase == .quickRead)
    #expect(harness.state.pageName == "Page 2")
    let text = serialize(harness.document)
    #expect(text.contains("Page 1 @dismissed(2026-12-16):"))
    #expect(text.contains("- Alpha @dismissed(2026-12-16)"))
    #expect(text.contains("- Beta @dismissed(2026-12-16)"))
    #expect(text.contains("Page 2 @open:"))
}

@Test func openPageIsNeverBulkDismissed() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Parent",
        "\t\t\t- Child"
    ]))
    act(&harness, .read)
    #expect(harness.state.lines == ["Parent"])
    #expect(offeredLine(document: harness.document, state: harness.state) == "Parent")
    act(&harness, .keepGoing)
    #expect(harness.state.phase == .quickRead)
    #expect(!serialize(harness.document).contains("@dismissed"))
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[0].tags, "open"))
}

@Test func quietLapAfterWorkLeavesThePageActiveAndMovesOn() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .read)
    act(&harness, .standsOut)
    act(&harness, .done)
    #expect(harness.state.phase == .lap)
    #expect(offeredLine(document: harness.document, state: harness.state) == "Beta")
    act(&harness, .keepGoing)
    #expect(harness.state.phase == .quickRead)
    #expect(harness.state.pageName == "Page 2")
    let page = pages(of: notebooks(in: harness.document)[0])[0]
    #expect(!hasTag(page.tags, "dismissed"))
    #expect(isActivePage(page))
    #expect(hasTag(directTasks(of: page)[0].tags, "done"))
}

@Test func passedLineWaitsUntilTheNextLap() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta",
        "\t\t- Gamma"
    ]))
    act(&harness, .read)
    #expect(canAnswer(harness.state, index: 0))
    act(&harness, .keepGoing)
    #expect(!canAnswer(harness.state, index: 0))
    #expect(canAnswer(harness.state, index: harness.state.currentIndex))
    act(&harness, .standsOut)
    act(&harness, .done)
    var steps = 0
    while harness.state.phase == .lap && offeredLine(document: harness.document, state: harness.state) != "Alpha" {
        act(&harness, .keepGoing)
        steps += 1
        #expect(steps < 5)
    }
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
    #expect(canAnswer(harness.state, index: harness.state.currentIndex))
}

@Test func doneForNowWritesTheNewLineAndMarksTheOriginalDone() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1:",
        "\t\t- Alpha",
        "\tPage 2 @open:",
        "\t\t- Gamma"
    ]))
    act(&harness, .read)
    act(&harness, .standsOut)
    act(&harness, .beginRephrase)
    act(&harness, .cancelRephrase)
    #expect(harness.state.phase == .working)
    #expect(!serialize(harness.document).contains("@done"))
    act(&harness, .beginRephrase)
    act(&harness, .confirmRephrase("Alpha again"))
    let text = serialize(harness.document)
    #expect(text.contains("- Alpha @done(2026-12-16)"))
    #expect(text.contains("- Alpha again @added(2026-12-16)"))
    let openPage = pages(of: notebooks(in: harness.document)[0])[1]
    #expect(directTasks(of: openPage).map(\.text) == ["Gamma", "Alpha again"])
}

@Test func emptyDoneForNowAddsNothing() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .read)
    act(&harness, .standsOut)
    act(&harness, .confirmRephrase("   "))
    let text = serialize(harness.document)
    #expect(text.contains("- Alpha @done(2026-12-16)"))
    #expect(!text.contains("@added"))
}

@Test func afterTheLastActivePageTheSessionArrivesAtTheFirst() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\tPage 2:",
        "\t\t- Beta"
    ]))
    act(&harness, .read)
    act(&harness, .keepGoing)
    #expect(harness.state.phase == .quickRead)
    #expect(harness.state.pageName == "Page 2")
    act(&harness, .read)
    act(&harness, .keepGoing)
    #expect(harness.state.phase == .quickRead)
    #expect(harness.state.pageName == "Page 1")
    #expect(harness.state.finishedSomething == false)
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[0].tags, "open"))
    #expect(hasTag(pages(of: notebooks(in: harness.document)[0])[1].tags, "dismissed"))
}

@Test func storedPlaceResumesOnlyWhenTheLinesMatch() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .read)
    act(&harness, .keepGoing)
    let stored = harness.state
    let resumed = startReview(document: harness.document, notebookName: "Home", stored: stored)
    #expect(resumed.currentIndex == 1)
    #expect(offeredLine(document: harness.document, state: resumed) == "Beta")

    let alpha = stored.taskIDs[0]
    let edited = replaceTaskText("Alpha edited", taskID: alpha, in: harness.document)
    let restarted = startReview(document: edited, notebookName: "Home", stored: stored)
    #expect(restarted.phase == .quickRead)
    #expect(restarted.currentIndex == 0)
    #expect(restarted.lines != stored.lines)
}

@Test func searchDoesNotChangeTheOfferedLine() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .read)
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
    let visible = try #require(visibleIDs(in: harness.document, matching: "Beta"))
    #expect(!visible.contains(harness.state.taskIDs[harness.state.currentIndex]))
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
}

@Test func captureDuringReviewStaysOnTheCurrentLine() throws {
    var harness = try beginReview(lines([
        "Home:",
        "\tPage 1 @open:",
        "\t\t- Alpha",
        "\t\t- Beta"
    ]))
    act(&harness, .read)
    act(&harness, .capture("Gamma"))
    #expect(offeredLine(document: harness.document, state: harness.state) == "Alpha")
    #expect(harness.state.lines.last == "Gamma @added(2026-12-16)")
}

@Test func noActivePageSaysTheListIsClearAndCaptureStillWorks() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:"]))
    #expect(harness.state.phase == .clear)
    act(&harness, .capture("Later"))
    #expect(harness.state.phase == .clear)
    #expect(serialize(harness.document).contains("- Later @added(2026-12-16)"))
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
    #expect(state.lines == ["Drop"])
    let read = applyReview(.read, to: source, state: state, today: "2026-12-16")
    let dismissed = applyReview(.keepGoing, to: read.document, state: read.state, today: "2026-12-16")
    let after = notebooks(in: dismissed.document)
    #expect(directTasks(of: pages(of: after[0])[0]).map(\.text) == ["Keep"])
    #expect(!hasTag(pages(of: after[0])[0].tags, "dismissed"))
    #expect(directTasks(of: pages(of: after[0])[0]).allSatisfy { !hasTag($0.tags, "dismissed") })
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
    #expect(resumed.phase == .lap)
    #expect(resumed.lines == ["Alpha"])
    #expect(resumed.notebookID != nil)
    let again = try JSONDecoder().decode(ReviewState.self, from: JSONEncoder().encode(resumed))
    #expect(again == resumed)
}

@Test func addNoteStaysOnTheOpenLine() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .read)
    act(&harness, .standsOut)
    act(&harness, .addNote("Called Tuesday"))
    #expect(harness.state.phase == .working)
    let alpha = try #require(task(id: harness.state.taskIDs[0], in: harness.document))
    #expect(alpha.children.contains { block in
        if case .note(let note) = block { return note.text == "Called Tuesday" }
        return false
    })
}
