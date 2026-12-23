import AppKit
import SwiftUI

final class ShortcutRecorderView: NSView {
    var shortcut = QuickEntryPreferences.shortcut() {
        didSet {
            needsDisplay = true
            updateAccessibility()
        }
    }
    var onChange: ((QuickEntryShortcut) -> Void)?
    private var recording = false {
        didSet { updateAccessibility() }
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Quick Entry shortcut")
        updateAccessibility()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Quick Entry shortcut")
        updateAccessibility()
    }

    private func updateAccessibility() {
        setAccessibilityValue(recording ? "Type shortcut" : shortcut.display)
    }

    override func accessibilityPerformPress() -> Bool {
        window?.makeFirstResponder(self)
        recording = true
        needsDisplay = true
        return true
    }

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

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While recording, combinations such as Command-comma belong to the
        // recorder instead of the menu.
        guard recording, window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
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
        shortcut = candidate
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

@MainActor
final class QuickEntrySettingsModel: ObservableObject {
    static let shared = QuickEntrySettingsModel()

    @Published var shortcut = QuickEntryPreferences.shortcut()
    @Published var login = QuickEntryPreferences.helperAtLogin
    @Published var error = ""

    /// The request whose result Settings is waiting for.
    private var pendingRequest: Int?
    private var checkCount = 0
    private var workingShortcut = QuickEntryPreferences.activeShortcut() ?? QuickEntryPreferences.shortcut()

    private init() {}

    func reload() {
        if pendingRequest == nil {
            shortcut = QuickEntryPreferences.shortcut()
        }
        login = QuickEntryPreferences.helperAtLogin
    }

    func setLogin(_ enabled: Bool) {
        login = enabled
        QuickEntryPreferences.helperAtLogin = enabled
        QuickEntryLoginItem.apply(enabled: enabled)
        if !enabled {
            stopHelper()
            error = ""
        }
    }

    func apply(_ candidate: QuickEntryShortcut) {
        guard candidate.hasRequiredModifier else {
            NSSound.beep()
            return
        }
        let previousWorking = QuickEntryPreferences.activeShortcut() ?? workingShortcut
        workingShortcut = previousWorking
        let request = QuickEntryPreferences.beginShortcutRequest(candidate)
        pendingRequest = request
        checkCount = 0
        shortcut = candidate
        error = ""
        scheduleCheck(request: request, candidate: candidate, previousWorking: previousWorking, after: 0.4)
    }

    private func scheduleCheck(
        request: Int,
        candidate: QuickEntryShortcut,
        previousWorking: QuickEntryShortcut,
        after delay: TimeInterval
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.check(request: request, candidate: candidate, previousWorking: previousWorking)
        }
    }

    private func check(request: Int, candidate: QuickEntryShortcut, previousWorking: QuickEntryShortcut) {
        // A newer change replaced this request, so its result must not change
        // the shortcut that is chosen now.
        guard pendingRequest == request,
              QuickEntryPreferences.shortcutRequest == request else {
            return
        }

        if !QuickEntryPreferences.helperAtLogin || !helperIsRunning {
            // The helper is off, so it cannot report a registration failure.
            // When it starts later, it registers the saved shortcut.
            pendingRequest = nil
            workingShortcut = candidate
            error = ""
            return
        }

        guard let result = QuickEntryPreferences.registrationResult(),
              result.request == request,
              result.shortcut == candidate else {
            // The helper has not answered this request yet. An older result
            // belongs to an earlier registration and is ignored.
            // Keep waiting for this request's result. A result that arrives
            // late still updates the displayed shortcut and the error.
            checkCount += 1
            let delay: TimeInterval = checkCount < 30 ? 0.1 : 0.5
            scheduleCheck(request: request, candidate: candidate, previousWorking: previousWorking, after: delay)
            return
        }

        pendingRequest = nil
        if result.registered {
            workingShortcut = candidate
            shortcut = candidate
            error = ""
            return
        }

        let restored = result.activeShortcut ?? previousWorking
        workingShortcut = restored
        QuickEntryPreferences.beginShortcutRequest(restored)
        shortcut = restored
        error = "The shortcut couldn't be registered."
    }

    private var helperIsRunning: Bool {
        if CFMessagePortCreateRemote(nil, QuickEntryMessage.helperPortName) != nil {
            return true
        }
        return !NSRunningApplication.runningApplications(
            withBundleIdentifier: QuickEntryLoginItem.identifier
        ).isEmpty
    }

    private func stopHelper() {
        for application in NSRunningApplication.runningApplications(
            withBundleIdentifier: QuickEntryLoginItem.identifier
        ) {
            if !application.terminate() {
                application.forceTerminate()
            }
        }
    }
}

struct QuickEntrySettingsView: View {
    @ObservedObject private var model = QuickEntrySettingsModel.shared

    var body: some View {
        Form {
            HStack {
                Text("Quick Entry shortcut")
                ShortcutRecorder(shortcut: $model.shortcut) { candidate in
                    model.apply(candidate)
                }
                .frame(width: 150, height: 26)
                Button("Restore Default") {
                    model.apply(.defaultShortcut)
                }
            }
            if !model.error.isEmpty {
                Text(model.error)
                    .foregroundStyle(.red)
            }
            Toggle("Start Quick Entry helper at login", isOn: Binding(
                get: { model.login },
                set: { model.setLogin($0) }
            ))
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            model.reload()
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
        QuickEntrySettingsModel.shared.reload()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

@MainActor
final class QuickEntryCommands: NSObject {
    static let shared = QuickEntryCommands()
    private lazy var panel = QuickEntryPanelController { text, identifier, completion in
        completion(QuickEntryReceiver.shared.add(text, id: identifier))
    }

    @objc func showSettings(_ sender: Any?) {
        QuickEntrySettingsWindow.shared.show()
    }

    @objc func showQuickEntry(_ sender: Any?) {
        if QuickEntryPreferences.helperAtLogin,
           let helper = CFMessagePortCreateRemote(nil, QuickEntryMessage.helperPortName) {
            let status = CFMessagePortSendRequest(helper, 1, nil, 1, 1, nil, nil)
            if status == kCFMessagePortSuccess {
                return
            }
        }
        panel.toggle()
    }
}
