# Quick Entry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a global Quick Entry HUD, opened by a configurable hotkey from a background helper, that adds one task or a pasted list to the end of the open page in StandOut without bringing StandOut forward.

**Architecture:** `StandOutCore.quickEntry` appends submitted text to the open page using the existing paste conversion and page overflow. A login-item helper, `StandOutQuickEntry.app`, registers the Carbon hotkey and shows a non-activating panel. It sends the text to StandOut through a `CFMessagePort` and reads the reply. StandOut applies the entry to the most recently used document. Settings stores the shortcut in StandOut's preferences, which the helper reads.

**Tech Stack:** Swift 6, SwiftUI, AppKit, Carbon `RegisterEventHotKey`, ServiceManagement `SMAppService`, CoreFoundation message ports, Swift Testing, XcodeGen 2.49.1, macOS 15.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-12-22-quick-entry-design.md`.
- Destination: the end of the open page of the notebook currently shown in the most recently used StandOut document.
- Helper location: `StandOut.app/Contents/Library/LoginItems`.
- Helper bundle identifier: `com.ttscoff.StandOut.QuickEntry`.
- Default shortcut: Control-Option-Command-Space.
- Placeholder: "Enter a task".
- Undo action name: "Quick Entry".
- Setting label: "Start Quick Entry helper at login", on by default.
- Menu items: "Settings…" with Command-comma, and "Quick Entry".
- Conflict message: "The task wasn't added because the file changed on disk."
- Shortcut failure message: "The shortcut couldn't be registered."
- An open page holds 30 direct child tasks. Constant: `openPageLimit = 30`.
- Do not create git commits unless the user asks for one. The commit steps below are skipped until then.
- Regenerate `StandOut.xcodeproj` with `./scripts/regenerate-project.sh`, not bare `xcodegen generate`.

---

## File Structure

- Create `Sources/StandOutCore/QuickEntry.swift`: append Quick Entry text to a notebook's open page.
- Create `Tests/StandOutCoreTests/QuickEntryTests.swift`: model tests for single tasks, lists, notes, and page roll.
- Create `Shared/QuickEntryIPC.swift`: message port names, request and reply encoding, shortcut storage shared by both apps.
- Create `Shared/QuickEntryHotKey.swift`: shortcut value, display text, modifier rules.
- Create `Shared/QuickEntryPanel.swift`: the non-activating HUD used by the helper and by StandOut's menu command when the helper is off.
- Create `QuickEntryHelper/main.swift`: helper startup, hotkey, login behavior, forwarding submissions.
- Create `QuickEntryHelper/Info.plist`: background-only helper.
- Create `StandOut/QuickEntryReceiver.swift`: receive submissions, choose destination document, apply edit, remember destination.
- Create `StandOut/QuickEntrySettings.swift`: Settings window, shortcut recorder, login switch.
- Create `StandOut/QuickEntryLoginItem.swift`: register and unregister the helper.
- Modify `StandOut/AppDelegate.swift`: menus, background launch, start receiver.
- Modify `StandOut/StandOutDocument.swift`: record the active document.
- Modify `project.yml`: helper target and embedding.
- Modify `scripts/sign-release.sh`: sign the helper.
- Modify `src/_README.md`: describe Quick Entry.

---

### Task 1: Append Quick Entry text to the open page

**Files:**
- Create: `Sources/StandOutCore/QuickEntry.swift`
- Test: `Tests/StandOutCoreTests/QuickEntryTests.swift`

**Interfaces:**
- Consumes: `notebooks(in:)`, `pages(of:)`, `directTasks(of:)`, `ensureOpenPage`, `openPageChildIndex`, `mapNotebook(named:id:in:_:)`, `pastedBlocks`, `flowPageOverflow`, `hasTag`
- Produces: `public func quickEntry(_ text: String, notebook name: String, notebookID: UUID?, in document: Document) -> Document`

- [ ] **Step 1: Write the failing tests**

Create `Tests/StandOutCoreTests/QuickEntryTests.swift`:

```swift
import Testing
@testable import StandOutCore

private func entryLines(_ rows: [String]) -> String {
    rows.joined(separator: "\n") + "\n"
}

private func entryDocument(_ text: String) throws -> Document {
    try #require(openFile(text).document)
}

@Test func quickEntryAddsOneTaskAtTheEndOfTheOpenPage() throws {
    var document = try entryDocument(entryLines([
        "Home:",
        "\tPage 1:",
        "\t\t- Old",
        "\tPage 2 @open:",
        "\t\t- Alpha",
        "Work:",
        "\tPage 1 @open:",
        "\t\t- Other"
    ]))
    let home = notebooks(in: document)[0]
    document = quickEntry("Call Sam", notebook: home.name, notebookID: home.id, in: document)
    let pages = pages(of: notebooks(in: document)[0])
    #expect(directTasks(of: pages[0]).map(\.text) == ["Old"])
    #expect(directTasks(of: pages[1]).map(\.text) == ["Alpha", "Call Sam"])
    #expect(directTasks(of: pages(of: notebooks(in: document)[1])[0]).map(\.text) == ["Other"])
}

