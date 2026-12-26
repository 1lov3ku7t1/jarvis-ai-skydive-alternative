import AppKit
import Combine
import SwiftUI

/// Floats above every app without taking its place in front. It only takes the keyboard while you type to it.
final class PerchPanel: NSPanel {
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
}

/// Lets buttons work on the first click even while another app has the keyboard.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Finds the window of the Claude app that is in front. Reads only positions, which needs no permission.
enum ClaudeWindow {
    static let id = "com.anthropic.claudefordesktop"

    /// From the top left of the main screen, as macOS lists windows.
    static func front() -> CGRect? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == id,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in list where window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && window[kCGWindowLayer as String] as? Int == 0 {
            // Skips the thin title strip that macOS adds in full screen, and small dialogs.
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds),
                  frame.width > 400, frame.height > 300 else { continue }
            return frame
        }
        return nil
    }
}

/// Hangs Jarvis under the camera. At rest there is nothing to see and nothing in the way;
/// it drops out when called, or when the pointer goes up to the camera.
@MainActor
final class Perch {
    let panel: PerchPanel
    private let agent: Agent
    /// Moves everything off the screen, for the checks.
    private let shift: CGFloat
    private var size = CGSize(width: 28, height: 18)
    private var acting = false
    private var shrinking: DispatchWorkItem?
    private var leaving: DispatchWorkItem?
    /// Claude's window, while the wing is docked to it, and where on it the wing sits.
    private var host: CGRect?
    private var offset = CGSize.zero
    private var grip: CGSize?
    private var follow: Timer?
    private var watching: Set<AnyCancellable> = []
    private var monitors: [Any] = []

