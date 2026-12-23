import AppKit
import Carbon.HIToolbox

// A file named main.swift is the module's top-level code, so @main cannot be
// used here. This starts the helper the same way the @main entry point did.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = HelperDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    private var hotKeyRef: EventHotKeyRef?
    private var activeShortcut: QuickEntryShortcut?
    private var nextHotKeyID: UInt32 = 1
    private var handler: EventHandlerRef?
    private var panel: QuickEntryPanelController!
    private var controlPort: CFMessagePort?

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = QuickEntryPanelController(
            submit: { text, identifier, completion in
                QuickEntrySender.send(text, id: identifier, completion: completion)
            },
            cancelSubmission: { identifier in
                QuickEntrySender.cancel(identifier)
            }
        )
        installHandler()
        let savedShortcut = QuickEntryPreferences.shortcut()
        if !register(savedShortcut, request: QuickEntryPreferences.shortcutRequest),
           let previous = QuickEntryPreferences.activeShortcut(),
           previous != savedShortcut,
           register(previous, request: QuickEntryPreferences.shortcutRequest) {
            // The saved shortcut could not be registered when the helper
            // started, so the previous working shortcut stays active and saved.
            QuickEntryPreferences.storeWithoutNotifying(shortcut: previous)
        }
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
        let requested = QuickEntryPreferences.requestedShortcut()
        register(requested.shortcut, request: requested.request)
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
    func register(_ shortcut: QuickEntryShortcut, request: Int) -> Bool {
        let registered = attemptRegistration(shortcut)
        if registered {
            QuickEntryPreferences.save(activeShortcut: shortcut)
        } else if let activeShortcut,
                  QuickEntryPreferences.requestedShortcut().request == request,
                  QuickEntryPreferences.shortcutRequest == request,
                  QuickEntryPreferences.shortcut() == shortcut {
            // The requested combination is not active. Keep the saved shortcut
            // equal to the previous working shortcut that is still registered.
            QuickEntryPreferences.storeWithoutNotifying(shortcut: activeShortcut)
        }
        QuickEntryPreferences.save(registrationResult: QuickEntryRegistrationResult(
            request: request,
            shortcut: shortcut,
            registered: registered,
            activeShortcut: activeShortcut
        ))
        return registered
    }

    private func attemptRegistration(_ shortcut: QuickEntryShortcut) -> Bool {
        if hotKeyRef != nil, activeShortcut == shortcut {
            return true
        }
        // Register the new combination before releasing the current one, so a
        // combination that cannot be registered leaves the previous working
        // shortcut active.
        if usesEnabledSystemShortcut(shortcut) {
            return false
        }
        nextHotKeyID &+= 1
        let identifier = EventHotKeyID(signature: OSType(0x53545145), id: nextHotKeyID)
        var reference: EventHotKeyRef?
        // Exclusive registration fails when another process has registered the
        // same combination exclusively.
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            identifier,
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive),
            &reference
        )
        if status == noErr, let reference {
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
            }
            hotKeyRef = reference
            activeShortcut = shortcut
            return true
        }
        return false
    }

    private func usesEnabledSystemShortcut(_ shortcut: QuickEntryShortcut) -> Bool {
        var hotKeys: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&hotKeys) == noErr,
              let entries = hotKeys?.takeRetainedValue() as? [[String: Any]] else {
            return false
        }
        return entries.contains { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? NSNumber,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? NSNumber else {
                return false
            }
            return code.uint32Value == shortcut.keyCode && modifiers.uint32Value == shortcut.modifiers
        }
    }
}

private struct ReplyCompletion: @unchecked Sendable {
    let call: (QuickEntryReply) -> Void
}

enum QuickEntrySender {
    static func cancel(_ id: String) {
        QuickEntryPreferences.cancelSubmission(id)
        DispatchQueue.global(qos: .userInitiated).async {
            guard let port = CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) else { return }
            let data = QuickEntryMessage.encodeCancellation(id) as CFData
            _ = CFMessagePortSendRequest(port, 2, data, 1, 1, CFRunLoopMode.defaultMode.rawValue, nil)
        }
    }

    static func send(_ text: String, id: String, completion: @escaping (QuickEntryReply) -> Void) {
        // The reply is delivered only on the main queue, so carrying the
        // completion to the background queue and back does not race.
        let completion = ReplyCompletion(call: completion)
        DispatchQueue.global(qos: .userInitiated).async {
            if QuickEntryPreferences.isSubmissionCancelled(id) {
                DispatchQueue.main.async { completion.call(.failed("The task wasn't added.")) }
                return
            }
            if CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) == nil {
                launchStandOut()
                let deadline = Date().addingTimeInterval(8)
                while CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) == nil,
                      Date() < deadline,
                      !QuickEntryPreferences.isSubmissionCancelled(id) {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
            if QuickEntryPreferences.isSubmissionCancelled(id) {
                DispatchQueue.main.async { completion.call(.failed("The task wasn't added.")) }
                return
            }
            guard let port = CFMessagePortCreateRemote(nil, QuickEntryMessage.portName) else {
                DispatchQueue.main.async { completion.call(.failed("StandOut couldn't be opened.")) }
                return
            }
            var response: Unmanaged<CFData>?
            let data = QuickEntryMessage.encodeSubmission(text, id: id) as CFData
            let status = CFMessagePortSendRequest(port, 1, data, 10, 10, CFRunLoopMode.defaultMode.rawValue, &response)
            let reply: QuickEntryReply
            if status == kCFMessagePortSuccess {
                reply = QuickEntryMessage.decodeReply(response?.takeRetainedValue() as Data?)
            } else {
                reply = .failed("StandOut didn't respond.")
            }
            DispatchQueue.main.async { completion.call(reply) }
        }
    }

    private static func launchStandOut() {
        let helper = Bundle.main.bundleURL
        // StandOut.app/Contents/Library/LoginItems/StandOutQuickEntry.app
        let appURL = helper
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
            .standardizedFileURL
        guard appURL.pathExtension == "app" else { return }
        // Another StandOut with the same bundle identifier may already be
        // running, such as an older copy in Applications. Launching normally
        // then returns that running copy, which cannot receive Quick Entry.
        // Start this helper's own StandOut when that copy is not already running.
        let containingAppIsRunning = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.ttscoff.StandOut"
        ).contains { application in
            application.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == appURL
        }
        if containingAppIsRunning { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--quick-entry-background"]
        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, _ in
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 8)
    }
}