@Test func quickEntryIgnoresBlankText() throws {
    let document = try entryDocument(entryLines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let home = notebooks(in: document)[0]
    let result = quickEntry("  \n ", notebook: home.name, notebookID: home.id, in: document)
    #expect(result == document)
}

@Test func quickEntryAddsAPlainListAndTaskPaperNotes() throws {
    var document = try entryDocument(entryLines(["Home:", "\tPage 1 @open:", "\t\t- Alpha"]))
    let home = notebooks(in: document)[0]
    document = quickEntry("Milk\nEggs", notebook: home.name, notebookID: home.id, in: document)
    document = quickEntry("- Bread\n\tWhole wheat", notebook: home.name, notebookID: home.id, in: document)
    let tasks = directTasks(of: pages(of: notebooks(in: document)[0])[0])
    #expect(tasks.map(\.text) == ["Alpha", "Milk", "Eggs", "Bread"])
    #expect(serialize(document).contains("\t\t\tWhole wheat"))
}

@Test func quickEntryPastThirtyTasksStartsTheNextPage() throws {
    var rows = ["Home:", "\tPage 1 @open:"]
    for number in 1...29 {
        rows.append("\t\t- Task \(number)")
    }
    var document = try entryDocument(entryLines(rows))
    let home = notebooks(in: document)[0]
    document = quickEntry("Fits\nOverflow", notebook: home.name, notebookID: home.id, in: document)
    let pages = pages(of: notebooks(in: document)[0])
    #expect(pages.map(\.name) == ["Page 1", "Page 2"])
    #expect(directTasks(of: pages[0]).count == 30)
    #expect(directTasks(of: pages[0]).last?.text == "Fits")
    #expect(directTasks(of: pages[1]).map(\.text) == ["Overflow"])
    #expect(hasTag(pages[1].tags, "open"))
}
```

- [ ] **Step 2: Run the tests and confirm they fail**

Run: `swift test --filter QuickEntryTests`

Expected: compilation fails because `quickEntry` is not defined.

- [ ] **Step 3: Implement the function**

Create `Sources/StandOutCore/QuickEntry.swift`:

```swift
import Foundation

public func quickEntry(
    _ text: String,
    notebook name: String,
    notebookID: UUID?,
    in document: Document
) -> Document {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return document }
    let blocks = pastedBlocks(text).filter { block in
        if case .blank = block { return false }
        if case .task(let task) = block { return !isBlank(task) }
        return true
    }
    guard !blocks.isEmpty else { return document }
    return mapNotebook(named: name, id: notebookID, in: document) { notebook in
        var notebook = ensureOpenPage(notebook)
        guard let index = openPageChildIndex(in: notebook),
              case .project(var page) = notebook.children[index] else { return notebook }
        let pageID = page.id
        page.children.append(contentsOf: blocks)
        notebook.children[index] = .project(page)
        return flowPageOverflow(notebook, startingAt: pageID)
    }
}
```

- [ ] **Step 4: Run the tests**

Run: `swift test --filter QuickEntryTests`

Expected: 4 tests pass.

- [ ] **Step 5: Commit only if requested**

```bash
git add Sources/StandOutCore/QuickEntry.swift Tests/StandOutCoreTests/QuickEntryTests.swift
git commit -m "Add Quick Entry to the open page"
```

---

### Task 2: Shared shortcut and message format

**Files:**
- Create: `Shared/QuickEntryHotKey.swift`
- Create: `Shared/QuickEntryIPC.swift`

**Interfaces:**
- Produces:
  - `struct QuickEntryShortcut: Codable, Equatable` with `keyCode: UInt32`, `modifiers: UInt32`, `static let defaultShortcut`, `var display: String`, `var hasRequiredModifier: Bool`
  - `enum QuickEntryPreferences` reading and writing `com.ttscoff.StandOut` defaults
  - `enum QuickEntryMessage` with port names and encode/decode for submission and reply
  - `enum QuickEntryReply: Equatable { case added; case failed(String) }`

Carbon modifier flags: command `0x0100`, shift `0x0200`, option `0x0800`, control `0x1000`. Space key code is 49.

- [ ] **Step 1: Create the shortcut type**

Create `Shared/QuickEntryHotKey.swift`:

```swift
import AppKit
import Carbon.HIToolbox

