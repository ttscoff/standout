# Review Scan Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A review lists every task on the page, opens the one you click on its own screen, and closes the page with Nothing stands out.

**Architecture:** `StandOutCore` still owns the rules. `ReviewPhase.list` replaces the quick read and the lap for new sessions. Older saved places still decode. `ReviewView` draws the list or the task screen from that state and does not decide when a page is dismissed.

**Tech Stack:** Swift 6.4, Swift Testing, SwiftUI, AppKit `NSDocument`, macOS 15, `swift test` for the core, `xcodebuild` for the app.

## Global Constraints

- Product name is StandOut. Review copy uses these words: "Nothing stands out", "Done", "Done for now", "Back", "End", "Review", "The list is clear.", "Add a note…", "Add to the list…", "Confirm", "Cancel".
- A document is one `.taskpaper` file. Tasks live only in that file.
- Indentation is tabs. Projects end with a colon. Tasks start with `- `. Tags are `@name` or `@name(value)`.
- An open page holds 30 direct child tasks, done lines included. Constant: `openPageLimit = 30`.
- Meaningful tags: `@open`, `@done(YYYY-MM-DD)`, `@dismissed(YYYY-MM-DD)`, `@added(YYYY-MM-DD)`. Any other tag is preserved.
- The review place is not written into the TaskPaper file.
- Dates are `YYYY-MM-DD`.
- Spec for this work: `docs/superpowers/specs/2026-12-17-review-scan-design.md`. It replaces the quick read, the one-line lap, and opening a line in place in `docs/superpowers/specs/2026-12-16-feellike-design.md`.

---

### Task 1: Open a task and close a quiet page

**Files:**
- Modify: `Sources/StandOutCore/Review.swift`
- Modify: `Tests/StandOutCoreTests/ReviewTests.swift`
- Modify: `StandOut/ReviewView.swift` (one switch arm, so the app still compiles)

**Interfaces:**
- Consumes: `outstandingTasks(of:)`, `isActivePage`, `taskLine`, `markDone`, `capture`, `addNote`, `dismissPage`, `notebook(id:named:in:)`, `startReview(document:notebookID:notebookName:stored:)`
- Produces:
  - `ReviewPhase.list` in addition to the existing cases. `.quickRead` and `.lap` remain so older JSON decodes.
  - `ReviewAction.open(UUID)`, `.back`, `.nothingStandsOut`. `.read`, `.standsOut`, and `.keepGoing` remain in this task and do nothing useful; Task 2 removes them.
  - `offeredLine(document:state:)` returns the open task's text during `.working` and `.rephrase`, and nil on the list.
  - `applyReview` opens only an id in `state.taskIDs`, returns to `.list` with `finishedSomething == true` after Done or a confirmed rephrase, and dismisses only from `.nothingStandsOut`.

- [ ] **Step 1: Replace the review tests**

Replace `Tests/StandOutCoreTests/ReviewTests.swift` with:

```swift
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
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 2")
    #expect(harness.state.finishedSomething == false)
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
    #expect(harness.state.phase == .list)
    #expect(harness.state.pageName == "Page 1")
    #expect(!serialize(harness.document).contains("@dismissed"))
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
    act(&harness, .confirmRephrase("Alpha again"))
    #expect(harness.state.phase == .list)
    #expect(harness.state.finishedSomething == true)
    let text = serialize(harness.document)
    #expect(text.contains("- Alpha @done(2026-12-16)"))
    #expect(text.contains("- Alpha again @added(2026-12-16)"))
    let openPage = pages(of: notebooks(in: harness.document)[0])[1]
    #expect(directTasks(of: openPage).map(\.text) == ["Gamma", "Alpha again"])
}

@Test func emptyDoneForNowAddsNothing() throws {
    var harness = try beginReview(lines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    act(&harness, .open(harness.state.taskIDs[0]))
    act(&harness, .beginRephrase)
    act(&harness, .confirmRephrase("   "))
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
```

- [ ] **Step 2: Run the tests to verify they fail**

Run from the repo root: `swift test --filter ReviewTests`

Expected: FAIL to compile, because `ReviewPhase` has no `.list` and `ReviewAction` has no `.open`, `.back`, or `.nothingStandsOut`.

- [ ] **Step 3: Change the review rules**

In `Sources/StandOutCore/Review.swift`:

Add `case list` to `ReviewPhase`, after `case lap`.

Add these cases to `ReviewAction`, and leave `.read`, `.standsOut`, and `.keepGoing` in place:

```swift
case open(UUID)
case back
case nothingStandsOut
```

In `arrival`, set `phase: .list`.

Replace `rebound` with:

```swift
func rebound(_ stored: ReviewState, notebook: Project) -> ReviewState? {
    guard let page = page(in: notebook, index: stored.pageIndex) else { return nil }
    guard page.name == stored.pageName, isActivePage(page) else { return nil }
    let tasks = outstandingTasks(of: page)
    let lines = tasks.map(taskLine)
    guard lines == stored.lines else { return nil }
    var state = stored
    state.taskIDs = tasks.map(\.id)
    state.lines = lines
    state.notebookID = notebook.id
    state.passed = []
    state.lapStart = 0
    let onTask = stored.phase == .working || stored.phase == .rephrase
    if onTask, tasks.indices.contains(stored.currentIndex) {
        state.currentIndex = stored.currentIndex
    } else {
        state.phase = .list
        state.currentIndex = 0
    }
    return state
}
```

