import AppKit
import SwiftUI

/// What Jarvis's cursor shows. No words, so it covers next to nothing.
enum Doing: Equatable {
    /// Goes to a place, with a ripple there for a click.
    case at(CGPoint, click: Bool)
    /// Goes along with the text cursor, when macOS tells where that is.
    case typing(CGPoint?)
    /// A shortcut or an app being opened: a ripple where it is.
    case press
    case done
}

@MainActor
private final class GhostModel: ObservableObject {
    @Published var shown = false
    @Published var ripple = 0
}

/// Jarvis's own cursor, beside the person's. A small clear window that never takes a click and is never in Claude's pictures.
@MainActor
final class Ghost {
    static let size = CGSize(width: 72, height: 72)
    /// From the window's corner to the tip of the arrow, so the ripple has room.
    static let inset: CGFloat = 32

    let panel: NSPanel
    private let model = GhostModel()
    private let shift: CGFloat
    private(set) var tip: CGPoint?
    private var leaving: Task<Void, Never>?
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(shift: CGFloat = 0, level: NSWindow.Level = .screenSaver) {
        self.shift = shift
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.setAccessibilityElement(false)
        let view = NSHostingView(rootView: GhostView(model: model))
        view.sizingOptions = []
        view.setAccessibilityElement(false)
        panel.contentView = view
    }

    var ripples: Int { model.ripple }
    var visible: Bool { panel.isVisible && model.shown }

    /// Returns when the cursor has arrived, so the click comes after it and not before.
    func show(_ doing: Doing) async {
        leaving?.cancel()
        switch doing {
        case .at(let point, let click):
            appear()
            await glide(to: point)
            if click, !Task.isCancelled { model.ripple += 1 }
        case .typing(let point):
            appear()
            if let point, let tip, abs(point.y - tip.y) > 6 || abs(point.x - tip.x) > 400 { await glide(to: point) } else if let point { place(point) }
        case .press:
            appear()
            model.ripple += 1
        case .done:
            guard panel.isVisible else { return }
            leaving = Task {
                try? await Hands.pause(0.9)
                guard !Task.isCancelled else { return }
                hide()
            }
        }
    }

    func hide() {
        leaving?.cancel()
        model.shown = false
        leaving = Task {
            try? await Hands.pause(0.25)
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
            tip = nil
        }
    }

    private func appear() {
        // It starts out beside the person's own pointer.
        if tip == nil { let own = CGEvent(source: nil)?.location ?? .zero; place(CGPoint(x: own.x + 30, y: own.y + 12)) }
        if !panel.isVisible { panel.orderFrontRegardless() }
        model.shown = true
    }

    private func glide(to end: CGPoint) async {
        guard let start = tip, !still else { return place(end) }
        let length = hypot(end.x - start.x, end.y - start.y), time = min(0.42, 0.16 + length / 3500), began = Date()
        while !Task.isCancelled {
            let part = min(1, Date().timeIntervalSince(began) / time), eased = part * part * (3 - 2 * part)
            // A slight curve, as a hand would do it.
            let bend = sin(part * .pi) * min(24, length * 0.05)
            place(CGPoint(x: start.x + (end.x - start.x) * eased, y: start.y + (end.y - start.y) * eased - bend))
            if part >= 1 { return }
            try? await Task.sleep(nanoseconds: 8_000_000)
        }
        place(end)
    }

    /// `point` counts from the top left of the main screen, like clicks do.
    private func place(_ point: CGPoint) {
        tip = point
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let spot = NSPoint(x: point.x, y: top - point.y)
        panel.setFrameOrigin(NSPoint(x: spot.x - Self.inset + shift, y: spot.y - Self.size.height + Self.inset))
    }
}

private struct Arrow: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0, 0))
        path.addLine(to: p(0.98, 0.52))
        path.addQuadCurve(to: p(0.5, 0.66), control: p(0.62, 0.56))
        path.addQuadCurve(to: p(0.3, 1), control: p(0.4, 0.8))
        path.closeSubpath()
        return path
    }
}

private struct GhostView: View {
    @ObservedObject var model: GhostModel
    private let cyan = Color(red: 0.05, green: 0.82, blue: 0.98)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Ripple(color: cyan, count: model.ripple).frame(width: 60, height: 60).position(x: Ghost.inset, y: Ghost.inset)
            Arrow().fill(cyan).overlay(Arrow().stroke(.white, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)))
                .frame(width: 21, height: 25).shadow(color: .black.opacity(0.45), radius: 2.5, y: 1.5)
                .offset(x: Ghost.inset, y: Ghost.inset)
        }
        .frame(width: Ghost.size.width, height: Ghost.size.height)
        .opacity(model.shown ? 1 : 0)
        .animation(.easeOut(duration: 0.18), value: model.shown)
    }
}

/// One ring that grows and fades with every click.
private struct Ripple: View {
    var color: Color
    var count: Int
    @State private var grown = true

    var body: some View {
        Circle().stroke(color, lineWidth: 3).scaleEffect(grown ? 1 : 0.15).opacity(grown ? 0 : 1)
            .onChange(of: count) {
                grown = false
                withAnimation(.easeOut(duration: 0.45)) { grown = true }
            }
    }
}