struct QuickEntryShortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let defaultShortcut = QuickEntryShortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    var hasRequiredModifier: Bool {
        let required = UInt32(cmdKey | optionKey | controlKey)
        return modifiers & required != 0
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        text += Self.keyName(keyCode)
        return text
    }

    static func keyName(_ keyCode: UInt32) -> String {
        let names: [UInt32: String] = [
            UInt32(kVK_Space): "Space",
            UInt32(kVK_Return): "Return",
            UInt32(kVK_Tab): "Tab",
            UInt32(kVK_Escape): "Esc",
            UInt32(kVK_Delete): "Delete"
        ]
        if let name = names[keyCode] { return name }
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "Key \(keyCode)"
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return "Key \(keyCode)"
            }
            var deadKeys: UInt32 = 0
            var length = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeys,
                chars.count,
                &length,
                &chars
            )
            guard status == noErr, length > 0 else { return "Key \(keyCode)" }
            return String(utf16CodeUnits: chars, count: length).uppercased()
        }
    }
}

enum QuickEntryPreferences {
    static let suite = "com.ttscoff.StandOut"
    static let shortcutKey = "quickEntryShortcut"
    static let loginKey = "quickEntryHelperAtLogin"
    static let documentPathKey = "quickEntryDocumentPath"
    static let notebookIDKey = "quickEntryNotebookID"
    static let notebookNameKey = "quickEntryNotebookName"
    static let shortcutChanged = Notification.Name("com.ttscoff.StandOut.quickEntryShortcutChanged")
    static let showHUD = Notification.Name("com.ttscoff.StandOut.showQuickEntry")

    static var defaults: UserDefaults {
        UserDefaults(suiteName: suite) ?? .standard
    }

    static func shortcut() -> QuickEntryShortcut {
        guard let data = defaults.data(forKey: shortcutKey),
              let shortcut = try? JSONDecoder().decode(QuickEntryShortcut.self, from: data) else {
            return .defaultShortcut
        }
        return shortcut
    }

    static func save(shortcut: QuickEntryShortcut) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: shortcutKey)
        DistributedNotificationCenter.default().postNotificationName(
            shortcutChanged,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    static var helperAtLogin: Bool {
        get {
            if defaults.object(forKey: loginKey) == nil { return true }
            return defaults.bool(forKey: loginKey)
        }
        set { defaults.set(newValue, forKey: loginKey) }
    }
}
```

- [ ] **Step 2: Create the message format**

Create `Shared/QuickEntryIPC.swift`:

```swift
import Foundation

enum QuickEntryReply: Equatable {
    case added
    case failed(String)
}

enum QuickEntryMessage {
    static let portName = "com.ttscoff.StandOut.quickentry" as CFString
    static let helperPortName = "com.ttscoff.StandOut.QuickEntry.control" as CFString

    static func encodeSubmission(_ text: String) -> Data {
        (try? JSONEncoder().encode(["text": text])) ?? Data()
    }

    static func decodeSubmission(_ data: Data) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: data))?["text"]
    }

    static func encodeReply(_ reply: QuickEntryReply) -> Data {
        switch reply {
        case .added:
            return (try? JSONEncoder().encode(["status": "added"])) ?? Data()
        case .failed(let message):
            return (try? JSONEncoder().encode(["status": "failed", "message": message])) ?? Data()
        }
    }

    static func decodeReply(_ data: Data?) -> QuickEntryReply {
        guard let data,
              let object = try? JSONDecoder().decode([String: String].self, from: data) else {
            return .failed("StandOut didn't respond.")
        }
        if object["status"] == "added" { return .added }
        return .failed(object["message"] ?? "The task wasn't added.")
    }
}
```

- [ ] **Step 3: Confirm both files compile as part of later targets**

These files are compiled by the app targets added in Task 4. No separate test target includes `Shared`.

---

### Task 3: Quick Entry HUD

**Files:**
- Create: `Shared/QuickEntryPanel.swift`

**Interfaces:**
- Consumes: nothing from earlier tasks except reply text
- Produces: `final class QuickEntryPanelController`, with `init(submit: @escaping (String, @escaping (QuickEntryReply) -> Void) -> Void)`, `func toggle()`, `func show()`, `func close()`

- [ ] **Step 1: Create the panel**

Create `Shared/QuickEntryPanel.swift`:

```swift
import AppKit

final class QuickEntryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class QuickEntryTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            if event.modifierFlags.contains(.shift) {
                insertNewline(nil)
            } else {
                onSubmit?()
            }
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        ("Enter a task" as NSString).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height), withAttributes: attributes)
    }
}

@MainActor
final class QuickEntryPanelController: NSObject, NSWindowDelegate {
    private let panel: QuickEntryPanel
    private let textView = QuickEntryTextView()
    private let message = NSTextField(labelWithString: "")
    private let submit: (String, @escaping (QuickEntryReply) -> Void) -> Void
    private var previousApp: NSRunningApplication?
    private var waiting = false
    private var clickMonitor: Any?