Delete `canAnswer`. Replace `offeredLine` with:

```swift
public func offeredLine(document: Document, state: ReviewState) -> String? {
    guard state.phase == .working || state.phase == .rephrase else { return nil }
    guard state.taskIDs.indices.contains(state.currentIndex) else { return nil }
    return task(id: state.taskIDs[state.currentIndex], in: document)?.text
}
```

Add:

```swift
private func isList(_ phase: ReviewPhase) -> Bool {
    phase == .list || phase == .quickRead || phase == .lap
}
```

Replace `continueAfterFinish` with:

```swift
private func returnToList(document: Document, state: ReviewState) -> ReviewUpdate {
    guard let notebook = notebook(id: state.notebookID, named: state.notebookName, in: document),
          let page = page(in: notebook, index: state.pageIndex) else {
        return ReviewUpdate(
            document: document,
            state: .clear(notebook: state.notebookName, notebookID: state.notebookID),
            ended: false
        )
    }
    let tasks = outstandingTasks(of: page)
    var state = state
    state.phase = .list
    state.taskIDs = tasks.map(\.id)
    state.lines = tasks.map(taskLine)
    state.currentIndex = 0
    state.passed = []
    state.lapStart = 0
    state.finishedSomething = true
    state.pageName = page.name
    return ReviewUpdate(document: document, state: state, ended: false)
}
```

In `finishCurrent`, return `returnToList(document: document, state: state)` instead of `continueAfterFinish(...)`. `confirmRephrase` is accepted only from `.rephrase`, not from `.working`.

Replace the index update inside `captureDuringReview` so a capture on the list stays on the list, and a capture during a task stays on that task:

```swift
    let tasks = outstandingTasks(of: page)
    let currentID = state.taskIDs.indices.contains(state.currentIndex) ? state.taskIDs[state.currentIndex] : nil
    var state = state
    state.taskIDs = tasks.map(\.id)
    state.lines = tasks.map(taskLine)
    state.pageName = page.name
    if (state.phase == .working || state.phase == .rephrase),
       let currentID, let index = tasks.firstIndex(where: { $0.id == currentID }) {
        state.currentIndex = index
    } else {
        state.phase = .list
        state.currentIndex = 0
    }
    return ReviewUpdate(document: updated, state: state, ended: false)
```

Replace the action switch inside `applyReview`, after the `.end` and `.capture` cases, with:

```swift
    guard state.phase != .clear else { return unchanged(document, state) }
    switch action {
    case .open(let id):
        guard isList(state.phase), let index = state.taskIDs.firstIndex(of: id) else {
            return unchanged(document, state)
        }
        var state = state
        state.phase = .working
        state.currentIndex = index
        return ReviewUpdate(document: document, state: state, ended: false)
    case .back:
        guard state.phase == .working else { return unchanged(document, state) }
        var state = state
        state.phase = .list
        return ReviewUpdate(document: document, state: state, ended: false)
    case .nothingStandsOut:
        guard isList(state.phase) else { return unchanged(document, state) }
        if state.taskIDs.isEmpty {
            return moveOn(document: document, state: state, after: state.pageIndex)
        }
        return endVisit(document: document, state: state, today: today)
    case .done:
        guard state.phase == .working else { return unchanged(document, state) }
        return finishCurrent(document: document, state: state, today: today, replacement: nil)
    case .beginRephrase:
        guard state.phase == .working else { return unchanged(document, state) }
        var state = state
        state.phase = .rephrase
        return ReviewUpdate(document: document, state: state, ended: false)
    case .cancelRephrase:
        guard state.phase == .rephrase else { return unchanged(document, state) }
        var state = state
        state.phase = .working
        return ReviewUpdate(document: document, state: state, ended: false)
    case .confirmRephrase(let text):
        guard state.phase == .rephrase else { return unchanged(document, state) }
        return finishCurrent(document: document, state: state, today: today, replacement: text)
    case .addNote(let text):
        guard state.phase == .working, state.taskIDs.indices.contains(state.currentIndex) else {
            return unchanged(document, state)
        }
        let updated = addNote(text, to: state.taskIDs[state.currentIndex], in: document)
        return ReviewUpdate(document: updated, state: state, ended: false)
    case .read, .standsOut, .keepGoing, .capture, .end:
        return unchanged(document, state)
    }
```

In `StandOut/ReviewView.swift`, add `.list` to the existing quick-read arm so the app target still compiles:

```swift
case .quickRead, .list:
    quickRead(review)
```

- [ ] **Step 4: Run the tests to verify they pass**

Run from the repo root: `swift test`

Expected: the suite passes, including every test in `ReviewTests`.

- [ ] **Step 5: Commit**

```bash
git add Sources/StandOutCore/Review.swift Tests/StandOutCoreTests/ReviewTests.swift StandOut/ReviewView.swift
git commit -m "$(cat <<'EOF'
Let a click open a task.

The review list opens one outstanding task, and Nothing stands out closes the page.

EOF
)"
```

