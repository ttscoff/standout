### 1.0.8

2026-12-23 10:34

#### CHANGED

- If the destination file changed on disk, Quick Entry leaves the panel open and says the task wasn't added.

#### NEW

- **Quick Entry** opens a panel from any app with Control-Option-Command-Space, or from the StandOut menu. A task, or a pasted list, goes to the end of the open page in the notebook you were looking at. Indented notes stay with their task.
- **Return** adds the Quick Entry text. A pasted list stays in the panel until Return. **Shift-Return** adds a line. **Escape**, or a click outside, closes the panel without adding anything.
- **Settings**, with Command-comma, changes the Quick Entry shortcut. **Restore Default** returns to Control-Option-Command-Space. If the shortcut cannot be registered, Settings says so and keeps the previous shortcut.
- **Start Quick Entry helper at login** is on by default. The helper keeps the shortcut available when StandOut is closed, and StandOut stays in the background when a task is added.
- **Undo Quick Entry** reverses a Quick Entry addition.

#### IMPROVED

- **Nothing stands out** says how many tasks will be dismissed when pressing it would mark them.

### 1.0.7

2026-12-20 11:33

#### CHANGED

- A **blank line** is not kept: Return on an empty line does nothing, and leaving the line empty removes it.
- **Backspace** at the start of a line moves to the end of the previous task or note.
- **Notes** show in lighter gray on the notebook page.
- **Review** uses the notebook wood background, slightly transparent cards, and faded finished tasks.

#### NEW

- Empty notebook lines show **Enter a task**, and a note line shows **Add a note**.
- **Tab** turns the current line into a note under the task above it, and **Shift-Tab** turns a note back into a task.
- **Notes** can be edited on the page.
- **Edit** has a select-all checkbox at the top of the page, and **Re-enter** copies every selected task to the end of the list.

#### IMPROVED

- Empty lines are removed before **Review** starts.
- Done tasks use a **thicker strikethrough**.

#### FIXED

- **Open Recent** lists files you opened lately.

### 1.0.6

2026-12-20 11:30

### 1.0.4

2026-12-20 06:07

#### CHANGED

- The notebook uses **Gochi Hand**, a wood background, and punched holes that show the window.
- Switching **pages** no longer curls the page.
- The **Add to the list** field is gone. Type on the page instead.
- **Return** on a full page starts the next page.
- **Scrolling** moves the paper, rules, holes, and text together. The wood and tabs stay fixed.
- **Dismissed** tasks show an orange dot and are no longer dimmed.

#### NEW

- **Notebook tabs** switch lists, and you can rename a tab or add a notebook from the plus tab.
- Click a **blank line** on the page to add a task.
- **Edit** lets you check tasks and Delete, Check off, Uncheck, Copy, or Paste them together.
- **Undo** and Redo restore notebook edits and review actions.
- **Open in** opens the current file in TaskPaper or another editor.

#### IMPROVED

- **Paste** turns a plain list into tasks.
- A **paste** past 30 tasks continues on the next page.

#### FIXED

- **TaskPaper paste** drops the leading dash and keeps an indented note under its task.
- Pasting into a **blank line** uses that line for the first pasted item.
- **Quit** asks Save, Revert, or Cancel when the file changed on disk.
- **Nothing stands out** ends Review when the open page is the only active page.
- A note typed on **Done for now** is kept with the new task.

## 1.0.2

#### CHANGED

- The **outline** shows each notebook as a paper page, with page numbers, swipe to turn, and a curl when the page changes.
- **Review** starts from the notebook you choose, and the review screen shows tasks as glass cards.
- StandOut opens **TaskPaper** files, including files saved by TaskPaper.

#### NEW

- **Check for Updates** looks for a new StandOut release from the app menu.
- The app has a **StandOut** icon.

#### IMPROVED

- StandOut **reopens** the last list, and the menus include Open Recent, Save As, and Edit.

#### FIXED

- A **note** typed on a task is kept when you leave that screen with Back, Done, Done for now, or End.

# Changelog

