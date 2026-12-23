import AppKit

final class QuickEntryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class QuickEntryTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    private var confirmingMarkedText = false

    override func keyDown(with event: NSEvent) {
        if hasMarkedText(), event.keyCode == 36 || event.keyCode == 76 {
            confirmingMarkedText = true
            super.keyDown(with: event)
            confirmingMarkedText = false
            if hasMarkedText() {
                unmarkText()
            }
            return
        }
        if hasMarkedText(), event.keyCode == 53 {
            super.keyDown(with: event)
            if hasMarkedText() {
                discardMarkedText()
            }
            return
        }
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

    override func insertNewline(_ sender: Any?) {
        if hasMarkedText() {
            unmarkText()
            return
        }
        if confirmingMarkedText {
            return
        }
        super.insertNewline(sender)
    }

    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            discardMarkedText()
        }
    }

    private func discardMarkedText() {
        let range = markedRange()
        if range.location != NSNotFound, range.length > 0 {
            insertText("", replacementRange: range)
        }
        if hasMarkedText() {
            unmarkText()
        }
    }

    override func paste(_ sender: Any?) {
        super.paste(sender)
        // Show the beginning of a pasted list so it can be checked before Return.
        scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 18),
            .foregroundColor: NSColor.placeholderTextColor
        ]
        let linePadding = textContainer?.lineFragmentPadding ?? 5
        let placeholderX = textContainerInset.width + linePadding + 4
        ("Enter a task" as NSString).draw(at: NSPoint(x: placeholderX, y: textContainerInset.height), withAttributes: attributes)
    }
}

@MainActor
final class QuickEntryPanelController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private let panel: QuickEntryPanel
    private let scroll = NSScrollView()
    private let textView = QuickEntryTextView()
    private let message = NSTextField(labelWithString: "")
    private let submit: (String, String, @escaping (QuickEntryReply) -> Void) -> Void
    private let cancelSubmission: (String) -> Void
    private var pendingSubmission: String?
    private var previousApp: NSRunningApplication?
    private var waiting = false
    private var clickMonitor: Any?
    private var submissionID = 0
    private let baseHeight: CGFloat = 92
    private let chromeHeight: CGFloat = 32
    private let baseScrollHeight: CGFloat = 60
    private lazy var messageHeight = message.heightAnchor.constraint(equalToConstant: 16)

    init(
        submit: @escaping (String, String, @escaping (QuickEntryReply) -> Void) -> Void,
        cancelSubmission: @escaping (String) -> Void = { QuickEntryPreferences.cancelSubmission($0) }
    ) {
        self.submit = submit
        self.cancelSubmission = cancelSubmission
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
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets()
        scroll.documentView = textView
        textView.delegate = self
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
        message.lineBreakMode = .byWordWrapping
        message.maximumNumberOfLines = 0
        message.cell?.wraps = true
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        message.setContentCompressionResistancePriority(.required, for: .vertical)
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
            messageHeight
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
            var frame = panel.frame
            frame.size.width = 520
            panel.setFrame(frame, display: false)
            resizeToFitText()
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
        close(cancelPending: true)
    }

    private func close(cancelPending: Bool) {
        guard panel.isVisible else { return }
        if cancelPending, waiting, let pendingSubmission {
            cancelSubmission(pendingSubmission)
        }
        pendingSubmission = nil
        submissionID += 1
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
        close()
    }

    func textDidChange(_ notification: Notification) {
        resizeToFitText()
        textView.needsDisplay = true
    }

    private func updateMessageHeight() {
        let width = max(message.bounds.width, 488)
        let text = message.stringValue as NSString
        let height: CGFloat
        if text.length == 0 {
            height = 16
        } else {
            let bounds = text.boundingRect(
                with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: message.font ?? NSFont.systemFont(ofSize: 12)]
            )
            height = max(16, ceil(bounds.height))
        }
        message.preferredMaxLayoutWidth = width
        if abs(messageHeight.constant - height) > 0.5 {
            messageHeight.constant = height
        }
    }

    private func resizeToFitText() {
        updateMessageHeight()
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
        layoutManager.ensureLayout(for: container)
        let textHeight = ceil(layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2)
        let scrollHeight = max(baseScrollHeight, textHeight)

        let screen = panel.screen ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let availableHeight = screen?.visibleFrame.height ?? 800
        let maximumHeight = max(baseHeight, floor(availableHeight * 0.6))
        let messageExtra = max(0, messageHeight.constant - 16)
        let desiredHeight = min(maximumHeight, chromeHeight + scrollHeight + messageExtra)

        scroll.hasVerticalScroller = chromeHeight + scrollHeight + messageExtra > desiredHeight

        var frame = panel.frame
        let top = frame.maxY
        let frameHeight = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: frame.width, height: desiredHeight)).height
        guard abs(frame.height - frameHeight) > 0.5 else { return }
        frame.size.height = frameHeight
        frame.origin.y = top - frameHeight
        if let visible = screen?.visibleFrame, frame.minY < visible.minY {
            frame.origin.y = visible.minY
        }
        panel.setFrame(frame, display: true)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private func submitText() {
        let text = textView.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !waiting else { return }
        waiting = true
        message.stringValue = ""
        submissionID += 1
        let currentSubmission = submissionID
        let identifier = UUID().uuidString
        pendingSubmission = identifier
        submit(text, identifier) { [weak self] reply in
            Task { @MainActor in
                guard let self, self.submissionID == currentSubmission, self.panel.isVisible else { return }
                self.waiting = false
                self.pendingSubmission = nil
                switch reply {
                case .added:
                    self.close(cancelPending: false)
                case .failed(let reason):
                    self.message.stringValue = reason
                    self.resizeToFitText()
                    self.panel.makeKeyAndOrderFront(nil)
                    self.panel.makeFirstResponder(self.textView)
                }
            }
        }
    }
}
