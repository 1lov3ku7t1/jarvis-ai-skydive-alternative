import Foundation

// What was said, as the Swift side sees it. The understanding itself is in core/words.rs.

/// Finds Jarvis's name in what was heard, so the rest can be treated as a request.
enum WakeWord {
    /// What the person calls it. Everyone may choose their own.
    static var name = clean(UserDefaults.standard.string(forKey: "assistantName") ?? "") ?? "Jarvis"

    /// The name as it will be used, or nil when it can't be one.
    static func clean(_ name: String) -> String? { Core.call("checkName", ["text": name])?["text"] as? String }
    static func problem(_ name: String) -> String? { Core.call("checkName", ["text": name])?["why"] as? String }

    /// What follows the name, or nil when the name wasn't said. Empty means only the name was said.
    /// `learned` holds what macOS wrote when this person said the name.
    static func request(in text: String, learned: [String] = []) -> String? { Core.call("name", ["text": text, "learned": learned, "name": name])?["text"] as? String }

    /// What to remember from someone saying the name, or nil when it is too ordinary a word to wake up to.
    static func learnable(_ text: String) -> String? { Core.call("learn", ["text": text])?["text"] as? String }
}

/// Short spoken replies that steer Jarvis itself. Only a whole phrase counts, never a word inside a request.
enum Spoken: Equatable {
    case yes, no, stop, sleep
    case request(String)

    init(_ text: String) {
        switch Core.call("spoken", ["text": text])?["kind"] as? String {
        case "yes": self = .yes
        case "no": self = .no
        case "stop": self = .stop
        case "sleep": self = .sleep
        default: self = .request(text)
        }
    }
}

/// Whether the words so far clearly want more, as in "write a note to".
func isUnfinished(_ text: String, reply: Bool = false) -> Bool { Core.call("unfinished", ["text": text, "reply": reply])?["unfinished"] as? Bool ?? true }

/// The app to open, when opening it is all that was asked.
func appToOpen(_ text: String, from apps: [String]) -> String? { Core.call("opens", ["text": text, "apps": apps])?["text"] as? String }

/// A command that needs no AI: it happens at once.
enum Quick: Equatable {
    case keys(String)
    case scroll(Double)
    case go(URL)
    case sound(String)

    init?(_ text: String, browser: Bool, playing: Bool) {
        guard let found = Core.call("quick", ["text": text, "browser": browser, "playing": playing]) else { return nil }
        switch found["kind"] as? String {
        case "keys": self = .keys(found["keys"] as? String ?? "")
        case "scroll": self = .scroll((found["down"] as? NSNumber)?.doubleValue ?? 0)
        case "go": guard let url = (found["address"] as? String).flatMap(URL.init(string:)) else { return nil }; self = .go(url)
        case "sound": self = .sound(found["what"] as? String ?? "")
        default: return nil
        }
    }

    static let browsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "com.google.Chrome.canary", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "company.thebrowser.dia",
        "com.operasoftware.Opera", "com.operasoftware.OperaGX", "com.vivaldi.Vivaldi", "ru.yandex.desktop.yandex-browser", "org.chromium.Chromium", "com.openai.atlas", "ai.perplexity.comet", "app.zen-browser.zen", "com.kagi.kagimacOS",
    ]
}

/// "stop" or "undo" when the words steer writing mode, else nothing.
func writingCommand(_ text: String) -> String { Core.call("writing", ["text": text])?["kind"] as? String ?? "" }

/// Joins speech results. After a pause macOS may start its text again from nothing; the earlier part must not be lost.
struct Transcript {
    private var finished = ""
    private(set) var text = ""

    mutating func add(_ latest: String, pieceFinished: Bool) {
        text = Core.call("join", ["finished": finished, "text": latest])?["text"] as? String ?? latest
        if pieceFinished { finished = text }
    }
}

/// A model of an AI service, and how to pick one by saying so: "use Haiku for this", "switch to Flash".
struct Model: Hashable {
    var id: String
    var name: String
    var hint = ""

    static let haiku = Model(id: "claude-haiku-5-5", name: "Haiku 5.5", hint: "fastest"), sonnet = Model(id: "claude-sonnet-5-6", name: "Sonnet 5.6", hint: "balanced")
    static let opus = Model(id: "claude-opus-5-6", name: "Opus 5.6", hint: "stronger"), fable = Model(id: "claude-fable-5-2", name: "Fable 5.2", hint: "most capable")
    /// What Claude Code offers. Every other service tells which models a key may use.
    static let claudeCode = [haiku, sonnet, opus, fable]

    /// The words that mean this model, taken from its id. Common parts of names say too little.
    var calledBy: [String] {
        let known = [("haiku", ["haiku", "hiku", "high coo", "hi coo", "хайку"]), ("sonnet", ["sonnet", "sonet", "сонет", "соннет"]), ("opus", ["opus", "opis", "опус"]),
                     ("fable", ["fable", "fabel", "фейбл"]), ("flash", ["flash", "флеш", "флэш"]), ("mini", ["mini", "мини"]), ("pro", ["pro", "про"])]
        let common: Set<String> = ["claude", "gpt", "chatgpt", "deepseek", "gemini", "grok", "mistral", "model", "preview", "latest", "exp", "beta", "chat", "the", "anthropic", "openai", "google", "meta", "free"]
        let parts = id.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 && !common.contains($0) }
        return parts.flatMap { part in known.first { $0.0 == part }?.1 ?? [part] }
    }

    struct Choice: Equatable {
        var model: Model
        /// True when nothing else was asked, so the choice is meant to last.
        var alone: Bool
    }

    static func choice(in text: String, from models: [Model] = claudeCode) -> Choice? {
        // "Flash" is the newest Flash: the first model with a name keeps it.
        var taken: Set<String> = []
        let names = models.prefix(60).map { model in ["id": model.id, "names": model.calledBy.filter { taken.insert($0).inserted }] as [String: Any] }
        guard let found = Core.call("model", ["text": text, "models": names]), let model = models.first(where: { $0.id == found["model"] as? String }), let alone = found["alone"] as? Bool else { return nil }
        return Choice(model: model, alone: alone)
    }

    /// "Switch to ChatGPT", when that service has a key.
    static func service(in text: String, from services: [Service]) -> Service? {
        let names = services.map { ["id": $0.rawValue, "names": $0.spoken] as [String: Any] }
        guard let found = Core.call("model", ["text": text, "models": names]), found["alone"] as? Bool == true else { return nil }
        return (found["model"] as? String).flatMap(Service.init)
    }
}

/// Big jobs go to Claude Code in Terminal, where the person can watch and where it asks before changing things.
enum BigJob {
    /// The folder to work in: somewhere inside the home folder, never hidden and never the home folder itself.
    static func folder(_ path: String, home: String = NSHomeDirectory()) -> String? {
        Core.call("folder", ["text": path, "home": home])?["text"] as? String
    }

    /// Without a model, Claude Code uses its own choice.
    static func script(claude: String, model: Model?, folder: String, task: String) -> String? {
        Core.call("script", ["claude": claude, "model": model?.id ?? "", "folder": folder, "task": task])?["text"] as? String
    }
}
