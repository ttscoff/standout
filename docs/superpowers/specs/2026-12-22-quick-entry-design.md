# Quick Entry

Quick Entry is a small HUD that opens from any app with a global hotkey. It adds one task, or a pasted list of lines or TaskPaper tasks, to StandOut without bringing StandOut to the foreground.

## Destination

A Quick Entry submission is added at the end of the open page of the notebook currently shown in the most recently used StandOut document. The open page is the page tagged `@open`, the page new tasks already go to. If that page has reached 30 tasks, the existing page roll applies and the new tasks start the next page.

The most recently used document is the StandOut document whose window was last active. StandOut remembers that document's path, and the notebook shown in it, so a background launch can find the same destination. If the remembered file is gone, StandOut uses the document it would otherwise reopen at launch. An untitled document that has not been saved is still a valid destination while it is open.

If the destination document has an unresolved change from disk, StandOut does not add the tasks and does not overwrite either copy. The HUD stays open and says the task wasn't added because the file changed on disk.

## Helper

A helper application is embedded in `StandOut.app` at `Contents/Library/LoginItems`. It runs in the background with no Dock icon and no menu bar item. StandOut registers it as a login item with `SMAppService`, controlled by the setting "Start Quick Entry helper at login", which is on by default.

The helper registers the global hotkey with the Carbon hotkey API, which does not require Accessibility permission. It owns the Quick Entry HUD. Pressing the hotkey while the HUD is open closes it.

The helper does not edit the TaskPaper file. It sends the submitted text to StandOut over a local connection between the two processes. If StandOut is not running, the helper launches it in the background, without activating it and without ordering its document window in front, and delivers the text once StandOut is ready to receive it.

StandOut adds the text through the destination document, using the same undo registration and autosave as an edit made in the notebook. The undo action is named "Quick Entry".

The release signing script signs the helper with Developer ID, the hardened runtime, and a secure timestamp before signing the app, so notarization accepts the embedded helper.

## HUD

The HUD is a non-activating floating panel. It can take keyboard input without activating the helper or StandOut. It appears near the top center of the screen that contains the pointer, above other windows, including full-screen apps.

The panel has one text field with the placeholder "Enter a task". The field accepts multiple lines.

- Return adds the text and closes the HUD. A single line becomes one task at the end of the open page.
- Text with more than one line, or TaskPaper text, is converted with the same rules as Paste in the notebook. Plain lines become tasks. TaskPaper tasks keep their leading dashes removed, and indented notes stay with the task above them. The result is appended to the end of the open page.
- Pasting multiple lines leaves the pasted text in the field so it can be checked before Return adds it.
- Shift-Return inserts a new line in the field.
- Escape closes the HUD and adds nothing.
- Clicking outside the HUD closes it and adds nothing.
- An empty submission does nothing and leaves the HUD open.

When the HUD closes, keyboard focus returns to the app that had it before the HUD opened. If StandOut could not add the tasks, the HUD stays open, keeps the text, and shows the reason.

## Hotkey and settings

The StandOut application menu gets **Settings…**, with Command-comma, and **Quick Entry**, which opens the HUD.

The Settings window contains:

- A shortcut recorder labeled **Quick Entry shortcut**. Clicking it and pressing a key combination records that combination. The combination must include at least one of Command, Option, or Control. The default is Control-Option-Command-Space. **Restore Default** returns to that combination.
- If the chosen combination cannot be registered because the system or another app is using it, Settings says the shortcut couldn't be registered, and the previous working shortcut stays active.
- The switch **Start Quick Entry helper at login**. Turning it off unregisters the login item and stops the helper. The **Quick Entry** menu command still opens the HUD while StandOut is running.

Changing the shortcut tells the helper to register the new combination.

## Tests

Model tests cover adding one task and a pasted list to the end of the open page, including notes and the roll onto the next page after 30 tasks. The helper, hotkey, and HUD are checked by building the app and using the shortcut from another app, with StandOut running and with StandOut quit.