---

### Task 2: Show the list and the task screen

**Files:**
- Modify: `StandOut/ReviewView.swift`
- Modify: `Sources/StandOutCore/Review.swift` (remove the unused actions)
- Modify: `docs/superpowers/specs/2026-12-16-feellike-design.md`

**Interfaces:**
- Consumes: `ReviewAction.open(UUID)`, `.back`, `.nothingStandsOut`, `.done`, `.beginRephrase`, `.confirmRephrase(String)`, `.cancelRephrase`, `.addNote(String)`, `.capture(String)`, `.end`. `offeredLine` during `.rephrase`. `task(id:in:)`.
- Produces: the review screen described in the scan spec. Removes `ReviewAction.read`, `.standsOut`, and `.keepGoing`.

- [ ] **Step 1: Replace the review screen**

Replace `StandOut/ReviewView.swift` with a view that follows this structure. Keep `DetailLine`, `toolbarTitle`, `page(in:review:)`, `detailLines`, `submitNote`, and `submitCapture` as they are. `beginReview` in `StandOutDocument` already fills an empty rephrase field from `offeredLine` when the phase is `.rephrase`. Leave that code in place.

```swift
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
```

```swift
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
    return task(id: review.taskIDs[review.currentIndex], in: model)
}
```

Delete `quickRead`, `pageLines`, and `row`. `directTasks(of:)` already returns the page's direct tasks, so notes and nested projects are not rows.

- [ ] **Step 2: Remove the step-through actions**

In `Sources/StandOutCore/Review.swift`, delete `case read`, `case standsOut`, and `case keepGoing` from `ReviewAction`. In `applyReview`, delete the matching switch arm and leave `.capture` and `.end` as the cases that return `unchanged` from the inner switch.

- [ ] **Step 3: Point the original spec at the scan**

In `docs/superpowers/specs/2026-12-16-feellike-design.md`, replace the opening two paragraphs with:

```markdown
# StandOut

A Mac app for Mark Forster's original Autofocus system. The list is a TaskPaper file. You add anything to the end of it, then scan a page and click the task that stands out.

The product name is StandOut. The review speaks in the system's words: a task stands out, nothing stands out, you are done, or you are done for now.

Source: [The Autofocus Time Management System](http://markforster.squarespace.com/autofocus-system), the 2009 system. The page rules below still hold. The review interaction is [Review by scanning](2026-12-17-review-scan-design.md).
```

Replace the Review bullet under "What the first version is" with:

```markdown
- **Review.** A session on one notebook. The window shows the current page as a list. Clicking an outstanding task opens it on its own screen.
```

Replace the whole `## Review` section, from its heading through the end of "Remembering your place", with:

```markdown
## Review

**Review** starts a session on the notebook that contains the caret. With no caret in a notebook, it uses the first notebook in the file. The window shows the current page. **End** is always available and returns to the outline.

How you scan, open a task, and leave a page is specified in [Review by scanning](2026-12-17-review-scan-design.md).

These page rules still hold. An active page is not `@dismissed` and has at least one outstanding task. The `@open` page is included. If the notebook has no active page, the review says the list is clear. Capture still appends to the open page.

**Nothing stands out** on a first look dismisses a closed page and its outstanding tasks, and leaves the open page as it is. After something was finished on this visit, the page stays active and the session moves on. After the last active page, the session arrives at the first page that is still active, as a new visit. The open page is never bulk-dismissed.

The place in a review is stored with the app, tied to the file, and is not written into the TaskPaper file.
```

Replace these two test bullets:

```markdown
- Keep going cannot answer a passed line until the ring comes around.
```

```markdown
- Clicking an outstanding task opens it, and clicking a done task does not. Back leaves it outstanding.
```

And:

```markdown
- A search filter does not change the item the review offers.
```

```markdown
- A search filter does not change the task the review has open.
```

Replace these two source notes:

```markdown
- Read the page once before acting.
- Stay with a page until a full lap turns up nothing, then go to the next page.
- A page where nothing stands out on the first lap is dismissed, except the page still being written.
```

```markdown
- The page is the read. Click the task that stands out.
- Stay with a page until nothing stands out, then go to the next page.
- A page where nothing stands out on the first look is dismissed, except the page still being written.
```

- [ ] **Step 4: Build and run the tests**

Run from the repo root: `swift test`

Expected: the suite passes.

Run: `xcodebuild -project StandOut.xcodeproj -scheme StandOut -destination 'platform=macOS' -configuration Debug build CODE_SIGNING_ALLOWED=NO`

Expected: `BUILD SUCCEEDED`.

- [ ] **Step 5: Commit**

```bash
git add StandOut/ReviewView.swift Sources/StandOutCore/Review.swift docs/superpowers/specs/2026-12-16-feellike-design.md
git commit -m "$(cat <<'EOF'
Open the task you click.

@changed **Review** lists the page, and the task you click opens on its own screen.
@changed **Nothing stands out** closes the page the way a quiet lap did.

EOF
)"
```
