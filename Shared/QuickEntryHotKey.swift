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
            UInt32(kVK_Delete): "Delete",
            UInt32(kVK_F1): "F1",
            UInt32(kVK_F2): "F2",
            UInt32(kVK_F3): "F3",
            UInt32(kVK_F4): "F4",
            UInt32(kVK_F5): "F5",
            UInt32(kVK_F6): "F6",
            UInt32(kVK_F7): "F7",
            UInt32(kVK_F8): "F8",
            UInt32(kVK_F9): "F9",
            UInt32(kVK_F10): "F10",
            UInt32(kVK_F11): "F11",
            UInt32(kVK_F12): "F12",
            UInt32(kVK_F13): "F13",
            UInt32(kVK_F14): "F14",
            UInt32(kVK_F15): "F15",
            UInt32(kVK_F16): "F16",
            UInt32(kVK_F17): "F17",
            UInt32(kVK_F18): "F18",
            UInt32(kVK_F19): "F19",
            UInt32(kVK_F20): "F20",
            UInt32(kVK_LeftArrow): "Left Arrow",
            UInt32(kVK_RightArrow): "Right Arrow",
            UInt32(kVK_UpArrow): "Up Arrow",
            UInt32(kVK_DownArrow): "Down Arrow",
            UInt32(kVK_Home): "Home",
            UInt32(kVK_End): "End",
            UInt32(kVK_PageUp): "Page Up",
            UInt32(kVK_PageDown): "Page Down",
            UInt32(kVK_ForwardDelete): "Forward Delete",
            UInt32(kVK_ANSI_KeypadEnter): "Keypad Enter"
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
            let translated = String(utf16CodeUnits: chars, count: length).uppercased()
            if translated.isEmpty || translated.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                return "Key \(keyCode)"
            }
            return translated
        }
    }
}

struct QuickEntryShortcutRequest: Codable, Equatable {
    var request: Int
    var shortcut: QuickEntryShortcut
}

struct QuickEntryRegistrationResult: Codable, Equatable {
    var request: Int
    var shortcut: QuickEntryShortcut
    var registered: Bool
    var activeShortcut: QuickEntryShortcut?
}

enum QuickEntryPreferences {
    static let suite = "com.ttscoff.StandOut"
    static let shortcutKey = "quickEntryShortcut"
    static let loginKey = "quickEntryHelperAtLogin"
    static let shortcutRequestKey = "quickEntryShortcutRequest"
    static let shortcutRequestRecordKey = "quickEntryShortcutRequestRecord"
    static let registrationResultKey = "quickEntryShortcutRegistrationResult"
    static let activeShortcutKey = "quickEntryActiveShortcut"
    static let documentPathKey = "quickEntryDocumentPath"
    static let notebookIDKey = "quickEntryNotebookID"
    static let notebookNameKey = "quickEntryNotebookName"
    static let cancelledSubmissionsKey = "quickEntryCancelledSubmissions"
    static let shortcutChanged = Notification.Name("com.ttscoff.StandOut.quickEntryShortcutChanged")
    static let showHUD = Notification.Name("com.ttscoff.StandOut.showQuickEntry")

    static var defaults: UserDefaults {
        if Bundle.main.bundleIdentifier == suite {
            return .standard
        }
        return UserDefaults(suiteName: suite) ?? .standard
    }

    static func shortcut() -> QuickEntryShortcut {
        guard let data = sharedValue(forKey: shortcutKey) as? Data,
              let shortcut = try? JSONDecoder().decode(QuickEntryShortcut.self, from: data) else {
            return .defaultShortcut
        }
        return shortcut
    }

    private static func sharedValue(forKey key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, suite as CFString)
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

    static func synchronize() {
        CFPreferencesAppSynchronize(suite as CFString)
    }

    static var shortcutRequest: Int {
        (sharedValue(forKey: shortcutRequestKey) as? NSNumber)?.intValue ?? 0
    }

    /// Saves a shortcut as a new request, so the helper's reply can be matched
    /// to this request.
    @discardableResult
    static func beginShortcutRequest(_ shortcut: QuickEntryShortcut) -> Int {
        let request = shortcutRequest + 1
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: shortcutKey)
        }
        defaults.set(request, forKey: shortcutRequestKey)
        // One value holds the request and its shortcut, so the helper cannot
        // pair a request with the shortcut from a different request.
        if let data = try? JSONEncoder().encode(QuickEntryShortcutRequest(request: request, shortcut: shortcut)) {
            defaults.set(data, forKey: shortcutRequestRecordKey)
        }
        defaults.synchronize()
        DistributedNotificationCenter.default().postNotificationName(
            shortcutChanged,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        return request
    }

    static func requestedShortcut() -> (request: Int, shortcut: QuickEntryShortcut) {
        if let data = sharedValue(forKey: shortcutRequestRecordKey) as? Data,
           let record = try? JSONDecoder().decode(QuickEntryShortcutRequest.self, from: data) {
            return (record.request, record.shortcut)
        }
        return (shortcutRequest, shortcut())
    }

    static func registrationResult() -> QuickEntryRegistrationResult? {
        guard let data = sharedValue(forKey: registrationResultKey) as? Data else { return nil }
        return try? JSONDecoder().decode(QuickEntryRegistrationResult.self, from: data)
    }

    static func save(registrationResult result: QuickEntryRegistrationResult) {
        guard let data = try? JSONEncoder().encode(result) else { return }
        defaults.set(data, forKey: registrationResultKey)
        defaults.set(result.registered, forKey: "quickEntryShortcutRegistered")
        defaults.synchronize()
    }

    static func activeShortcut() -> QuickEntryShortcut? {
        guard let data = sharedValue(forKey: activeShortcutKey) as? Data else { return nil }
        return try? JSONDecoder().decode(QuickEntryShortcut.self, from: data)
    }

    static func save(activeShortcut shortcut: QuickEntryShortcut?) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: activeShortcutKey)
        } else {
            defaults.removeObject(forKey: activeShortcutKey)
        }
    }

    /// Stores a shortcut without asking the helper to register it again.
    /// The request record follows the stored shortcut, so a later shortcut-change
    /// notification asks the helper for the shortcut that is saved.
    static func storeWithoutNotifying(shortcut: QuickEntryShortcut) {
        guard let data = try? JSONEncoder().encode(shortcut) else { return }
        defaults.set(data, forKey: shortcutKey)
        if let record = try? JSONEncoder().encode(QuickEntryShortcutRequest(request: shortcutRequest, shortcut: shortcut)) {
            defaults.set(record, forKey: shortcutRequestRecordKey)
        }
        defaults.synchronize()
    }

    /// Records a submission that the HUD dismissed before StandOut added it.
    static func cancelSubmission(_ id: String) {
        var ids = cancelledSubmissions()
        ids.removeAll { $0 == id }
        ids.append(id)
        if ids.count > 20 {
            ids.removeFirst(ids.count - 20)
        }
        defaults.set(ids, forKey: cancelledSubmissionsKey)
        defaults.synchronize()
    }

    static func isSubmissionCancelled(_ id: String) -> Bool {
        cancelledSubmissions().contains(id)
    }

    private static func cancelledSubmissions() -> [String] {
        sharedValue(forKey: cancelledSubmissionsKey) as? [String] ?? []
    }

    static var helperAtLogin: Bool {
        get {
            if defaults.object(forKey: loginKey) == nil { return true }
            return defaults.bool(forKey: loginKey)
        }
        set { defaults.set(newValue, forKey: loginKey) }
    }
}
