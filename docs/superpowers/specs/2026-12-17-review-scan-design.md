# Review by scanning

This replaces the review interaction in [the StandOut spec](2026-12-16-feellike-design.md): the quick read, the one-line lap, and opening a line in place. The file, the outline, capture, page roll, and the dismiss rules stay.

You scan a page and click the task that stands out. That task opens on its own screen. **Nothing stands out** closes the page with the same rules a quiet lap uses today.

## The list

Review still starts on the notebook that contains the caret, or the first notebook. The window shows that notebook's current page. **End** is on the list and on the task screen, and returns to the outline.

The list shows every direct child task of the page, in file order. Done tasks are struck through. Dismissed tasks are dimmed. Notes and subtasks stay hidden. Outstanding tasks are the ones you can click. Clicking a done or dismissed task does nothing.

There is no current line. **This stands out**, **Keep going**, and **I've read them** are gone.

The header is still the notebook and, when the page has a name, the page name.

**Nothing stands out** is on the list. It is the only way to leave the page without **End**.

The capture field stays, with the prompt **Add to the list…**. Submitting appends to the open page and leaves you on the list. The new task appears in the list when this page is the one that received it. It does not open itself. If the append fills the open page, the page rolls first and the new task lands on the fresh open page. You remain on the page you were scanning.

If the notebook has no active page, the review says **The list is clear.** Capture still appends to the open page. **Nothing stands out** is absent.

## The task screen

Clicking an outstanding task opens it on its own screen. The list is not visible behind it.

The screen keeps the same header as the list. It shows the task text, its notes, and its subtasks. Subtasks are detail, not tasks you can pick. It has **Add a note…**, **Done**, and **Done for now**.

**Back** returns to the list. The task stays outstanding. This visit is otherwise unchanged.

**Done** tags the line `@done` with today's date and returns to the list.

**Done for now** shows the line's text in a field. Confirming places that text on the `@open` page as a new task with `@added` today, and tags the original `@done` with today's date. Confirming an empty field tags the original done and adds nothing. Either confirmation returns to the list. Cancelling returns to the task screen, with the task still open.

The capture field is on this screen too. Submitting appends to the open page and leaves you on this task.

Returning to the list after **Done**, or after confirming **Done for now**, starts a new look at the same page. **Back** does not.

## Nothing stands out

A visit is the time from arriving at a page until the session leaves it. A look starts when you arrive. Finishing a task ends that look and starts another on the same page, still inside the visit. **Back**, adding a note, and capture do not end a look.

**Nothing stands out** applies to the look you are on:

- If this is the first look, nothing has been finished on this visit, and the page is not `@open`, the page and its remaining outstanding tasks get `@dismissed` with today's date. The session moves on.
- If this is the first look and the page is `@open`, the page stays as it is. The session moves on.
- If an earlier look on this visit finished something, the page stays active. The session moves on.
- If the page has no outstanding tasks, the session moves on and nothing is dismissed.

The next active page is the next one in file order. After the last, the session returns to the first page that is still active. That return is a new visit, so it starts a new look, and **Nothing stands out** can dismiss it. The `@open` page is never bulk-dismissed. If the `@open` page is the only active page, **Nothing stands out** ends the review and returns to the notebook.

## Remembering your place

The place is still stored with the app, tied to the file, and is not written into the TaskPaper file. It records the notebook, the page, whether anything has been finished on this visit, and whether you are on the list or on a task. For a task, it records that task's line. It does not record a current line or which lines were passed.

On the next review, the page is resumed when it is still active and its outstanding lines are still the outstanding lines, in order. If the place was on a task and that line is still outstanding, the task screen opens. A **Done for now** field that was left empty is filled from the task text. If the page or the task no longer matches, the session starts at the first active page, on the list. An older place from the step-through review loads the same way: the page if it still matches, otherwise the first active page, always on the list.

## What stays

Search still hides lines in the outline and does not change the review. A dismissed page starts collapsed in the outline. Dates are `YYYY-MM-DD`. The open page still holds 30 direct child tasks.

## Tests

These replace the step-through checks:

- Clicking an outstanding task opens it. Clicking a done or dismissed task does not.
- **Back** leaves the task outstanding and still on the first look.
- **Done** marks the line done and returns to the list on a new look.
- **Done for now** writes the new line on the open page and marks the original done. An empty confirmation marks the original done and adds nothing. Cancel returns to the open task.
- **Nothing stands out** on a first look dismisses a closed page and its outstanding tasks, leaves the open page in place, and moves on.
- **Nothing stands out** after something was finished leaves the page active and moves on.
- After the last active page, the session arrives at the first active page as a new visit.
- A stored place reopens the task when that line is still outstanding, and falls back to the list of the first active page when it is not.
- An older place that recorded a current line and passed lines still loads, on the list.
- Capture during a task stays on that task. Capture on the list stays on the list.
