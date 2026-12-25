import Foundation

// What Claude may ask for, as the Swift side sees it. Reading replies and judging actions happens in core/action.rs.

/// How much Jarvis may do on its own.
enum Mode: String, CaseIterable {
    case look, ask, auto, all

    var title: String {
        switch self {
        case .look: return "Look and talk only"
        case .ask: return "Ask before every action"
        case .auto: return "Act, ask when risky"
        case .all: return "Do everything, ask only before paying"
        }
    }
}

/// One thing Claude wants to do. Coordinates are pixels in the picture it was sent.
enum Action: Equatable {
    /// `on` is what Claude calls the target.
    case click(x: Double, y: Double, button: Button, count: Int, on: String? = nil)
    case type(String)
    case key(String)
    case scroll(x: Double, y: Double, down: Double)
    case open(String)
    case wait(Double)
    case code(folder: String, task: String)
    /// Writes down what the person says from now on.
    case dictate

    enum Button: Equatable { case left, right }
}

struct Reply: Equatable {
    var say: String
    var action: Action?
    /// Claude needs an answer before it can go on.
    var asks = false
    /// Steps to do right after the action, without another look.
    var then: [Action] = []
    /// These steps finish the task, so no look is needed afterwards either.
    var done = false
}

enum ReplyError: Error, Equatable {
    case notJSON
    case badAction(String)
}

enum ReplyParser {
    /// Reads Claude's JSON reply. Anything unexpected is an error, never a guess.
    static func parse(_ text: String) throws -> Reply {
        guard let reply = Core.call("reply", ["text": text]), reply["error"] as? String != "notJSON" else { throw ReplyError.notJSON }
        if reply["error"] != nil { throw ReplyError.badAction(reply["why"] as? String ?? "unknown action") }
        let say = reply["say"] as? String ?? ""
        guard let fields = reply["action"] as? [String: Any] else { return Reply(say: say, action: nil, asks: reply["ask"] as? Bool ?? false) }
        guard let action = Action(fields) else { throw ReplyError.badAction("unknown action") }
        let rest = reply["then"] as? [[String: Any]] ?? [], then = rest.compactMap(Action.init)
        guard then.count == rest.count else { throw ReplyError.badAction("unknown action") }
        return Reply(say: say, action: action, then: then, done: reply["done"] as? Bool ?? false)
    }
}

extension Action {
    fileprivate init?(_ fields: [String: Any]) {
        func number(_ name: String) -> Double? { (fields[name] as? NSNumber)?.doubleValue }
        func string(_ name: String) -> String? { fields[name] as? String }
        switch string("type") {
        case "click":
            guard let x = number("x"), let y = number("y"), let count = number("count"), let right = fields["right"] as? Bool else { return nil }
            self = .click(x: x, y: y, button: right ? .right : .left, count: Int(count), on: string("on"))
        case "scroll":
            guard let x = number("x"), let y = number("y"), let down = number("down") else { return nil }
            self = .scroll(x: x, y: y, down: down)
        case "type": guard let text = string("text") else { return nil }; self = .type(text)
        case "key": guard let keys = string("keys") else { return nil }; self = .key(keys)
        case "open": guard let app = string("app") else { return nil }; self = .open(app)
        case "wait": guard let seconds = number("seconds") else { return nil }; self = .wait(seconds)
        case "code": guard let folder = string("folder"), let task = string("task") else { return nil }; self = .code(folder: folder, task: task)
        case "dictate": self = .dictate
        default: return nil
        }
    }

    fileprivate var fields: [String: Any] {
        switch self {
        case .click(let x, let y, let button, let count, let on):
            var fields: [String: Any] = ["type": "click", "x": x, "y": y, "right": button == .right, "count": count]
            fields["on"] = on
            return fields
        case .type(let text): return ["type": "type", "text": text]
        case .key(let keys): return ["type": "key", "keys": keys]
        case .scroll(let x, let y, let down): return ["type": "scroll", "x": x, "y": y, "down": down]
        case .open(let app): return ["type": "open", "app": app]
        case .wait(let seconds): return ["type": "wait", "seconds": seconds]
        case .dictate: return ["type": "dictate"]
        case .code(let folder, let task): return ["type": "code", "folder": folder, "task": task]
        }
    }

    func summary(target: String?) -> String {
        Core.call("summary", ["action": fields, "target": target])?["text"] as? String ?? "An unknown action"
    }
}

/// A shortcut such as "cmd+shift+t", using US key positions.
struct KeyCombo: Equatable {
    var code: UInt16
    var modifiers: Set<String>
    var key: String

    init?(_ text: String) {
        guard let combo = Core.call("key", ["text": text]), let code = combo["code"] as? Int, let modifiers = combo["modifiers"] as? [String],
              let key = combo["key"] as? String else { return nil }
        self.code = UInt16(code)
        self.modifiers = Set(modifiers)
        self.key = key
    }
}

/// The rules that decide when a person must say yes. They live in the core, outside Claude's control.
enum Safety {
    enum Verdict: Equatable {
        case go
        /// Claude must think again. The person isn't asked.
        case check(String)
        case ask(String)
        case refuse(String)
    }

    /// `target` is the name macOS gives the thing under the pointer; nil when it gives none.
    static func judge(_ action: Action, mode: Mode, target: String?, appID: String?, secureField: Bool, field: String? = nil, name: String? = nil, window: String? = nil, asked: String = "") -> Verdict {
        let answer = Core.call("judge", ["action": action.fields, "mode": mode.rawValue, "target": target, "app": appID, "secure": secureField, "field": field, "name": name, "window": window, "asked": asked])
        let why = answer?["why"] as? String ?? ""
        switch answer?["verdict"] as? String {
        case "go": return .go
        case "check": return .check(why)
        case "ask": return .ask(why)
        case "refuse": return .refuse(why)
        default: return .refuse("Jarvis couldn't check this action.") // No verdict is never a yes.
        }
    }
}