    init(agent: Agent, shift: CGFloat = 0, level: NSWindow.Level = .statusBar) {
        self.agent = agent
        self.shift = shift
        panel = PerchPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        let view = FirstClickView(rootView: PerchView(agent: agent) { [weak self] in self?.resize($0) })
        view.sizingOptions = []
        panel.contentView = view

        agent.stepAside = { [weak self] aside, point in self?.stepAside(aside, point) }
        agent.takeKeyboard = { [weak self] in self?.takeKeys(true) }
        agent.drag = { [weak self] in self?.drag(to: NSEvent.mouseLocation, ended: $0) }
        agent.$typing.removeDuplicates().sink { [weak self] in self?.takeKeys($0) }.store(in: &watching)
        agent.$showKeys.removeDuplicates().dropFirst().sink { [weak self] in self?.takeKeys($0) }.store(in: &watching)
        agent.$showSetup.removeDuplicates().dropFirst().sink { [weak self] in if !$0 { self?.takeKeys(false) } }.store(in: &watching)
        agent.$note.map { $0 == nil }.removeDuplicates().sink { [weak self] gone in if gone { self?.takeKeys(false) } }.store(in: &watching)
        // After the change has landed: an invisible Jarvis must not catch clicks.
        agent.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.updateClicks() }.store(in: &watching)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        if shift == 0 {
            let moved: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved(to: NSEvent.mouseLocation) } }
            if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: moved) { monitors.append(monitor) }
            if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { moved($0); return $0 }) { monitors.append(monitor) }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followClaude() }
            }
            followClaude()
        }
        updateClicks()
        place()
        panel.orderFrontRegardless()
    }

    // MARK: Place

    /// The screen with the camera, or the main one.
    private static var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first }

    /// The camera housing, or the same spot in the menu bar of a screen without one.
    static var camera: NSRect {
        guard let screen else { return .zero }
        let height = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY, 24)
        let left = screen.auxiliaryTopLeftArea?.maxX ?? screen.frame.midX - 90
        let right = screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX + 90
        return NSRect(x: left, y: screen.frame.maxY - height, width: right - left, height: height)
    }

    private func resize(_ new: CGSize) {
        shrinking?.cancel()
        // Grow at once, but shrink only after the closing animation, so nothing is cut off.
        size = CGSize(width: max(size.width, new.width), height: max(size.height, new.height))
        place()
        let work = DispatchWorkItem { [weak self] in self?.size = new; self?.place() }
        shrinking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func place() {
        if let host {
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let corner = NSPoint(x: host.minX + offset.width + shift, y: top - host.minY - offset.height)
            var x = corner.x
            if let edge = NSScreen.screens.first(where: { $0.frame.contains(corner) })?.frame.maxX { x = min(x, edge - size.width) }
            return panel.setFrame(NSRect(x: x, y: corner.y - size.height, width: size.width, height: size.height), display: true)
        }
        let camera = Self.camera
        panel.setFrame(NSRect(x: camera.midX - size.width / 2 + shift, y: camera.minY - size.height, width: size.width, height: size.height), display: true)
    }

    // MARK: Beside Claude's search button

    /// While Claude is in front, keeps up with its window. Otherwise nothing runs.
    private func followClaude() {
        dock(to: ClaudeWindow.front())
        let active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ClaudeWindow.id
        guard active != (follow != nil) else { return }
        follow?.invalidate()
        follow = active ? Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followClaude() }
        } : nil
    }

    /// In full screen the window's own three buttons are gone, so everything sits further left.
    private static func isFull(_ window: CGRect) -> Bool { NSScreen.screens.contains { abs($0.frame.width - window.width) < 8 && window.height > $0.frame.height * 0.9 } }
    private static func key(_ window: CGRect) -> String { isFull(window) ? "dockFull" : "dock" }

    func dock(to window: CGRect?) {
        guard window != host, grip == nil else { return }
        host = window
        if let window {
            let saved = UserDefaults.standard.array(forKey: Self.key(window)) as? [Double]
            offset = saved.flatMap { $0.count == 2 ? CGSize(width: $0[0], height: $0[1]) : nil } ?? CGSize(width: Self.isFull(window) ? 150 : 215, height: 3)
            offset = Self.inside(offset, window)
        }
        if agent.docked != (window != nil) { agent.summoned = false; agent.docked = window != nil }
        place()
    }

    /// The wing stays on Claude's window, so it can't get lost.
    private static func inside(_ offset: CGSize, _ window: CGRect) -> CGSize {
        CGSize(width: min(max(offset.width, 0), window.width - 40), height: min(max(offset.height, 0), window.height - 40))
    }

    func drag(to pointer: NSPoint, ended: Bool) {
        guard let host else { grip = nil; return }
        let from = grip ?? CGSize(width: pointer.x - offset.width, height: -pointer.y - offset.height)
        grip = ended ? nil : from
        offset = Self.inside(CGSize(width: pointer.x - from.width, height: -pointer.y - from.height), host)
        place()
        if ended, shift == 0 { UserDefaults.standard.set([offset.width, offset.height], forKey: Self.key(host)) }
    }

    // MARK: Pointer and keyboard

    func pointerMoved(to point: NSPoint) {
        guard grip == nil else { return }
        // The very top row counts too, which is where a pointer pushed upward ends up.
        let spot = host == nil ? Self.camera.insetBy(dx: 0, dy: -2) : panel.frame
        let near = spot.contains(point) || agent.summoned && panel.frame.contains(point)
        if !near { agent.tucked = false }
        if agent.tucked { return }
        if near {
            leaving?.cancel()
            leaving = nil
            if !agent.summoned { agent.summoned = true }
        } else if agent.summoned, leaving == nil {
            let work = DispatchWorkItem { [weak self] in self?.agent.summoned = false; self?.leaving = nil }
            leaving = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
        }
    }

    private func updateClicks() {
        let ignore = acting || !agent.visible
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
    }

    private func takeKeys(_ on: Bool) {
        if on {
            panel.takesKeys = true
            return panel.makeKeyAndOrderFront(nil)
        }
        panel.takesKeys = false
        guard panel.isKeyWindow else { return }
        // Reordering is what makes macOS hand the keyboard back to the app in front.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    private func stepAside(_ aside: Bool, _ point: CGPoint?) {
        acting = aside
        updateClicks()
        guard aside else { return panel.orderFrontRegardless() }
        takeKeys(false)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        if let point, panel.frame.contains(NSPoint(x: point.x, y: top - point.y)) { panel.orderOut(nil) }
    }
}
