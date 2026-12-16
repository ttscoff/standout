# StandOut

A Mac app for Mark Forster's original Autofocus system. The list is a TaskPaper file. You add anything to the end of it, then walk a page until a task stands out.

The product name is StandOut. The review still speaks in the system's words: a line stands out, you keep going, you are done, or you are done for now.

Source: [The Autofocus Time Management System](http://markforster.squarespace.com/autofocus-system), the 2009 system. This spec follows that version.

## What the first version is

StandOut is a document-based Mac app. A document is one `.taskpaper` file. The tasks live only in that file.

Two ways to be in the document:

- **Outline.** Everyday editing. One scrolling TaskPaper outline of every notebook, page, and task.
- **Review.** A session on one notebook. The window shows the current page. The current line is the only line you can answer. When it stands out, that line opens in place.

A review follows the page rules. Outside a review, the file is an ordinary outline.

## File format

The file is valid TaskPaper. Indentation is tabs. Projects end with a colon. Tasks start with `- `. Other indented lines are notes. Tags are `@name` or `@name(value)`.

A top-level project is a **notebook** (Home, Work, or whatever you name it). A project nested directly under a notebook is a **page**. Pages are named `Page 1`, `Page 2`, and so on, in file order. Review order is file order.

```
Home:
	Page 1 @dismissed(2026-12-16):
		- Think about the export flow @dismissed(2026-12-16)
		- Email Dana about the license @done(2026-12-15)
			She asked about the renewal.
	Page 2:
		- Clear email
		- Write the release notes
	Page 3 @open:
		- Call the accountant @added(2026-12-16)
```

Tags the app treats as meaningful:

| Tag | Where | Meaning |
| --- | --- | --- |
| `@open` | A page | The page still receiving new items. A notebook has one. |
| `@done(YYYY-MM-DD)` | A task | Crossed off. It stays on its page. |
| `@dismissed(YYYY-MM-DD)` | A page or a task | A quiet first lap retired it. |
| `@added(YYYY-MM-DD)` | A task | Stamped when the app creates the task. |

Any other tag is preserved and displayed. A review does not sort or filter by it.

A review item is a task that is a direct child of a page. Notes and subtasks under it are detail. They appear when that line is open, and they are not separate steps in the pass.

### Pages

New items land on the notebook's `@open` page.

The open page accepts 30 direct child tasks, done lines included. The 30th task stays on that page. The page then loses `@open`, and the next capture creates `Page N` with `@open` and lands there. You can start a new page sooner. Starting one removes `@open` from the current open page and creates the next page the same way.

Done lines stay on the page where they were finished. The app does not move them to an Archive project.

A page with no outstanding tasks is inactive. Outstanding means a direct child task with neither `@done` nor `@dismissed`. An inactive page is left as it is. Dismissal is only for outstanding tasks that a first lap passed over.

### A new document

```
List:
	Page 1 @open:
```

Rename `List`, or add another top-level project. Each top-level project is its own notebook, and the app gives a notebook a `Page 1 @open` if it lacks an open page.

### Repair on open

The app changes a file only to make a review unambiguous:

- A task sitting directly under a notebook moves to the end of that notebook's open page.
- A notebook with no `@open` page gets one.
- If two pages in a notebook are `@open`, the later one in file order keeps the tag.

Blank lines, notes, unknown tags, and projects nested under a task or under a page stay as typed. If the file cannot be parsed as TaskPaper, it opens as raw text and the app does not write it back.

## Outline

The window shows the whole file. Notebooks, pages, and tasks are indented in file order. `@done` tasks are struck through. `@dismissed` tasks are dimmed. A dismissed page starts collapsed.

**Return** on a task inserts a sibling task where you are. Tasks created this way, and tasks created by capture, get `@added` with today's date. Pasted text is stored as pasted.

**Capture** appends a task to the `@open` page of the notebook that contains the caret.

**Re-enter**, on a dismissed task, puts its text in the capture field so you can rephrase it, then appends that new line to the open page. The dismissed line stays dismissed.

Search hides lines in the outline. It does not change which item a review offers, and it does not change page order.

The file autosaves.

## Review

**Review** starts a session on the notebook that contains the caret. With no caret in a notebook, it uses the first notebook in the file. The window switches from the full outline to that notebook's current page. **End** is always available and returns to the outline, scrolled to that page.

The session starts at the first active page in file order. An active page is not `@dismissed` and has at least one outstanding task. The `@open` page is included. If a previous session for this file still matches, the session resumes there instead.

If the notebook has no active page, the review says the list is clear. Capture still appends to the open page.

### Arrival

Each arrival at a page begins with a quick read. The page's outstanding items are shown in order, with nothing to answer. The only action is **I've read them**.

### The lap

The page is a ring of outstanding items. You see the whole page. Lines already passed in this lap, and lines not yet reached, are visible. Only the current line can be answered. The cursor moves forward only.

A lap starts at the first outstanding item when you arrive, and starts again at the next outstanding item each time you finish one.

- **This stands out** opens that line in place.
- **Keep going** leaves it and moves forward. A line you passed comes up again only when a later lap reaches it. A lap in which something was finished is followed by a new lap. A lap in which nothing was finished ends the visit to this page instead of offering those lines again.

The open line shows its notes and subtasks, and you can add a note. The rest of the page stays visible. You stop when you want to.

- **Done** tags the line `@done` with today's date.
- **Done for now** shows the line's text in a field so you can rephrase it. Confirming places that text on the `@open` page as a new task with `@added` today, and tags the original `@done` with today's date. Confirming an empty field tags the original done and adds nothing. Cancelling returns you to the open line.

The pass then continues at the next outstanding item after the one you finished. A new line written onto the page you are on waits at the end of the ring.

A capture field is on the review screen. Text entered there appends to the `@open` page and leaves you on the current item. If the append fills the open page, the page rolls first and the new task lands on the fresh open page.

### A quiet lap

A lap is quiet when the cursor has moved forward across every outstanding item and returned to where that lap started, and nothing stood out during it.

- If an earlier lap on this visit finished something, the page stays active. The session moves to the next active page.
- If this was the first lap, and the page is `@open`, the page stays as it is. The session moves on.
- If this was the first lap, and the page is any other page, the page and its remaining outstanding tasks get `@dismissed` with today's date. The session moves on.

The next active page is the next one in file order. After the last, the session returns to the first page that is still active. That return is a new arrival, so it starts with a quick read, and a quiet first lap can dismiss it.

### Remembering your place

The place in a review is stored with the app, tied to the file, and is not written into the TaskPaper file. It records the notebook, the page, the outstanding lines in order, which line is current, which lines have been passed in this lap, whether anything has been finished on this visit, and whether you are in the quick read, the lap, or working.

On the next review, if that page is still active and those outstanding lines are still the outstanding lines, the session continues at the recorded line. Otherwise it starts at the first active page. Losing the record does the same thing.

## App structure

Four pieces, one model:

1. **Parser.** TaskPaper text in, model out, and the reverse. A round trip keeps notes, unknown tags, and blank lines.
2. **Model.** Notebooks, pages, items, and the operations: capture, roll a page, done, re-enter, dismiss a page, repair.
3. **Outline.** Renders the model and sends edits to it.
4. **Review.** A state machine over the same model. Given the model, the remembered place, and an action, it returns the updated model and place.

Every edit and every review action updates the model, then the model is written out as TaskPaper text.

If the file changes on disk and there are no unsaved edits, reload it. If there are unsaved edits, keep the in-memory document and let the user save or revert. If a write fails, keep the in-memory document and show the error.

## Tests

The first version is done when these hold:

- A file with notebooks, pages, notes, and unknown tags round-trips through the parser.
- Repair moves an orphan task to the open page, adds a missing `@open` page, and clears the extra `@open` when two exist.
- A quiet first lap dismisses a page and its outstanding tasks.
- A quiet lap after something was finished leaves the page active and moves on.
- The `@open` page is never bulk-dismissed.
- Done for now writes the new line on the open page and marks the original `@done`.
- Keep going cannot answer a passed line until the ring comes around.
- After the last active page, the session arrives at the first active page as a new visit.
- A stored place resumes when the page's outstanding lines still match, and falls back to the first active page when they do not.
- A search filter does not change the item the review offers.
- The open page keeps its 30th direct task, loses `@open`, and the next capture starts the following page.
- An unparseable file opens as text and is not written back.

## Source notes that constrain the design

These come from the 2009 instructions and are already reflected above.

- Add items to the end without sorting them first.
- Read the page once before acting.
- Work only as long as it feels right, then cross the item off and write it again at the end if it is unfinished.
- Stay with a page until a full lap turns up nothing, then go to the next page.
- A page where nothing stands out on the first lap is dismissed, except the page still being written.
- Timed appointments stay in a calendar. The list is for work you can do when you reach it.
