import Foundation

enum BrainError: Error, Equatable {
    case notInstalled
    case needsLogin
    case stopped
    case timedOut
    case failed(String)
    /// The service refused the person's API key.
    case badKey(String)
    /// A ChatGPT plan has reached its limit.
    case planUsed

    var message: String {
        switch self {
        case .notInstalled: return "Claude Code isn't installed on this Mac."
        case .needsLogin: return "Claude Code is signed out. Sign in, then try again."
        case .stopped: return "Stopped."
        case .timedOut: return "Claude took too long to answer. Try again."
        case .planUsed: return "Your ChatGPT plan has reached its limit for now. Wait until it resets, or pick another AI."
        case .failed(let why), .badKey(let why): return why
        }
    }

    fileprivate init(_ answer: [String: Any]?) {
        switch answer?["error"] as? String {
        case "notInstalled": self = .notInstalled
        case "needsLogin": self = .needsLogin
        case "stopped": self = .stopped
        case "timedOut": self = .timedOut
        default: self = .failed(answer?["why"] as? String ?? "Claude's answer couldn't be read.")
        }
    }
}

/// Whatever answers for Jarvis: an AI service with the person's key, or Claude Code.
protocol Thinker: AnyObject {
    func ask(_ text: String, jpeg: Data?, setup: Brain.Setup) async throws -> String
    /// Gets ready early, while the person is still talking.
    func warm(_ setup: Brain.Setup)
    func stop()
    func forget()
}

/// The line to Claude Code. Its process and the conversation are handled in core/brain.rs.
final class Brain: Thinker, @unchecked Sendable {
    struct Setup: Equatable {
        var model: String
        var effort: String
        var systemPrompt: String

        fileprivate var fields: [String: Any] { ["model": model, "effort": effort, "prompt": systemPrompt] }
    }

    private let core: OpaquePointer

    init(executable: String? = Brain.locate(), timeout: TimeInterval = 120) {
        core = Self.pass(["program": executable, "home": NSHomeDirectory()]) { kestrel_brain_new($0, $1, timeout) }
    }

    deinit { kestrel_brain_free(core) }

    private static func pass<Result>(_ input: [String: Any?], _ body: (UnsafePointer<UInt8>?, Int) -> Result) -> Result {
        Core.encode(input).withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }

    static func locate() -> String? { Core.call("locate")?["text"] as? String }

    static func arguments(_ setup: Setup) -> [String] { Core.call("arguments", setup.fields)?["list"] as? [String] ?? [] }

    static func environment(_ all: [String: String]) -> [String: String] { Core.call("environment", ["all": all])?["all"] as? [String: String] ?? [:] }

    static func explain(_ text: String) -> BrainError { BrainError(Core.call("explain", ["text": text])) }

    func ask(_ text: String, jpeg: Data?, setup: Setup) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            var input = setup.fields
            input["text"] = text
            // The core calls back exactly once, whatever happens, and that call takes the box away again.
            let box = Unmanaged.passRetained(Box(continuation)).toOpaque()
            Self.pass(input) { data, length in
                (jpeg ?? Data()).withUnsafeBytes { picture in
                    kestrel_brain_ask(core, data, length, picture.bindMemory(to: UInt8.self).baseAddress, picture.count, box) { box, json in
                        let continuation = Unmanaged<Box>.fromOpaque(box).takeRetainedValue().continuation
                        let answer = Core.decode(json)
                        if let text = answer?["text"] as? String { continuation.resume(returning: text) } else { continuation.resume(throwing: BrainError(answer)) }
                    }
                }
            }
        }
    }

    /// Starts Claude Code early, while the person is still talking, so the answer comes sooner.
    func warm(_ setup: Setup) { Self.pass(setup.fields) { kestrel_brain_warm(core, $0, $1) } }

    /// Ends the current answer. What was said so far is kept for the next question.
    func stop() { kestrel_brain_stop(core, false) }

    func forget() { kestrel_brain_stop(core, true) }
}

private final class Box {
    let continuation: CheckedContinuation<String, Error>
    init(_ continuation: CheckedContinuation<String, Error>) { self.continuation = continuation }
}