    init(submit: @escaping (String, @escaping (QuickEntryReply) -> Void) -> Void) {
        self.submit = submit
        panel = QuickEntryPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 92),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView, .hudWindow],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.documentView = textView
        textView.font = .systemFont(ofSize: 18)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.autoresizingMask = [.width]
        textView.onSubmit = { [weak self] in self?.submitText() }
        textView.onCancel = { [weak self] in self?.close() }
        message.translatesAutoresizingMaskIntoConstraints = false
        message.textColor = .systemRed
        message.font = .systemFont(ofSize: 12)
        content.addSubview(scroll)
        content.addSubview(message)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            scroll.bottomAnchor.constraint(equalTo: message.topAnchor, constant: -2),
            message.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            message.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            message.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            message.heightAnchor.constraint(equalToConstant: 16)
        ])
        panel.contentView = content
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        if panel.isVisible {
            close()
        } else {
            show()
        }
    }

    func show() {
        previousApp = NSWorkspace.shared.frontmostApplication
        if !panel.isVisible {
            textView.string = ""
            message.stringValue = ""
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            let size = panel.frame.size
            let origin = NSPoint(
                x: frame.midX - size.width / 2,
                y: frame.maxY - size.height - frame.height * 0.18
            )
            panel.setFrameOrigin(origin)
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        if clickMonitor == nil {
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.close()
            }
        }
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        textView.string = ""
        message.stringValue = ""
        waiting = false
        if let previousApp, previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier,
           !previousApp.isActive {
            previousApp.activate()
        }
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        if !waiting {
            close()
        }
    }

    private func submitText() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !waiting else { return }
        waiting = true
        message.stringValue = ""
        submit(text) { [weak self] reply in
            guard let self else { return }
            self.waiting = false
            switch reply {
            case .added:
                self.close()
            case .failed(let reason):
                self.message.stringValue = reason
                self.panel.makeKeyAndOrderFront(nil)
                self.panel.makeFirstResponder(self.textView)
            }
        }
    }
}
```

A non-activating panel does not activate its process, so the previous application normally stays active. The activation call only runs if that application lost active status.

---

### Task 4: Helper target, login item, and embedding

**Files:**
- Create: `QuickEntryHelper/main.swift`
- Create: `QuickEntryHelper/Info.plist`
- Create: `StandOut/QuickEntryLoginItem.swift`
- Modify: `project.yml`
- Modify: `scripts/sign-release.sh`
- Modify: `scripts/regenerate-project.sh`

**Interfaces:**
- Consumes: `QuickEntryPanelController`, `QuickEntryPreferences`, `QuickEntryMessage`, `QuickEntryShortcut`
- Produces: embedded helper at `StandOut.app/Contents/Library/LoginItems/StandOutQuickEntry.app`, `QuickEntryLoginItem.apply(enabled:)`

- [ ] **Step 1: Add the helper Info.plist**

Create `QuickEntryHelper/Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$(EXECUTABLE_NAME)</string>
  <key>CFBundleIdentifier</key>
  <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
  <key>CFBundleName</key>
  <string>StandOut Quick Entry</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$(MARKETING_VERSION)</string>
  <key>CFBundleVersion</key>
  <string>$(CURRENT_PROJECT_VERSION)</string>
  <key>LSMinimumSystemVersion</key>
  <string>$(MACOSX_DEPLOYMENT_TARGET)</string>
  <key>LSUIElement</key>
  <true/>
  <key>LSBackgroundOnly</key>
  <false/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
```

- [ ] **Step 2: Add the helper target to project.yml**

Add this target after the `StandOut` target in `project.yml`:

```yaml
  StandOutQuickEntry:
    type: application
    platform: macOS
    sources:
      - path: QuickEntryHelper
      - path: Shared
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.ttscoff.StandOut.QuickEntry
        PRODUCT_NAME: StandOutQuickEntry
        GENERATE_INFOPLIST_FILE: NO
        INFOPLIST_FILE: QuickEntryHelper/Info.plist
        CODE_SIGNING_ALLOWED: NO
        CODE_SIGNING_REQUIRED: NO
        ENABLE_APP_SANDBOX: NO
        MACOSX_DEPLOYMENT_TARGET: "15.0"
        SWIFT_VERSION: "6.0"
        MARKETING_VERSION: "1.0.7"
        CURRENT_PROJECT_VERSION: "8"
        SKIP_INSTALL: YES
