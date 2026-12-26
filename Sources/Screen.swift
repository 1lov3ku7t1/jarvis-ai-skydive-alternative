import AppKit
import ScreenCaptureKit

/// One picture of a display, kept in memory only, and how to get from its pixels back to the display.
struct Shot {
    /// Stands in for a picture while Jarvis isn't allowed to see the screen.
    static var blind: Shot { Shot(jpeg: Data(), size: .zero, frame: .zero, app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "", appPID: nil) }

    var jpeg: Data
    var size: CGSize
    var frame: CGRect
    var app: String
    var appPID: pid_t?

    /// nil when the point is outside the picture.
    func global(_ x: Double, _ y: Double) -> CGPoint? {
        guard x >= 0, y >= 0, x < size.width, y < size.height else { return nil }
        return CGPoint(x: frame.minX + x * frame.width / size.width, y: frame.minY + y * frame.height / size.height)
    }
}

struct Trouble: Error {
    var message: String
    init(_ message: String) { self.message = message }
}

enum Eyes {
    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Takes a picture of the display the pointer is on, without Jarvis's own window.
    static func look() async throws -> Shot {
        guard allowed else { throw Trouble("\(WakeWord.name) needs Screen Recording permission. Open Setup to allow it.") }
        do { return try await picture(try await Displays.shared.list()) } catch {
            // A display may have been unplugged since the list was made.
            return try await picture(try await Displays.shared.list(fresh: true))
        }
    }

    /// Fetches the slow part early, while the person is still talking.
    static func prepare() { if allowed { Task { _ = try? await Displays.shared.list() } } }

    /// Asking macOS for this list takes up to half a second on a busy Mac, and it hardly ever changes.
    private actor Displays {
        static let shared = Displays()
        private var kept: (content: SCShareableContent, when: Date)?

        func list(fresh: Bool = false) async throws -> SCShareableContent {
            if !fresh, let kept, Date().timeIntervalSince(kept.when) < 30 { return kept.content }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            kept = (content, Date())
            return content
        }
    }

    private static func picture(_ content: SCShareableContent) async throws -> Shot {
        let pointer = CGEvent(source: nil)?.location ?? .zero
        guard let display = content.displays.first(where: { $0.frame.contains(pointer) }) ?? content.displays.first else {
            throw Trouble("No display found.")
        }
        let own = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let scale = min(1, 1400 / display.frame.width)
        let setup = SCStreamConfiguration()
        setup.width = Int(display.frame.width * scale)
        setup.height = Int(display.frame.height * scale)
        setup.showsCursor = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) else {
            throw Trouble("The screen picture couldn't be prepared.")
        }
        let front = NSWorkspace.shared.frontmostApplication
        return Shot(jpeg: jpeg, size: CGSize(width: image.width, height: image.height), frame: display.frame,
                    app: front?.localizedName ?? "unknown", appPID: front?.processIdentifier)
    }
}
