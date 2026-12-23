# StandOut

A Mac app for Mark Forster's Autofocus system.

<!--README-->

StandOut keeps one long list and helps you work it the way Autofocus asks: add anything to the end, read a page, and do the task that stands out.

It needs macOS 15 or later.

## The Autofocus system

Autofocus is Mark Forster's 2009 time management system. The original instructions are on [his site](http://markforster.squarespace.com/autofocus-system).

You keep one list of everything you have to do. As something comes to mind, you add it to the end. You do not sort it, rank it, or decide in advance whether it is worth doing. The list does that sifting as you work.

The list is read one page at a time:

1. Look over the page.
2. Read it again and stop at the first task that stands out. That feeling is the choice. You do not have to justify it.
3. Work on that task for as long as it feels right, then stop.
4. Cross the task off. If it is unfinished, write it again at the end of the list.
5. Stay with the same page and look again. Leave the page only when a pass turns up nothing that stands out.
6. Move to the next page and do the same.

If you arrive at a page and nothing stands out on the first look, the unfinished tasks on that page are dismissed. They are marked, and they are not written again at the end. This does not apply to the last page, the one you are still adding to. A dismissed task can come back later, usually rephrased, after some time has passed.

When you finish the last page, you return to the first page that still has unfinished tasks.

Appointments and anything that must happen at a set time belong on a calendar. The list is for work you can do when you reach it.

## The notebook

A StandOut document is a TaskPaper file. Each top-level list is a notebook, such as Home or Work. Notebooks sit on tabs along the side of the window. The plus tab adds another notebook. Click a notebook name to rename it.

Each notebook is a stack of paper pages. A page holds up to 30 tasks. When the open page is full, the next task starts a new page. The plus button beside the page numbers starts a new page sooner. Page numbers turn the page, and a swipe does the same.

Type a task on the page. The last line, and the first line of a new document, shows Enter a task. Return starts the next line. A blank line is not kept: Return on an empty line does nothing, and leaving the line empty removes it. Backspace at the start of a line moves to the end of the previous task or note. Tab turns the current line into a note: the line indents and the placeholder becomes Add a note. Any line that starts with a tab is a note, shown in lighter gray, and it stays with the task above it. Shift-Tab turns a note back into a task. Done tasks are crossed off and stay on the page where you finished them.

The file saves as you work. StandOut reopens the last list when you launch it. File > Open Recent shows files you opened lately. You can also open a TaskPaper file from TaskPaper or another editor.

Search hides lines that do not match. It does not change the list.

## Review

**Review** starts a pass through the notebook you are looking at. Empty lines are removed first. The page shows its tasks as cards on the same wood background as the notebook. Finished tasks are faded so they are easy to scan past. Click the task that stands out. That task opens on its own, with its notes.

- **Done** crosses the task off.
- **Done for now** lets you rephrase it. The new line goes to the end of the list, and the original is crossed off. A note you add on that screen goes with the new line.
- **Back** returns to the page and leaves the task unfinished.
- **End** leaves the review and returns to the notebook.

**Nothing stands out** leaves the page. On a first look, if nothing on a closed page stands out, the unfinished tasks on that page are dismissed. They get an orange dot. The button says how many tasks will be dismissed. The page you are still writing on is left as it is.

After the last page, the review returns to the first page that still has unfinished tasks. If the list is clear, the review says so.

## Dismissed tasks

A dismissed task stays on its page with an orange dot. **Re-enter** copies it to the end of the list so you can put it back in play. The original stays dismissed. Forster's advice is to wait a while, and to rephrase the task or break it down when you bring it back.

## Editing several tasks

**Edit** turns on checkboxes. The checkbox at the top of that column selects every task on the page. When any task is selected, that checkbox is checked, and clearing it deselects them. You can delete, check off, uncheck, copy, re-enter, or paste the checked tasks. Re-enter copies every selected task to the end of the list. Paste also accepts a TaskPaper list or a plain list with one task on each line. Undo and Redo are in the Edit menu.

## Quick Entry

**Quick Entry** opens a small panel from any app. Press Control-Option-Command-Space, or choose Quick Entry from the StandOut menu. Type a task and press Return. The task goes to the end of the open page in the notebook you were looking at. Paste several lines, or a TaskPaper list, and press Return to add them together. Indented notes stay with their task. Shift-Return adds a new line in the panel. Escape, or a click outside the panel, closes it without adding anything.

A background helper keeps the shortcut available when StandOut is closed. StandOut stays in the background when you add a task. Settings, in the StandOut menu, changes the shortcut and turns off starting the helper at login.

## Download {#download}

Open the disk image and drag StandOut to your Applications folder. Check for Updates, in the StandOut menu, looks for a newer release.

<!--JEKYLL{% download 133 %}-->
<!--GITHUB-->
Download [StandOut.dmg](https://github.com/ttscoff/standout/releases/latest/download/StandOut.dmg), or get it from the [StandOut project page](https://brettterpstra.com/projects/standout/).

The source is on [GitHub](https://github.com/ttscoff/standout). Bugs and requests go on the [issues page](https://github.com/ttscoff/standout/issues).
<!--END GITHUB-->

<!--END README-->
