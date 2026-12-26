import AppKit
import Carbon.HIToolbox

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let agent = Agent()
    private var perch: Perch!
    private let ghost = Ghost()
    private var statusItem: NSStatusItem!
    private var sleepItem: NSMenuItem!
    private var closeItem: NSMenuItem!
    private var hotKey: EventHotKeyRef?
    private var monitors: [Any] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if agent.service == nil || !Eyes.allowed || !Hands.allowed || !UserDefaults.standard.bool(forKey: "ready") { agent.showSetup = true }
        UserDefaults.standard.set(true, forKey: "ready")
        perch = Perch(agent: agent)
        agent.watch = { [ghost] in await ghost.show($0) }
        addMenu()
        addShortcuts()
        agent.updateEars()
    }

    func applicationWillTerminate(_ notification: Notification) { agent.stop() }

    @objc private func openSetup() { agent.wake(); agent.showSetup = true }
    @objc private func openKeys() { agent.wake(); agent.showKeys = true }
    @objc private func toggleSleep() { agent.asleep ? agent.wake() : agent.sleep() }

    /// Opening Jarvis again while it sleeps wakes it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        agent.wake()
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        sleepItem.title = agent.asleep ? "Wake Up" : "Go to Sleep"
        closeItem.title = "Close \(agent.name)"
    }
    @objc private func speak() { agent.talk() }
    @objc private func type() { agent.startTyping() }
    @objc private func stopWorking() { agent.stop() }

    private func addMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { area in
            NSColor.black.setFill()
            NSBezierPath(cgPath: Wing().path(in: area.insetBy(dx: 1.5, dy: 3)).cgPath).fill()
            return true
        }
        image.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.setAccessibilityLabel(agent.name)
        let menu = NSMenu()
        menu.addItem(withTitle: "Speak", action: #selector(speak), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Type", action: #selector(type), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Stop Working", action: #selector(stopWorking), keyEquivalent: "").target = self
        sleepItem = menu.addItem(withTitle: "Go to Sleep", action: #selector(toggleSleep), keyEquivalent: "")
        sleepItem.target = self
        menu.delegate = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "AI and API Keys…", action: #selector(openKeys), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Name and Setup…", action: #selector(openSetup), keyEquivalent: "").target = self
        closeItem = menu.addItem(withTitle: "Close \(agent.name)", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem.menu = menu

        // Without an Edit menu, copy and paste don't work in the text field.
        let main = NSMenu(), item = NSMenuItem(), edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    private func addShortcuts() {
        // Control-Option-Space starts or ends listening.
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.agent.talk() } }
            return noErr
        }, 1, &kind, nil, nil)
        let result = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x4B53_5452, id: 1),
                                         GetApplicationEventTarget(), 0, &hotKey)
        if result != noErr { agent.note = .init(kind: .problem, text: "Another app already uses ⌃⌥Space. Say “\(agent.name)” or click the bar instead.") }

        // Escape stops Jarvis from any app. Its own key presses carry a mark and are skipped.
        let stop: (NSEvent) -> Bool = { [weak self] event in
            guard event.keyCode == 53, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Hands.mark else { return false }
            return MainActor.assumeIsolated {
                guard let agent = self?.agent, agent.working || agent.phase == .listening || agent.typing || agent.note != nil else { return false }
                agent.stop()
                return true
            }
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ = stop($0) }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { stop($0) ? nil : $0 }) { monitors.append(monitor) }
    }
}

signal(SIGPIPE, SIG_IGN)
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
