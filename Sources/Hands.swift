import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Moves the pointer, clicks and types. Nothing here decides whether it should; `Safety` does.
enum Hands {
    /// Marks Jarvis's own events, so its Escape key isn't mistaken for the person's.
    static let mark: Int64 = 0x4B_45_53_54

    static var allowed: Bool { AXIsProcessTrusted() }

    static func askForPermission() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    // MARK: Looking at controls

    /// The name macOS gives the control at a point, such as "Send". nil when it has none.
    static func name(at point: CGPoint) -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1)
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found) == .success else { return nil }
        // Jarvis's own cursor may be in the way. Then only the app in front is asked.
        var owner: pid_t = 0
        if let own = found, AXUIElementGetPid(own, &owner) == .success, owner == getpid(), let front = NSWorkspace.shared.frontmostApplication {
            found = nil
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(front.processIdentifier), Float(point.x), Float(point.y), &found) == .success else { return nil }
        }
        guard var element = found else { return nil }
        // The text inside a button is often its own element, so the parents' names count too.
        var names: [String] = []
        for _ in 0..<3 {
            for attribute in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                if let text = string(element, attribute), !names.contains(text) { names.append(text) }
            }
            let role = string(element, kAXRoleAttribute) ?? ""
            if role == kAXStaticTextRole, let text = string(element, kAXValueAttribute), !names.contains(text) { names.append(text) }
            if [kAXButtonRole, kAXMenuItemRole, kAXCheckBoxRole, kAXWindowRole, "AXLink"].contains(role) { break }
            guard let parent = copy(element, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            element = parent as! AXUIElement
        }
        if names.isEmpty, let role = string(found!, kAXRoleAttribute) {
            if [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { return "text field" }
            // A click into a page only moves the text cursor.
            if [kAXLayoutAreaRole, kAXScrollAreaRole, "AXWebArea", kAXCellRole].contains(role) { return "page" }
        }
        let joined = names.joined(separator: ", ")
        return joined.isEmpty ? nil : String(joined.prefix(160))
    }

    /// Asks browsers and web-based apps to name their controls, which they only do on request.
    static func askForNames(_ pid: pid_t) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    static var passwordFieldActive: Bool {
        if IsSecureEventInputEnabled() { return true }
        guard let focused = copy(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return string(focused as! AXUIElement, kAXSubroleAttribute) == kAXSecureTextFieldSubrole
    }

    /// Where typed text would go: the kind of field, everything macOS says about it, and the window's title.
    static func place() -> (field: String?, name: String?, window: String?) {
        guard let app = NSWorkspace.shared.frontmostApplication else { return (nil, nil, nil) }
        let front = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(front, 1)
        func element(_ attribute: String) -> AXUIElement? {
            guard let found = copy(front, attribute), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
            return (found as! AXUIElement)
        }
        let window = element(kAXFocusedWindowAttribute).flatMap { string($0, kAXTitleAttribute) }
        guard let focused = element(kAXFocusedUIElementAttribute), let role = string(focused, kAXRoleAttribute) else { return (nil, nil, window) }
        let words = [kAXSubroleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXPlaceholderValueAttribute, "AXIdentifier"]
            .compactMap { string(focused, $0) }.joined(separator: " ")
        switch role {
        case kAXTextFieldRole, kAXComboBoxRole: return ("line", words, window)
        case kAXTextAreaRole: return ("area", words, window)
        default: return (nil, words, window)
        }
    }

    /// Where the text cursor is, from the top left of the main screen, or else the start of the field.
    static func caret() -> CGPoint? {
        guard allowed, let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let front = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(front, 0.3)
        guard let found = copy(front, kAXFocusedUIElementAttribute), CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        let field = found as! AXUIElement
        var bounds: CFTypeRef?, rect = CGRect.zero
        if let range = copy(field, kAXSelectedTextRangeAttribute),
           AXUIElementCopyParameterizedAttributeValue(field, kAXBoundsForRangeParameterizedAttribute as CFString, range, &bounds) == .success,
           let bounds, CFGetTypeID(bounds) == AXValueGetTypeID(), AXValueGetValue(bounds as! AXValue, .cgRect, &rect), rect.height > 2, rect.height < 200, rect.origin != .zero {
            return CGPoint(x: rect.maxX, y: rect.maxY)
        }
        var corner = CGPoint.zero, size = CGSize.zero
        guard let place = copy(field, kAXPositionAttribute), CFGetTypeID(place) == AXValueGetTypeID(), AXValueGetValue(place as! AXValue, .cgPoint, &corner),
              let extent = copy(field, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(), AXValueGetValue(extent as! AXValue, .cgSize, &size), size.width > 4 else { return nil }
        return CGPoint(x: corner.x + min(24, size.width / 2), y: corner.y + min(24, size.height / 2))
    }

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let text = copy(element, attribute) as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: Acting

    private static var lastOwn = Date.distantPast

    /// Waits while the person is using the mouse or keyboard, so the two of them don't fight over it. False if they go on for long.
    static func personPauses() async throws -> Bool {
        for _ in 0..<40 {
            let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
            if !busy(idle: idle, sinceOwn: Date().timeIntervalSince(lastOwn)) { return true }
            try await pause(0.25)
        }
        return false
    }

    /// Jarvis's own clicks and keys count as input too, so the newest input must not be its own.
    static func busy(idle: Double, sinceOwn: Double) -> Bool { idle < 0.8 && idle < sinceOwn - 0.15 }

    static func click(_ point: CGPoint, _ button: Action.Button, count: Int) async throws {
        let left = button == .left, before = CGEvent(source: nil)?.location
        try post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
        try await pause(0.08)
        for number in 1...max(1, count) {
            for type in [left ? CGEventType.leftMouseDown : .rightMouseDown, left ? .leftMouseUp : .rightMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: left ? .left : .right)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(number))
                try post(event)
                usleep(20_000) // Never left between down and up, so a Stop can't leave the button held.
            }
        }
        // The person's own pointer goes back to where it was, unless they moved it meanwhile.
        usleep(60_000)
        if let before, let now = CGEvent(source: nil)?.location, abs(now.x - point.x) < 3, abs(now.y - point.y) < 3 {
            CGWarpMouseCursorPosition(before)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    static func type(_ text: String, progress: (() async -> Void)? = nil) async throws {
        for piece in pieces(text) {
            // Checked for every piece: focus can jump to a password field halfway through.
            if passwordFieldActive { throw Trouble("A password field became active, so typing stopped.") }
            let units = Array(piece.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: piece == "\r" ? 36 : 0, keyDown: down)
                event?.flags = []
                event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                try post(event)
            }
            await progress?()
            try await pause(0.012)
        }
    }

    /// A few characters at a time, so a page takes seconds. Every line break is a key of its own.
    static func pieces(_ text: String) -> [String] {
        var out: [String] = []
        for character in text {
            if character.isNewline { out.append("\r") }
            else if let last = out.last, last != "\r", last.utf16.count + String(character).utf16.count <= 12 { out[out.count - 1].append(character) }
            else { out.append(String(character)) }
        }
        return out
    }

    /// Takes back the last characters typed.
    static func erase(_ count: Int) async throws {
        for _ in 0..<min(count, 2000) {
            if passwordFieldActive { return }
            try press(KeyCombo("delete")!)
            try await pause(0.004)
        }
    }

    static func press(_ combo: KeyCombo) throws {
        var flags: CGEventFlags = []
        if combo.modifiers.contains("cmd") { flags.insert(.maskCommand) }
        if combo.modifiers.contains("shift") { flags.insert(.maskShift) }
        if combo.modifiers.contains("alt") { flags.insert(.maskAlternate) }
        if combo.modifiers.contains("ctrl") { flags.insert(.maskControl) }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: combo.code, keyDown: down)
            event?.flags = flags
            try post(event)
        }
    }

    static func scroll(_ point: CGPoint, down: Double) async throws {
        try post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
        try await pause(0.05)
        let amount = Int32(max(-3000, min(3000, down)))
        try post(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -amount, wheel2: 0, wheel3: 0))
    }

    /// Scrolls what is under the pointer when that belongs to the app in front, else the middle of that app's window.
    static func scrollPage(_ down: Double) async throws {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let frame = windows.first { $0[kCGWindowOwnerPID] as? pid_t == front && $0[kCGWindowLayer] as? Int == 0 }
            .flatMap { $0[kCGWindowBounds] }.flatMap { CGRect(dictionaryRepresentation: $0 as! CFDictionary) }
        guard let frame else { throw Trouble("There is nothing to scroll.") }
        let pointer = CGEvent(source: nil)?.location ?? .zero
        if !frame.contains(pointer) { try post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: frame.midX, y: frame.midY), mouseButton: .left)); try await pause(0.05) }
        // In small pieces, so the eye can follow.
        for _ in 0..<10 {
            try post(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-down / 10), wheel2: 0, wheel3: 0))
            try await pause(0.012)
        }
    }

    /// The sound keys of a keyboard.
    static func sound(_ what: String) throws {
        let (key, times) = ["louder": (0, 3), "quieter": (1, 3), "mute": (7, 1), "pause": (16, 1)][what] ?? (7, 0)
        for _ in 0..<times {
            for down in [true, false] {
                let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: down ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0, context: nil,
                                               subtype: 8, data1: key << 16 | (down ? 0xA : 0xB) << 8, data2: -1)
                try post(event?.cgEvent)
            }
        }
    }

    /// Every app by name: from the usual folders, the desktop, and whatever runs already, wherever it is kept.
    static func apps() -> [String: URL] {
        var found: [String: URL] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let url = app.bundleURL, url.pathExtension == "app" { found[url.deletingPathExtension().lastPathComponent] = url }
        }
        let home = NSHomeDirectory()
        for folder in ["\(home)/Desktop", "/System/Library/CoreServices", "/System/Cryptexes/App/System/Applications", "/Applications/Utilities", "/System/Applications/Utilities",
                       "\(home)/Applications", "/System/Applications", "/Applications"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                found[String(name.dropLast(4))] = URL(fileURLWithPath: "\(folder)/\(name)")
            }
        }
        return found
    }

    /// Opens an app by name. Paths are refused, so nothing else can be started.
    static func open(_ name: String) async throws {
        let clean = name.replacingOccurrences(of: ".app", with: "")
        guard !clean.contains("/"), !clean.hasPrefix(".") else { throw Trouble("“\(name)” isn't an app name.") }
        let all = apps()
        guard let path = all[clean] ?? all.first(where: { $0.key.caseInsensitiveCompare(clean) == .orderedSame })?.value else {
            throw Trouble("There is no app called “\(clean)”.")
        }
        _ = try await NSWorkspace.shared.openApplication(at: path, configuration: .init())
    }

    /// Opens Terminal with Claude Code already working on the task.
    static func startCode(_ model: Model?, folder: String, task: String) throws {
        guard let claude = Brain.locate() else { throw Trouble(BrainError.notInstalled.message) }
        guard let script = BigJob.script(claude: claude, model: model, folder: folder, task: task) else { throw Trouble("The job couldn't be prepared.") }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Jarvis job \(UUID().uuidString.prefix(8)).command")
        try script.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        guard NSWorkspace.shared.open(file) else { throw Trouble("Terminal couldn't be opened.") }
    }

    static func pause(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func post(_ event: CGEvent?) throws {
        guard let event else { throw Trouble("macOS refused the action.") }
        event.setIntegerValueField(.eventSourceUserData, value: mark)
        event.post(tap: .cghidEventTap)
        lastOwn = Date()
    }
}