```

Add to the StandOut target:

```yaml
    sources:
      - path: StandOut
        excludes:
          - Fonts/**
      - path: StandOut/Fonts
        buildPhase: resources
      - path: StandOut.icon
        buildPhase: resources
      - path: Shared
    dependencies:
      - package: StandOutCore
        product: StandOutCore
      - package: Sparkle
        product: Sparkle
        embed: false
      - target: StandOutQuickEntry
        embed: true
        codeSign: false
        copy:
          destination: wrapper
          subpath: Contents/Library/LoginItems
```

Keep the existing comment about `StandOut.icon`. Keep the Sparkle dependency and embed script.

- [ ] **Step 3: Write the helper**

Create `QuickEntryHelper/main.swift`:

```swift
import AppKit
import Carbon.HIToolbox

@main
enum QuickEntryHelperMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = HelperDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}

@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    private var hotKeyRef: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var panel: QuickEntryPanelController!
    private var controlPort: CFMessagePort?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = QuickEntryPanelController { text, completion in
            QuickEntrySender.send(text, completion: completion)
        }
        installHandler()
        register(QuickEntryPreferences.shortcut())
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(shortcutChanged),
            name: QuickEntryPreferences.shortcutChanged,
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(showFromMenu),
            name: QuickEntryPreferences.showHUD,
            object: nil
        )
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        controlPort = CFMessagePortCreateLocal(nil, QuickEntryMessage.helperPortName, { _, _, _, info in
            if let info {
                let delegate = Unmanaged<HelperDelegate>.fromOpaque(info).takeUnretainedValue()
                DispatchQueue.main.async { delegate.panel.toggle() }
            }
            return nil
        }, &context, nil)
        if let controlPort {
            let source = CFMessagePortCreateRunLoopSource(nil, controlPort, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    @objc private func shortcutChanged() {
        register(QuickEntryPreferences.shortcut())
    }

    @objc private func showFromMenu() {
        panel.toggle()
    }

    private func installHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let delegate = Unmanaged<HelperDelegate>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { delegate.panel.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    @discardableResult
    func register(_ shortcut: QuickEntryShortcut) -> Bool {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        let identifier = EventHotKeyID(signature: OSType(0x53545145), id: 1)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, identifier, GetApplicationEventTarget(), 0, &reference)
        if status == noErr {
            hotKeyRef = reference
            QuickEntryPreferences.defaults.set(true, forKey: "quickEntryShortcutRegistered")
            return true
        }
        QuickEntryPreferences.defaults.set(false, forKey: "quickEntryShortcutRegistered")
        return false
    }
}

enum QuickEntrySender {
    static func send(_ text: String, completion: @escaping (QuickEntryReply) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            if CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) == nil {
                launchStandOut()
                let deadline = Date().addingTimeInterval(8)
                while CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) == nil, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
            guard let port = CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) else {
                DispatchQueue.main.async { completion(.failed("StandOut couldn't be opened.")) }
                return
            }
            var response: Unmanaged<CFData>?
            let data = QuickEntryMessage.encodeSubmission(text) as CFData
            let status = CFMessagePortSendRequest(port, 1, data, 10, 10, CFRunLoopMode.defaultMode.rawValue, &response)
            let reply: QuickEntryReply
            if status == kCFMessagePortSuccess {
                reply = QuickEntryMessage.decodeReply(response?.takeRetainedValue() as Data?)
            } else {
                reply = .failed("StandOut didn't respond.")
            }
            DispatchQueue.main.async { completion(reply) }
        }
    }

    private static func launchStandOut() {
        let helper = Bundle.main.bundleURL
        let appURL = helper
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard appURL.pathExtension == "app" else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.arguments = ["--quick-entry-background"]
        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, _ in
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 8)
    }
}
```

- [ ] **Step 4: Register the login item from StandOut**

Create `StandOut/QuickEntryLoginItem.swift`:

```swift
import Foundation
import ServiceManagement

enum QuickEntryLoginItem {
    static let identifier = "com.ttscoff.StandOut.QuickEntry"

    static var service: SMAppService {
        SMAppService.loginItem(identifier: identifier)
    }

    static func apply(enabled: Bool) {
        do {
            if enabled {
                if service.status != .enabled {
                    try service.register()
                }
            } else if service.status == .enabled {
                try service.unregister()
            }
        } catch {
            NSLog("Quick Entry login item: \(error.localizedDescription)")
        }
    }
}
```

- [ ] **Step 5: Keep regeneration and sign the helper**

`scripts/regenerate-project.sh` already restores the icon type. Run it after editing `project.yml`.

In `scripts/sign-release.sh`, before `sign "$APP"`, add:

```bash
HELPER="$APP/Contents/Library/LoginItems/StandOutQuickEntry.app"
if [[ ! -d "$HELPER" ]]; then
  echo "error: missing $HELPER" >&2
  exit 1
fi
echo "→ signing Quick Entry helper"
sign "$HELPER"
require_developer_id "$HELPER"
```

- [ ] **Step 6: Generate and build**

Run:

```bash
./scripts/regenerate-project.sh
xcodebuild -project StandOut.xcodeproj -scheme StandOut -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build CODE_SIGNING_ALLOWED=NO
ls build/DerivedData/Build/Products/Debug/StandOut.app/Contents/Library/LoginItems
```

Expected: `** BUILD SUCCEEDED **` and `StandOutQuickEntry.app` listed. If XcodeGen places the helper elsewhere, add a copy-files phase that copies `StandOutQuickEntry.app` to `Contents/Library/LoginItems`.

The build can fail until Task 5 supplies the receiver only if the main app references it. The helper itself does not reference the receiver.

---

### Task 5: Receive entries in StandOut

**Files:**
- Create: `StandOut/QuickEntryReceiver.swift`
- Modify: `StandOut/AppDelegate.swift`
- Modify: `StandOut/StandOutDocument.swift`

**Interfaces:**
- Consumes: `quickEntry(_:notebook:notebookID:in:)`, `addressedNotebook`, `QuickEntryMessage`, `QuickEntryPreferences`, `autosavedDocumentURLs`
- Produces: `QuickEntryReceiver.shared.start()`, background launch that does not show document windows

- [ ] **Step 1: Create the receiver**

Create `StandOut/QuickEntryReceiver.swift`:

```swift
import AppKit
import StandOutCore

@MainActor
final class QuickEntryReceiver {
    static let shared = QuickEntryReceiver()
    private var port: CFMessagePort?
    private weak var lastDocument: StandOutDocument?

    func start() {
        guard port == nil else { return }
        var context = CFMessagePortContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        port = CFMessagePortCreateLocal(nil, QuickEntryMessage.portName, { _, _, data, info in
            guard let info else { return nil }
            let receiver = Unmanaged<QuickEntryReceiver>.fromOpaque(info).takeUnretainedValue()
            let text = data.flatMap { QuickEntryMessage.decodeSubmission($0 as Data) } ?? ""
            let reply = MainActor.assumeIsolated {
                receiver.add(text)
            }
            return Unmanaged.passRetained(QuickEntryMessage.encodeReply(reply) as CFData)
        }, &context, nil)
        if let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let window = notification.object as? NSWindow,
                      let document = window.windowController?.document as? StandOutDocument else { return }
                self?.remember(document)
            }
        }
    }

    func remember(_ document: StandOutDocument) {
        lastDocument = document
        let defaults = QuickEntryPreferences.defaults
        if let path = document.fileURL?.path {
            defaults.set(path, forKey: QuickEntryPreferences.documentPathKey)
        }
        if let id = document.state.caretNotebookID {
            defaults.set(id.uuidString, forKey: QuickEntryPreferences.notebookIDKey)
        }
        if let name = document.state.caretNotebook {
            defaults.set(name, forKey: QuickEntryPreferences.notebookNameKey)
        }
    }

    func add(_ text: String) -> QuickEntryReply {
        guard let document = destinationDocument() else {
            return .failed("StandOut has no document to add to.")
        }
        document.commitPendingTextForQuickEntry()
        if document.state.showConflict {
            return .failed("The task wasn't added because the file changed on disk.")
        }
        guard let model = document.state.file.document else {
            return .failed("The task wasn't added because the document couldn't be read.")
        }
        let defaults = QuickEntryPreferences.defaults
        let storedID = defaults.string(forKey: QuickEntryPreferences.notebookIDKey).flatMap(UUID.init(uuidString:))
        let storedName = defaults.string(forKey: QuickEntryPreferences.notebookNameKey)
        let sameDocument = lastDocument === document || document.fileURL?.path == defaults.string(forKey: QuickEntryPreferences.documentPathKey)
        let notebook = addressedNotebook(
            caretName: sameDocument ? (document.state.caretNotebook ?? storedName) : document.state.caretNotebook,
            caretID: sameDocument ? (document.state.caretNotebookID ?? storedID) : document.state.caretNotebookID,
            in: model
        )
        guard let notebook else {
            return .failed("The task wasn't added because the document has no notebook.")
        }
        let before = model
        document.editDocument(actionName: "Quick Entry") { doc in
            doc = quickEntry(text, notebook: notebook.name, notebookID: notebook.id, in: doc)
        }
        guard document.state.file.document != before else {
            return .failed("The task wasn't added.")
        }
        remember(document)
        return .added
    }

    private func destinationDocument() -> StandOutDocument? {
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? StandOutDocument }
        if let lastDocument, documents.contains(where: { $0 === lastDocument }) {
            return lastDocument
        }
        if let path = QuickEntryPreferences.defaults.string(forKey: QuickEntryPreferences.documentPathKey) {
            if let open = documents.first(where: { $0.fileURL?.path == path }) {
                return open
            }
            if FileManager.default.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                if let opened = try? NSDocumentController.shared.openDocument(withContentsOf: url, display: !QuickEntryLaunch.background) {
                    return opened as? StandOutDocument
                }
            }
        }
        if let current = NSDocumentController.shared.currentDocument as? StandOutDocument {
            return current
        }
        if let first = documents.first {
            return first
        }
        if let url = autosavedDocumentURLs().first,
           let opened = try? NSDocumentController.shared.openDocument(withContentsOf: url, display: !QuickEntryLaunch.background) {
            return opened as? StandOutDocument
        }
        return NSDocumentController.shared.openUntitledDocumentAndDisplay(!QuickEntryLaunch.background) as? StandOutDocument
    }
}

enum QuickEntryLaunch {
    static var background = CommandLine.arguments.contains("--quick-entry-background")
}
```

`openDocument(withContentsOf:display:)` throws. If the compiler rejects `try?` because of the completion-handler overload, use:

```swift
let opened = try? NSDocumentController.shared.makeDocument(withContentsOf: url, ofType: taskPaperType)
if let opened {
    NSDocumentController.shared.addDocument(opened)
    if !QuickEntryLaunch.background {
        opened.makeWindowControllers()
        opened.showWindows()
    }
    return opened as? StandOutDocument
}
```

In `StandOutDocument`, change `commitPendingText` from `private` to internal and add:

```swift
func commitPendingTextForQuickEntry() {
    commitPendingText()
}
```

- [ ] **Step 2: Start the receiver and keep background launches hidden**

In `AppDelegate.applicationDidFinishLaunching`, call:

```swift
QuickEntryReceiver.shared.start()
if QuickEntryPreferences.helperAtLogin {
    QuickEntryLoginItem.apply(enabled: true)
}
```

Change untitled opening and autosave reopening so a background launch does not display windows:

```swift
func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
    if QuickEntryLaunch.background { return false }
    return autosavedDocumentURLs().isEmpty
}
```

In `reopenAutosaveIfNothingOpened`, pass `display: !QuickEntryLaunch.background` to `reopenDocument`. If nothing opened and the launch is a background launch, call `openUntitledDocumentAndDisplay(false)` instead of `newDocument`.

Hide windows that restoration shows during a background launch. In `applicationDidFinishLaunching`:

```swift
if QuickEntryLaunch.background {
    for window in NSApp.windows where window.isVisible {
        window.orderOut(nil)
    }
}
```

Repeat that hide on the next main-queue turn, after restoration finishes.

Change `autosavedDocumentURLs()` from `private` to internal so the receiver can call it.

- [ ] **Step 3: Build**

Run:

```bash
xcodebuild -project StandOut.xcodeproj -scheme StandOut -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build CODE_SIGNING_ALLOWED=NO
swift test
```

Expected: build succeeds and package tests pass.

---

### Task 6: Settings, shortcut recorder, and menu commands

**Files:**
- Create: `StandOut/QuickEntrySettings.swift`
- Modify: `StandOut/AppDelegate.swift`
- Modify: `Shared/QuickEntryPanel.swift` only if the menu fallback needs a submission path in StandOut

**Interfaces:**
- Consumes: `QuickEntryPreferences`, `QuickEntryShortcut`, `QuickEntryLoginItem`, `QuickEntryReceiver`, `QuickEntryPanelController`
- Produces: Settings window and menu items "Settings…" and "Quick Entry"

- [ ] **Step 1: Create Settings**

Create `StandOut/QuickEntrySettings.swift`:

```swift
import AppKit
import SwiftUI

final class ShortcutRecorderView: NSView {
    var shortcut = QuickEntryPreferences.shortcut() {
        didSet { needsDisplay = true }
    }
    var onChange: ((QuickEntryShortcut) -> Void)?
    private var recording = false

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        recording = true
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            recording = false
            needsDisplay = true
            return
        }
        let candidate = QuickEntryShortcut(
            keyCode: UInt32(event.keyCode),
            modifiers: QuickEntryShortcut.carbonModifiers(from: event.modifierFlags)
        )
        guard candidate.hasRequiredModifier else {
            NSSound.beep()
            return
        }
        recording = false
        onChange?(candidate)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.controlBackgroundColor.setFill()
        path.fill()
        (recording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.stroke()
        let text = recording ? "Type shortcut" : shortcut.display
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: NSColor.labelColor
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(
            at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
            withAttributes: attributes
        )
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: QuickEntryShortcut
    var onChange: (QuickEntryShortcut) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let view = ShortcutRecorderView()
        view.shortcut = shortcut
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ShortcutRecorderView, context: Context) {
        view.shortcut = shortcut
        view.onChange = onChange
    }
}

struct QuickEntrySettingsView: View {
    @State private var shortcut = QuickEntryPreferences.shortcut()
    @State private var login = QuickEntryPreferences.helperAtLogin
    @State private var error = ""

    var body: some View {
        Form {
            HStack {
                Text("Quick Entry shortcut")
                ShortcutRecorder(shortcut: $shortcut) { candidate in
                    apply(candidate)
                }
                .frame(width: 150, height: 26)
                Button("Restore Default") {
                    apply(.defaultShortcut)
                }
            }
            if !error.isEmpty {
                Text(error)
                    .foregroundStyle(.red)
            }
            Toggle("Start Quick Entry helper at login", isOn: $login)
                .onChange(of: login) { _, enabled in
                    QuickEntryPreferences.helperAtLogin = enabled
                    QuickEntryLoginItem.apply(enabled: enabled)
                }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func apply(_ candidate: QuickEntryShortcut) {
        let previous = QuickEntryPreferences.shortcut()
        QuickEntryPreferences.save(shortcut: candidate)
        shortcut = candidate
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if QuickEntryPreferences.defaults.object(forKey: "quickEntryShortcutRegistered") as? Bool == false,
               QuickEntryPreferences.helperAtLogin {
                QuickEntryPreferences.save(shortcut: previous)
                shortcut = previous
                error = "The shortcut couldn't be registered."
            } else {
                error = ""
            }
        }
    }
}

@MainActor
final class QuickEntrySettingsWindow {
    static let shared = QuickEntrySettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: QuickEntrySettingsView())
            let window = NSWindow(contentViewController: controller)
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
final class QuickEntryCommands: NSObject {
    static let shared = QuickEntryCommands()
    private lazy var panel = QuickEntryPanelController { text, completion in
        completion(QuickEntryReceiver.shared.add(text))
    }

    @objc func showSettings(_ sender: Any?) {
        QuickEntrySettingsWindow.shared.show()
    }

    @objc func showQuickEntry(_ sender: Any?) {
        if QuickEntryPreferences.helperAtLogin,
           let helper = CFMessagePortCreateRemote(nil, QuickEntryMessage.helperPortName) {
            _ = CFMessagePortSendRequest(helper, 1, nil, 1, 1, nil, nil)
            return
        }
        panel.toggle()
    }
}
```

If the helper is enabled but not running, `CFMessagePortCreateRemote` returns nil and the menu command uses StandOut's own panel.

Registration status is written by the helper. If the helper is off, changing the shortcut does not show a registration error. When the helper starts later, it registers the saved shortcut.

- [ ] **Step 2: Add menu items**

In `installStandOutMenus`, in the application menu, before "Check for Updates…", add:

```swift
let quickEntry = appMenu.addItem(
    withTitle: "Quick Entry",
    action: #selector(QuickEntryCommands.showQuickEntry(_:)),
    keyEquivalent: ""
)
quickEntry.target = QuickEntryCommands.shared
appMenu.addItem(.separator())
let settings = appMenu.addItem(
    withTitle: "Settings…",
    action: #selector(QuickEntryCommands.showSettings(_:)),
    keyEquivalent: ","
)
settings.target = QuickEntryCommands.shared
appMenu.addItem(.separator())
```

- [ ] **Step 3: Build**

Run:

```bash
./scripts/regenerate-project.sh
xcodebuild -project StandOut.xcodeproj -scheme StandOut -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build CODE_SIGNING_ALLOWED=NO
```

Expected: `** BUILD SUCCEEDED **`.

---

### Task 7: Documentation and manual check

**Files:**
- Modify: `src/_README.md`

- [ ] **Step 1: Document Quick Entry**

Before `## Download` in `src/_README.md`, add:

```markdown
## Quick Entry

**Quick Entry** opens a small panel from any app. Press Control-Option-Command-Space, or choose Quick Entry from the StandOut menu. Type a task and press Return. The task goes to the end of the open page in the notebook you were looking at. Paste several lines, or a TaskPaper list, and press Return to add them together. Indented notes stay with their task. Shift-Return adds a new line in the panel. Escape, or a click outside the panel, closes it without adding anything.

A background helper keeps the shortcut available when StandOut is closed. StandOut stays in the background when you add a task. Settings, in the StandOut menu, changes the shortcut and turns off starting the helper at login.
```

- [ ] **Step 2: Run tests and build**

```bash
swift test
xcodebuild -project StandOut.xcodeproj -scheme StandOut -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build CODE_SIGNING_ALLOWED=NO
```

Expected: tests pass and the build succeeds.

- [ ] **Step 3: Check the behavior by hand**

1. Launch the built StandOut. Confirm the helper is running with `pgrep -fl StandOutQuickEntry`.
2. Switch to another app. Press Control-Option-Command-Space. The HUD appears, and StandOut's window does not come forward.
3. Type a task and press Return. The task is at the end of the open page of the notebook that was showing.
4. Open the HUD, paste three lines, and confirm they remain in the field. Press Return. All three are added.
5. Paste TaskPaper text with an indented note. The note stays under its task.
6. Press Escape. Nothing is added. Open it again and click outside. Nothing is added.
7. Quit StandOut. From another app, press the shortcut and add a task. StandOut starts without coming forward, and the task is in the list.
8. Open Settings. Record a different shortcut that includes Command, Option, or Control. Use it from another app. Restore Default.
9. Turn off "Start Quick Entry helper at login". The helper stops. Choose Quick Entry from the StandOut menu while StandOut is running. The HUD opens.
10. Undo in StandOut reverses a Quick Entry addition, and the undo menu says "Undo Quick Entry".

---

## Spec coverage

- Destination and page roll: Task 1 and Task 5.
- Remembered document and notebook: Task 5.
- Disk conflict: Task 5.
- Embedded helper and login item: Task 4.
- Carbon hotkey: Task 4.
- Submission sent to StandOut, background launch: Task 4 and Task 5.
- Undo name: Task 5.
- Helper signing: Task 4.
- HUD behavior: Task 3.
- Settings, shortcut, menu: Task 6.
- Model tests: Task 1.
- Manual checks: Task 7.
