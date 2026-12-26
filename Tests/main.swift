import Foundation

// Plain checks, because Apple's test framework needs the full Xcode.
signal(SIGPIPE, SIG_IGN)
var failures = 0
func check(_ name: String, _ passed: Bool) {
    print(passed ? "ok    \(name)" : "FAIL  \(name)")
    if !passed { failures += 1 }
}
func fails(_ text: String) -> Bool { (try? ReplyParser.parse(text)) == nil }

// Reading replies
check("plain answer", try! ReplyParser.parse(#"{"say":"Hi","action":null}"#) == Reply(say: "Hi", action: nil))
check("click", try! ReplyParser.parse(#"{"say":"","action":{"type":"click","x":10,"y":20.5}}"#).action == .click(x: 10, y: 20.5, button: .left, count: 1))
check("JSON inside a code fence", try! ReplyParser.parse("```json\n{\"say\":\"a\"}\n```").say == "a")
check("wait is capped", try! ReplyParser.parse(#"{"action":{"type":"wait","seconds":900}}"#).action == .wait(10))
let chain = try! ReplyParser.parse(#"{"say":"","action":{"type":"key","keys":"cmd+t"},"then":[{"type":"type","text":"youtube.com\n"}],"done":true}"#)
check("several sure steps in one answer", chain.action == .key("cmd+t") && chain.then == [.type("youtube.com\n")] && chain.done)
check("only keys, text and waits may follow unseen", fails(#"{"action":{"type":"wait","seconds":0},"then":[{"type":"click","x":1,"y":1}]}"#) && fails(#"{"action":{"type":"wait","seconds":0},"then":[{"type":"open","app":"X"}]}"#) && fails(#"{"action":{"type":"wait","seconds":0},"then":"x"}"#) && fails(#"{"action":{"type":"wait","seconds":0},"then":[{"type":"wait","seconds":0},{"type":"wait","seconds":0},{"type":"wait","seconds":0},{"type":"wait","seconds":0},{"type":"wait","seconds":0}]}"#))
check("prose is refused", fails("I will click it"))
check("unknown action is refused", fails(#"{"action":{"type":"shell","text":"rm"}}"#))
check("click without a place is refused", fails(#"{"action":{"type":"click","x":10}}"#))
check("unknown key is refused", fails(#"{"action":{"type":"key","keys":"hyper+q"}}"#))
check("key names", KeyCombo("Command+Shift+T") == KeyCombo("cmd+shift+t") && KeyCombo("enter")?.code == 36)

// Safety rules
let click = Action.click(x: 1, y: 1, button: .left, count: 1)
func judge(_ action: Action, _ mode: Mode, _ target: String? = "Next", _ app: String? = "com.apple.Safari", secure: Bool = false, field: String? = nil, window: String? = nil) -> Safety.Verdict {
    Safety.judge(action, mode: mode, target: target, appID: app, secureField: secure, field: field, window: window)
}
func asks(_ verdict: Safety.Verdict) -> Bool { if case .ask = verdict { return true }; return false }
func refuses(_ verdict: Safety.Verdict) -> Bool { if case .refuse = verdict { return true }; return false }
check("look mode never acts", refuses(judge(click, .look)) && refuses(judge(.open("Notes"), .look)))
check("ask mode asks", asks(judge(click, .ask)) && asks(judge(.type("hi"), .ask)) && asks(judge(.open("Notes"), .ask)))
check("auto runs a plain click", judge(click, .auto) == .go)
check("auto asks before Send", asks(judge(click, .auto, "Send Message")))
check("auto asks before unnamed targets", asks(judge(click, .auto, nil)))
check("cmd+return always asks", asks(judge(.key("cmd+return"), .auto)))
let site = Action.type("youtube.com\n"), word = "com.microsoft.Word", chrome = "com.google.Chrome"
func go(_ action: Action, _ app: String?, _ field: String?, _ name: String?, _ window: String? = nil) -> Bool {
    Safety.judge(action, mode: .auto, target: nil, appID: app, secureField: false, field: field, name: name, window: window) == .go
}
check("the YouTube search from the picture goes through", go(.type("MrBeast new video\n"), chrome, "line", "Поиск", "(1) YouTube - Google Chrome"))
check("searches in any language, and boxes it can't name", ["Search", "Іздеу", "Buscar", "Smart search field", "検索", "Zzyzx", ""].allSatisfy { go(site, chrome, "line", $0, "Some page") } && go(site, chrome, nil, nil, nil) && go(site, chrome, "line", "Search", "WhatsApp"))
check("writes documents without asking", go(.type("one\n\ntwo\n"), word, nil, nil) && go(.key("return"), "com.apple.Notes", "area", nil) && go(.key("delete"), word, nil, nil) && go(site, chrome, "area", "Document content", "Essay - Google Docs") && ["cmd+n", "cmd+s", "cmd+v", "cmd+b", "cmd+z"].allSatisfy { go(.key($0), word, nil, nil) })
check("fills in fields without asking", go(.type("Dana"), chrome, "line", "First name") && go(.key("tab"), chrome, "line", "First name") && go(site, chrome, "line", "Name", "Flashcards for school"))
check("asks an assistant without asking you", go(.type("explain gravity\n"), chrome, "area", "Message ChatGPT", "ChatGPT"))
check("still asks before words go to people", !go(.type("hi\n"), "net.whatsapp.WhatsApp", "area", nil) && !go(.type("hi\n"), chrome, "area", "Напишите сообщение", "Чаты") && !go(.type("hi\n"), chrome, "area", nil, "Slack | general") && !go(.key("cmd+return"), "com.apple.mail", "area", nil) && !go(.key("cmd+shift+d"), "com.apple.mail", nil, nil))
check("still asks before paying", !go(.key("return"), chrome, "line", "Name on card") && !go(.key("return"), chrome, "line", "City", "Checkout - Shop") && !go(.key("return"), chrome, "line", "Город", "Оплата заказа"))
func press(_ target: String?, _ on: String? = nil) -> Bool { judge(.click(x: 1, y: 1, button: .left, count: 1, on: on), .auto, target, chrome) == .go }
check("titles with such words are just titles", press("I spent 24 hours trying to buy everything in one store") && press("Display settings") && press("6 Комнат ! Новый год, ExileShow") && press("Border order patterns explained in detail for beginners"))
check("buttons that are hard to undo still ask", !press("Send") && !press("Buy now, 20% off") && !press("Удалить видео") && !press("Delete all of my old messages") && !press("Place order"))
check("where macOS has no name, Claude's counts", press(nil, "MrBeast video thumbnail") && !press(nil, "Send button") && !press(nil) && !press("Send", "Search"))
func all(_ action: Action, _ said: String, _ target: String? = nil, _ app: String? = "com.google.Chrome", field: String? = nil, name: String? = nil, window: String? = nil) -> Safety.Verdict {
    Safety.judge(action, mode: .all, target: target, appID: app, secureField: false, field: field, name: name, window: window, asked: said)
}
func checks(_ verdict: Safety.Verdict) -> Bool { if case .check = verdict { return true }; return false }
check("both pictures: closes the tab, clicks Send", all(.key("cmd+w"), "close this tab", nil, "com.apple.Safari") == .go && all(click, "send it", "Send", "com.anthropic.claudefordesktop") == .go)
check("does everything asked for, without asking", all(.key("cmd+q"), "close Safari") == .go && all(click, "delete this photo", "Delete") == .go && all(.key("cmd+delete"), "clean up my desktop", nil, "com.apple.finder") == .go && all(.type("late\n"), "tell Dana I'm late", nil, "ru.keepcoder.Telegram", field: "area") == .go && all(click, "напиши Дане привет", "Отправить") == .go && all(click, "install Figma", "Install") == .go && all(.code(folder: "/x", task: "t"), "build an app") == .go && all(click, "open wifi settings", "Wi-Fi", "com.apple.systempreferences") == .go)
check("bigger steps than asked make Claude think again, not you", checks(all(click, "open my mail", "Delete")) && checks(all(click, "show me the photos", "Send")) && checks(all(click, "read this page", "Allow")) && checks(all(.type("rm x\n"), "open notes", nil, "com.apple.Terminal")) && checks(all(click, "go on", nil)))
check("nothing but paying ever asks", [Action.click(x: 1, y: 1, button: .left, count: 1, on: "Buy now")].allSatisfy { asks(all($0, "buy it")) } && ["Send", "Delete", "Log out", "Allow", "Submit", "Install", nil].allSatisfy { !asks(all(click, "", $0)) })
check("Russian requests count as permission", all(click, "удали это фото", "Удалить") == .go && all(click, "отправь ему привет", "Отправить") == .go && refuses(all(click, "напиши, но не отправляй", "Отправить")))
check("your no counts", refuses(all(click, "write to Dana but don't send it", "Send")) && refuses(all(.key("return"), "do not send this", nil, "net.whatsapp.WhatsApp")))
check("passwords stay yours", refuses(Safety.judge(.type("x"), mode: .all, target: nil, appID: nil, secureField: true)))
check("still asks before deleting files", asks(judge(.key("delete"), .auto, nil, "com.apple.finder")) && asks(judge(.key("cmd+delete"), .auto, nil, "com.apple.finder")))
check("writing mode: asks nothing, never into a password", judge(.dictate, .auto, nil, word) == .go && refuses(judge(.dictate, .auto, secure: true)) && refuses(judge(.dictate, .look)) && (try! ReplyParser.parse(#"{"action":{"type":"dictate"}}"#).action) == .dictate)
check("stop writing is a command, not text", writingCommand("Stop writing.") == "stop" && writingCommand("That's all") == "stop" && writingCommand("Scratch that.") == "undo" && writingCommand("we must stop writing letters").isEmpty)
check("auto asks before cmd+q", asks(judge(.key("cmd+q"), .auto)) && judge(.key("cmd+c"), .auto) == .go)
check("auto asks in Terminal", asks(judge(.type("ls"), .auto, nil, "com.apple.Terminal")))
check("passwords are refused in every mode", Mode.allCases.allSatisfy { refuses(judge(.type("x"), $0, secure: true)) })

// Hearing the name and short replies
check("name starts a request", WakeWord.request(in: "Jarvis, open Notes") == "open Notes")
check("name in the middle", WakeWord.request(in: "okay hey jarvis what's this error") == "what's this error")
check("name alone", WakeWord.request(in: "Jarvis") == "")
check("Russian name", WakeWord.request(in: "Джарвис, открой заметки") == "открой заметки")
check("other talk is dropped", WakeWord.request(in: "the orchestra played well") == nil && WakeWord.request(in: "") == nil)
check("the name counts however macOS spells it", ["Jervis open Notes", "Hey Yarvis, open Notes", "Play Jarvis open Notes", "ok jarvis open Notes"].allSatisfy { WakeWord.request(in: $0) == "open Notes" })
check("other words don't wake it", ["we call Jervis tomorrow", "at your service", "the harvest was good", "Castro open Notes"].allSatisfy { WakeWord.request(in: $0) == nil })
check("half a name is no request", WakeWord.request(in: "Jar.") == "" && WakeWord.request(in: "jar of honey") == nil)
check("a learned name wakes it, only at the start", WakeWord.request(in: "This through open Notes", learned: ["this through"]) == "open Notes" && WakeWord.request(in: "go this through", learned: ["this through"]) == nil && WakeWord.request(in: "This through open Notes") == nil)
check("everyday words can't become the name", ["the", "yes", "what is", "Stop", "open", "", "please open my notes now"].allSatisfy { WakeWord.learnable($0) == nil } && WakeWord.learnable("History") == "history" && WakeWord.learnable("Hey Kari") == "kari" && WakeWord.learnable("Yagiz yagiz") == "yagiz")
let some = ["Claude", "Notes", "Safari", "Microsoft Word", "Google Chrome", "WhatsApp", "Calendar", "Terminal"]
check("opens a named app at once", appToOpen("open Notes", from: some) == "Notes" && appToOpen("Can you open the calendar app please?", from: some) == "Calendar" && appToOpen("launch whats app", from: some) == "WhatsApp" && appToOpen("Open Word", from: some) == "Microsoft Word" && appToOpen("открой Safari", from: some) == "Safari")
check("opens Claude, however it is heard", ["open Claude", "open cloud", "open me clod please", "открой мне Клод", "Открой Клауд, пожалуйста", "открой плод", "запусти клод"].allSatisfy { appToOpen($0, from: some) == "Claude" })
check("never another app that isn't meant", ["open cloud", "открой клод"].allSatisfy { appToOpen($0, from: ["Phone", "Notes"]) == nil })
check("Russian app names", appToOpen("открой заметки", from: some) == "Notes" && appToOpen("Открой ворд", from: some) == "Microsoft Word" && appToOpen("запусти хром", from: some) == "Google Chrome" && appToOpen("открой заметки и запиши молоко", from: some) == nil)
check("Russian short words", Spoken("Да.") == .yes && Spoken("Нет, не надо") == .no && Spoken("Всё, спасибо") == .stop && Spoken("Иди спать") == .sleep && Spoken("Хватит работать") == .sleep && Spoken("спать хочу") == .request("спать хочу") && writingCommand("Хватит писать.") == "stop" && WakeWord.request(in: "Привет Джарвис, закрой вкладку") == "закрой вкладку")
check("Russian half sentences wait", isUnfinished("Открой мне") && isUnfinished("напиши что") && !isUnfinished("закрой эту вкладку"))
check("anything more goes to Claude", ["open Notes and write milk", "don't open Notes", "open the thing", "open", "how do I open Notes", "open the reports folder", "notes"].allSatisfy { appToOpen($0, from: some) == nil })
check("go to sleep, however it is said", ["sleep", "Go sleep.", "go to sleep", "Stop working", "Stopped working", "stop working at all", "Good night!"].allSatisfy { Spoken($0) == .sleep } && ["put my Mac to sleep", "why does it stop working", "open Sleep Cycle", "how to sleep better"].allSatisfy { Spoken($0) == .request($0) })
check("thanks ends the conversation", Spoken("Thank you.") == .stop && Spoken("That's all") == .stop && Spoken("thank you note for Dana") == .request("thank you note for Dana"))
check("knows when a sentence wants more", ["open", "write a note to", "Open Notes and", "use Haiku to", "", "I want", "открой"].allSatisfy { isUnfinished($0) } && !["open Notes", "write buy milk", "what is on my screen", "открой заметки"].contains { isUnfinished($0) } && isUnfinished("Dispatch") && !isUnfinished("Downloads", reply: true) && isUnfinished("the", reply: true))
check("spoken yes, no and stop", Spoken("Yes.") == .yes && Spoken("No, don't") == .no && Spoken("Stop!") == .stop)
check("a request holding those words stays a request", Spoken("stop the music") == .request("stop the music") && Spoken("say yes to Dana") == .request("say yes to Dana"))
var heard = Transcript()
heard.add("open notes", pieceFinished: true)
heard.add("and write", pieceFinished: false)
heard.add("and write milk", pieceFinished: false)
check("a pause doesn't lose earlier words", heard.text == "open notes and write milk")
heard = Transcript()
heard.add("open notes", pieceFinished: true)
heard.add("open notes now", pieceFinished: false)
check("a pause doesn't repeat words", heard.text == "open notes now")

// A name of one's own
func called(_ name: String, _ body: () -> Bool) -> Bool { WakeWord.name = name; defer { WakeWord.name = "Jarvis" }; return body() }
check("it starts out as Jarvis", WakeWord.name == "Jarvis")
check("MAGA wakes it, and Jarvis no longer does", called("MAGA") { WakeWord.request(in: "MAGA, open Notes") == "open Notes" && WakeWord.request(in: "hey maga open Notes") == "open Notes" && WakeWord.request(in: "Maga") == "" && WakeWord.request(in: "okay so maga open Notes") == "open Notes" && WakeWord.request(in: "Jarvis open Notes") == nil })
check("the same name in Russian letters", called("MAGA") { WakeWord.request(in: "Мага, открой заметки") == "открой заметки" } && called("Макс") { WakeWord.request(in: "Max, open Notes") == "open Notes" } && called("Алекса") { WakeWord.request(in: "Alexa open Notes") == "open Notes" })
check("a name heard slightly wrong still counts, at the start", called("MAGA") { WakeWord.request(in: "Mega open Notes") == "open Notes" && WakeWord.request(in: "a mega sale") == nil } && called("Friday") { WakeWord.request(in: "Fryday open Notes") == "open Notes" } && called("Computer") { WakeWord.request(in: "Computers open Notes") == "open Notes" })
check("names of two words", called("Big Boss") { WakeWord.request(in: "big boss open Notes") == "open Notes" && WakeWord.request(in: "Hey Bigboss open Notes") == "open Notes" && WakeWord.request(in: "the big day") == nil })
check("other words don't wake a chosen name", called("MAGA") { ["make a note", "my game is on", "magazine", "the music", "магазин закрыт", "", "мама мыла"].allSatisfy { WakeWord.request(in: $0) == nil } } && called("Max") { ["maximum speed", "mix it", "make sure"].allSatisfy { WakeWord.request(in: $0) == nil } })
check("a chosen name can be learned too", called("Zyx") { WakeWord.request(in: "zicks open Notes", learned: ["zicks"]) == "open Notes" })
check("names that can't work are refused, with a reason", ["", "  ", "Al", "R2D2", "stop", "Hey", "open", "yes", "one two three four", "a@b.com", "Supercalifragilisticexpialidocious"].allSatisfy { WakeWord.clean($0) == nil && WakeWord.problem($0) != nil } && WakeWord.clean("  Big   Boss ") == "Big Boss" && WakeWord.clean("Мага") == "Мага")

// Commands that need no AI
func quick(_ text: String, browser: Bool = true, playing: Bool = false) -> Quick? { Quick(text, browser: browser, playing: playing) }
func goes(_ text: String, _ address: String) -> Bool { quick(text) == .go(URL(string: address)!) }
check("tabs, at once, but only in a browser", quick("close this tab") == .keys("cmd+w") && quick("Закрой эту вкладку.") == .keys("cmd+w") && quick("Can you open a new tab please?") == .keys("cmd+t") && quick("close this tab", browser: false) == nil)
check("scrolls at once", quick("scroll down", browser: false) == .scroll(650) && quick("Листай вверх") == .scroll(-650))
check("opens sites at once", goes("open YouTube", "https://youtube.com") && goes("открой ютуб", "https://youtube.com") && goes("go to openai.com", "https://openai.com") && quick("open the thing.") == nil && quick("open my homework") == nil)
check("searches at once", goes("open YouTube and search for cats", "https://www.youtube.com/results?search_query=cats") && goes("search for new MrBeast videos on YouTube", "https://www.youtube.com/results?search_query=new+mrbeast+videos") && goes("Открой ютуб и найди котиков", "https://www.youtube.com/results?search_query=%D0%BA%D0%BE%D1%82%D0%B8%D0%BA%D0%BE%D0%B2") && goes("search YouTube for cats", "https://www.youtube.com/results?search_query=cats") && goes("google black holes", "https://www.google.com/search?q=black+holes") && goes("найди в ютубе котиков", "https://www.youtube.com/results?search_query=%D0%BA%D0%BE%D1%82%D0%B8%D0%BA%D0%BE%D0%B2"))
check("anything more, or less clear, goes to the AI", ["don't close this tab", "close this tab and open Notes", "open YouTube and play the first video", "search for cats and click the first one on YouTube", "search for this on Google", "search for cats", "scroll down to the comments", "open YouTube and", "close all tabs", "why did you close this tab", ""].allSatisfy { quick($0) == nil })
check("a search can't become another address", { if case .go(let url)? = quick("search for a/b?c=d#e&f @evil.com on google") { return url.host == "www.google.com" && url.path == "/search" }; return true }() && quick("open evil.com/path") == nil && quick("open file.sh") == nil)
check("sound keys, and pause only while something plays", quick("volume up") == .sound("louder") && quick("сделай тише") == .sound("quieter") && quick("pause the video", playing: true) == .sound("pause") && quick("pause the video") == nil)

// Picking a model by saying so
func choice(_ text: String) -> Model.Choice? { Model.choice(in: text) }
check("a model for one job", choice("I want to use Haiku for sorting my downloads") == .init(model: .haiku, alone: false) && choice("build a timer app with Opus 5.6") == .init(model: .opus, alone: false))
check("a lasting switch", choice("switch to Opus") == .init(model: .opus, alone: true) && choice("I want to use haiku for this job please") == .init(model: .haiku, alone: true) && choice("okay go back to Sonnet") == .init(model: .sonnet, alone: true))
check("the word alone is not a choice", choice("write a haiku about rain") == nil && choice("open Sonnet 18") == nil && choice("who wrote Opus one") == nil)

// Big jobs
let home = "/Users/me"
check("job folders stay in the home folder", BigJob.folder("~/Projects/timer", home: home) == "/Users/me/Projects/timer" && BigJob.folder("/Users/me/Downloads/", home: home) == "/Users/me/Downloads")
check("other folders are refused", ["/etc", "~", "~/", "/Users/me", "~/Library/Mail", "~/library/Mail", "~/.ssh", "~/a/../../b", "/Users/meg/x"].allSatisfy { BigJob.folder($0, home: home) == nil })
check("a job always asks, and never runs in look mode", asks(judge(.code(folder: "/x", task: "t"), .auto)) && refuses(judge(.code(folder: "/x", task: "t"), .look)))
let trick = "it's; echo pwned $(echo pwned) `id`\n--version"
let script = BigJob.script(claude: "/usr/bin/printf", model: .opus, folder: "/private/tmp", task: trick)!
    .replacingOccurrences(of: "--model claude-opus-5-6 --", with: "'%s|'").replacingOccurrences(of: "rm -f -- \"$0\"\n", with: "")
let shell = Process(), out = Pipe()
shell.executableURL = URL(fileURLWithPath: "/bin/zsh"); shell.arguments = ["-c", script]; shell.standardOutput = out
try! shell.run()
let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
shell.waitUntilExit()
check("a job's text can't run as a command", printed == trick + "|")
check("odd JSON is refused", [#"{"say":"a","say":"b"}"#, #"{"say":"\ud800"}"#, #"{"say":01}"#, #"{"a":1} {"b":2}"#, String(repeating: "[", count: 100_000), "{" + String(repeating: "[", count: 100_000) + "}", #"{"action":{"type":"click","x":1e999,"y":1}}"#].allSatisfy(fails))
check("any text survives the trip through the core", try! ReplyParser.parse(#"{"say":"\ud83d\ude00 \u0000 \" \\ é ж"}"#).say == "😀 \0 \" \\ é ж")
check("Claude can ask", try! ReplyParser.parse(#"{"say":"Which one?","action":null,"ask":true}"#).asks)

// What Claude Code is started with
let setup = Brain.Setup(model: "haiku", effort: "low", systemPrompt: "p")
let arguments = Brain.arguments(setup)
check("Claude gets no tools", arguments[arguments.firstIndex(of: "--tools")! + 1] == "" && arguments.contains("--strict-mcp-config"))
check("API keys are not passed on", Brain.environment(["HOME": "/x", "ANTHROPIC_API_KEY": "k", "CLAUDE_CODE_OAUTH_TOKEN": "t"]).keys.sorted() == ["HOME", "PATH"])
check("sign-in problem is recognised", Brain.explain("Failed to authenticate: this login reached its time limit") == .needsLogin)

// Talking to a stand-in for Claude Code
let fake = CommandLine.arguments[1]
func ask(_ brain: Brain, _ text: String, _ model: String = "haiku", image: Data? = nil) async -> Result<String, BrainError> {
    do { return .success(try await brain.ask(text, jpeg: image, setup: .init(model: model, effort: "low", systemPrompt: "p"))) }
    catch { return .failure(error as? BrainError ?? .failed("\(error)")) }
}
func text(_ result: Result<String, BrainError>) -> String { (try? result.get()) ?? "error: \(result)" }

let brain = Brain(executable: fake, timeout: 3)
let first = text(await ask(brain, "one", image: Data(repeating: 7, count: 400_000)))
check("answer comes back, with a large picture", first.contains("model=haiku n=1 image=true"))
check("same model keeps the conversation", text(await ask(brain, "two")).contains("model=haiku n=2 image=false"))
let switched = text(await ask(brain, "three", "opus"))
check("model switch starts the new model", switched.contains("model=opus n=1"))
check("model switch carries the conversation", switched.contains("one") && switched.contains("two"))
let early = Brain(executable: fake, timeout: 3)
early.warm(.init(model: "sonnet", effort: "low", systemPrompt: "p"))
check("early start is used", text(await ask(early, "a", "sonnet")).contains("model=sonnet n=1"))
early.warm(.init(model: "opus", effort: "low", systemPrompt: "p"))
check("early start with a new model keeps the conversation", text(await ask(early, "b", "opus")).contains("model=opus n=1 image=false Earlier"))
check("sign-in error", await ask(brain, "LOGIN") == .failure(.needsLogin))
check("works again after an error", text(await ask(brain, "four")).contains("model=haiku"))
check("crash is reported", { if case .failure(.failed) = $0 { return true }; return false }(await ask(brain, "CRASH")))
async let hanging = ask(brain, "HANG")
try? await Task.sleep(nanoseconds: 400_000_000)
brain.stop()
check("stop ends a hanging answer", await hanging == .failure(.stopped))
let started = Date()
let after = text(await ask(brain, "after"))
check("the next question goes to the same Claude, at once", !after.contains("n=1 ") && !after.contains("Earlier") && Date().timeIntervalSince(started) < 0.5)
async let stubborn = ask(brain, "STUBBORN")
try? await Task.sleep(nanoseconds: 300_000_000)
brain.stop()
_ = await stubborn
let later = text(await ask(brain, "later"))
check("a Claude that won't let go is started again, and still knows what was said", later.contains("n=1 ") && later.contains("Earlier") && later.contains("later"))
check("slow answers time out", await ask(Brain(executable: fake, timeout: 0.5), "HANG") == .failure(.timedOut))
do { let gone = Brain(executable: fake, timeout: 3); async let last = ask(gone, "HANG"); try? await Task.sleep(nanoseconds: 200_000_000); gone.stop(); _ = await last }
for _ in 0..<40 { brain.stop(); brain.warm(setup) }
check("many quick starts and stops do no harm", text(await ask(brain, "again")).contains("model=haiku"))
brain.forget()
check("new chat forgets", !text(await ask(brain, "five")).contains("one"))
check("missing Claude Code", await ask(Brain(executable: nil), "x") == .failure(.notInstalled))

// AI services, with a stand-in on this Mac
let standIn = Process(), port = Pipe()
standIn.executableURL = URL(fileURLWithPath: "/usr/bin/python3"); standIn.arguments = [(CommandLine.arguments[1] as NSString).deletingLastPathComponent + "/fake-service.py"]; standIn.standardOutput = port
try! standIn.run()
let at = "http://127.0.0.1:" + String(decoding: port.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
let secret = "test-key-123", photo = Data(repeating: 7, count: 300_000)
func talk(_ line: CloudBrain, _ words: String, _ model: String, image: Data? = nil) async -> Result<String, BrainError> {
    do { return .success(try await line.ask(words, jpeg: image, setup: .init(model: model, effort: "low", systemPrompt: "S"))) } catch { return .failure(error as? BrainError ?? .failed("\(error)")) }
}
func why(_ result: Result<String, BrainError>) -> String { if case .failure(let error) = result { return error.message }; return "" }
for (kind, path) in [(Service.claude, "/v1a"), (.openai, "/v1")] {
    let line = CloudBrain(kind, address: at + path, key: secret)!
    let one = text(await talk(line, "one", "m", image: photo)), two = text(await talk(line, "two", "m", image: photo))
    check("\(kind.name): sends words and a picture, and gets the answer", one.contains("turns=1 pictures=1") && one.contains("system=S one"))
    check("\(kind.name): keeps the conversation, but only the newest picture", two.contains("turns=3 pictures=1") && two.hasSuffix("two"))
    check("\(kind.name): a model that doesn't know a setting still works", text(await talk(line, "three", "picky")).contains("extras= "))
    check("\(kind.name): tries once more when it is busy", text(await talk(line, "four", "flaky")).contains("model=flaky"))
    let broke = why(await talk(line, "x", "broke")), gone = why(await talk(line, "x", "gone"))
    check("\(kind.name): explains an empty account and a missing model", broke.contains("no credit left") && gone.contains("Pick another model"))
    line.forget()
    check("\(kind.name): a new conversation starts empty", text(await talk(line, "five", "m")).contains("turns=1"))
}
let cloud = CloudBrain(.openai, address: at + "/v1", key: secret)!
check("says when a model can't see pictures", why(await talk(cloud, "x", "blind", image: photo)).contains("may not be able to see pictures"))
check("a declined answer is said plainly", why(await talk(CloudBrain(.claude, address: at + "/v1a", key: secret)!, "x", "shy")) == "The model declined to answer this.")
let wrongKey = await talk(CloudBrain(.openai, address: at + "/v1", key: "not-the-right-one")!, "x", "m")
check("a refused key is explained, and never shown", { if case .failure(.badKey(let text)) = wrongKey { return !text.contains("not-the-right") && text.contains("didn't accept") }; return false }())
async let waiting = talk(cloud, "x", "slow")
try? await Task.sleep(nanoseconds: 300_000_000)
let stopTime = Date(); cloud.stop()
check("stop ends a waiting answer at once", await waiting == .failure(.stopped) && Date().timeIntervalSince(stopTime) < 1)
let offered = (try? await cloud.models()) ?? []
check("lists only models that chat and see, newest first", offered.map(\.id) == ["gpt-new", "gpt-new-mini", "gpt-old"])
check("Claude's models come with their names", (try? await CloudBrain(.claude, address: at + "/v1a", key: secret)!.models())?.map(\.name) == ["Claude Sonnet 5.6"])
let moved = try? await CloudBrain(.claude, address: at + "/moved", key: secret)!.models()
check("a redirect never carries the key to another address", moved == nil)
check("keys go only to encrypted addresses, or to this Mac", ["http://example.com/v1", "ftp://x", "", "https://", "https://a@evil.com", "http://localhost.evil.com/v1"].allSatisfy { CloudBrain(.other, address: $0, key: "k") == nil } && ["https://api.example.com/v1", "http://localhost:11434/v1"].allSatisfy { CloudBrain(.other, address: $0, key: "") != nil })
check("every built-in address is encrypted", Service.allCases.compactMap(\.address).allSatisfy { $0.hasPrefix("https://") })
let gpts = [Model(id: "gpt-7-mini", name: "GPT-7 mini"), Model(id: "gpt-6-mini", name: "GPT-6 mini"), Model(id: "gpt-7", name: "GPT-7")]
check("models of any service can be named aloud", Model.choice(in: "switch to mini", from: gpts)?.model.id == "gpt-7-mini" && Model.choice(in: "open mini golf", from: gpts) == nil && Model.choice(in: "use Haiku", from: gpts) == nil)
check("services can be named aloud", Model.service(in: "switch to ChatGPT", from: [.openai, .deepseek]) == .openai && Model.service(in: "переключись на дипсик", from: [.openai, .deepseek]) == .deepseek && Model.service(in: "switch to Gemini", from: [.openai]) == nil && Model.service(in: "use ChatGPT to write a poem", from: [.openai]) == nil && Model.service(in: "switch to Claude", from: [.claude]) == .claude)

// Accounts, signed in through a stand-in for the browser and the services
final class Pocket: KeyStore, @unchecked Sendable { var kept: [Service: String] = [:]
    func key(_ service: Service) -> String? { kept[service] }
    func save(_ key: String, _ service: Service) -> Bool { kept[service] = key; return true }
    func remove(_ service: Service) { kept[service] = nil } }
func json(_ url: URL) async -> [String: Any] { (try? await URLSession.shared.data(from: url)).flatMap { try? JSONSerialization.jsonObject(with: $0.0) as? [String: Any] } ?? [:] }
let signIn = SignIn(), pocket = Pocket()
signIn.places = .init(chatgpt: at + "/authorize", token: at + "/token", revoke: at + "/revoke", issuer: "https://issuer.test", openrouter: at + "/orauth", exchange: at + "/orkeys")
var sent: [String: String] = [:], wrongDoor = 0
signIn.openPage = { page in Task {
    let answer = await json(page)
    sent = answer["query"] as? [String: String] ?? [:]
    let back = URL(string: answer["location"] as! String)!
    // Someone else's answer comes first and must not count.
    var forged = URLComponents(url: back, resolvingAgainstBaseURL: false)!
    forged.queryItems = [.init(name: "code", value: "stolen"), .init(name: "state", value: "guess")]
    wrongDoor = ((try? await URLSession.shared.data(from: forged.url!))?.1 as? HTTPURLResponse)?.statusCode ?? 0
    _ = try? await URLSession.shared.data(from: back)
} }
check("OpenRouter hands over a key after signing in", (try? await signIn.openRouter()) == secret && sent["code_challenge_method"] == "S256" && sent["callback_url"]?.hasPrefix("http://localhost:") == true)
check("an answer from another page is ignored", wrongDoor == 404)
var pass = try? await signIn.chatGPT(last: nil)
check("ChatGPT signs in with a client of its own", pass?.client == "oaiapp_1" && pass?.access == "access-1" && sent["client_id"] == "dynamic_agent_client" && sent["scope"]?.contains("chatgpt.tokens.use.direct") == true && sent["redirect_uri"]?.hasPrefix("http://127.0.0.1:") == true && sent["ext_agent_host_id"]?.hasPrefix("urn:uuid:") == true)
pocket.kept[.chatgpt] = pass?.text
check("the sign-in is kept whole", PlanPass(pocket.kept[.chatgpt]) == pass)
let plan = Plan(pocket, signIn.places), member = CloudBrain(.chatgpt, address: at + "/plan") { try await plan.access() }!
check("lists the plan's own models, in their order", (try? await member.models())?.map(\.id) == ["gpt-6.2-sol", "gpt-6.1-sol"])
let one = text(await talk(member, "one", "m", image: photo)), two = text(await talk(member, "two", "m"))
check("a ChatGPT plan answers, sees pictures and keeps the conversation", one.contains("turns=1 pictures=1 stored=False system=S one") && two.contains("turns=3 pictures=0"))
check("it does without settings a model doesn't know", text(await talk(member, "x", "picky")).contains("model=picky"))
check("a used-up plan is explained", await talk(member, "x", "used") == .failure(.planUsed))
let cut = await talk(member, "x", "cut"), broken = why(await talk(member, "x", "fails"))
check("a broken-off answer is never taken for a whole one", why(cut).contains("problem right now") && broken.contains("it broke"))
pass?.until = Date(); pocket.kept[.chatgpt] = pass?.text
async let left = plan.access(), right = plan.access()
let both = [try? await left, try? await right]
check("an old sign-in is renewed once, for everyone waiting", both == ["access-2", "access-2"] && PlanPass(pocket.kept[.chatgpt])?.refresh == "refresh-2")
let again = try? await signIn.chatGPT(last: PlanPass(pocket.kept[.chatgpt]))
check("signing in again uses the same client", again?.client == "oaiapp_1" && sent["client_id"] == "oaiapp_1" && sent["id_token_hint"]?.isEmpty == false && sent["agent_name_hint"] == nil)
await signIn.leave(again!)
let toldThem = (try? await URLSession.shared.data(from: URL(string: at + "/revoked")!)).flatMap { try? JSONSerialization.jsonObject(with: $0.0) as? [String] }
check("signing out tells OpenAI", toldThem == [again!.refresh])
pass?.until = Date(); pass?.refresh = "old"; pocket.kept[.chatgpt] = pass?.text
check("an ended sign-in asks to sign in again", why(await talk(member, "x", "m")) == "ChatGPT needs you to sign in again.")
signIn.openPage = { _ in }
async let forgotten = { () async -> BrainError? in do { _ = try await signIn.openRouter(); return nil } catch { return error as? BrainError } }()
try? await Task.sleep(nanoseconds: 300_000_000); signIn.cancel()
check("a sign-in can be given up", await forgotten == .stopped)
check("no Claude sign-in is offered, only what each service allows", Service.allCases.filter(\.signsIn) == [.chatgpt, .openrouter])
standIn.terminate()

print(failures == 0 ? "All checks passed." : "\(failures) failed.")
exit(failures == 0 ? 0 : 1)
