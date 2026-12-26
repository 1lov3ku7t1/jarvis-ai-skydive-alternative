import AppKit

// Checks how Jarvis behaves, with a stand-in for Claude. With "show", a state and a file, it saves a picture of the bar instead.
signal(SIGPIPE, SIG_IGN)
UserDefaults.standard.setVolatileDomain(["mode": "", "handsFree": false, "showsSteps": true, "jarvisNames": [String](), "assistantName": ""], forName: UserDefaults.argumentDomain)
@MainActor func makeAgent() -> Agent { Agent(brain: Brain(executable: CommandLine.arguments[1], timeout: 5)) }

@MainActor func run() async -> Int32 {
    var failures: Int32 = 0
    func check(_ name: String, _ passed: Bool) { print(passed ? "ok    \(name)" : "FAIL  \(name)"); if !passed { failures += 1 } }
    let agent = makeAgent()
    var opened: [Ears.Purpose] = []
    agent.listen = { opened.append($0) }
    agent.look = { Shot(jpeg: Data([1]), size: CGSize(width: 100, height: 100), frame: CGRect(x: 0, y: 0, width: 200, height: 200), app: "Test", appPID: nil) }
    func wait() async { for _ in 0..<120 where agent.working { try? await Task.sleep(nanoseconds: 50_000_000) } }
    func ask(_ text: String, _ mode: Mode) async -> String {
        agent.stop(); agent.mode = mode; agent.hear(.heard(text)); await wait()
        return agent.note?.text ?? ""
    }
    let question = await ask("Why did the export fail?", .auto)
    check("a question shows a small message", question.contains("disk is full") && agent.note?.kind == .answer && agent.phase == .listening)
    let silent = await ask("SILENT", .auto)
    check("a finished task shows no message", silent.isEmpty && agent.note == nil && agent.phase == .done)
    if Hands.allowed { check("no talking while acting", await ask("OPEN", .auto).isEmpty && agent.log.last == "did: Wait 0 s") }
    let looked = await ask("CLICK", .look)
    check("look mode blocks a click", looked.contains("can't click") && agent.log.last?.hasPrefix("blocked: Click") == true)
    if !Hands.allowed { check("no permission means no click", await ask("CLICK", .auto).contains("needs Accessibility permission")) }
    check("a point off the screen does nothing", await ask("FAR", .auto).contains("Missed."))
    check("unreadable answers end the task", await ask("PROSE", .auto).contains("couldn't be read"))

    agent.hear(.heard("SLOW"))
    try? await Task.sleep(nanoseconds: 300_000_000)
    agent.hear(.heard("stop"))
    check("saying stop ends the task", !agent.working && agent.phase == .idle && agent.note == nil)
    agent.hear(.heard("SLOW"))
    try? await Task.sleep(nanoseconds: 300_000_000)
    agent.hear(.heard("Why did the export fail?"))
    await wait()
    check("a new request replaces the old one", agent.note?.text.contains("disk is full") == true)
    agent.hear(.nothing); agent.hear(.listening)
    check("the old message leaves when you call again", agent.note == nil && agent.phase == .listening)
    agent.hear(.nothing)
    check("silence goes back to rest", agent.phase == .idle && !agent.working)
    agent.look = { .blind }
    let blind = await ask("OPEN", .auto)
    check("without permissions it can still open things", blind.isEmpty && agent.log.last == "did: Wait 0 s" && Shot.blind.global(0, 0) == nil)
    agent.look = { throw Trouble("Jarvis needs Screen Recording permission. Open Setup to allow it.") }
    check("missing screen permission is explained", await ask("hi", .auto).contains("Screen Recording"))

    agent.look = { Shot(jpeg: Data([1]), size: CGSize(width: 100, height: 100), frame: CGRect(x: 0, y: 0, width: 200, height: 200), app: "Test", appPID: nil) }
    check("starts with Sonnet 5.6", makeAgent().model == .sonnet && Model.sonnet.id == "claude-sonnet-5-6")
    let once = await ask("use Haiku for this, WHOAMI", .auto)
    let after = await ask("WHOAMI", .auto)
    check("a model for one job, then back to Sonnet", once == "claude-haiku-5-5" && after == "claude-sonnet-5-6")
    agent.hear(.heard("switch to Opus"))
    let switched = agent.note?.text ?? "", kept = await ask("WHOAMI", .auto)
    check("a lasting switch says so and stays", switched == "Opus 5.6 from now on." && kept == "claude-opus-5-6")
    agent.model = .sonnet
    let which = await ask("use Haiku to sort, WHICH", .auto)
    check("a question waits for a reply", which.contains("Which folder? (claude-haiku-5-5)") && agent.note?.asks == true)
    agent.draft = "WHOAMI Downloads"; agent.sendTyped(); await wait()
    check("a typed reply goes on with the same model", agent.note?.text == "claude-haiku-5-5")

    agent.stop()
    func asked() -> Int { agent.log.filter { $0.hasPrefix("asked: ") }.count }
    var count = asked()
    agent.hear(.listening); agent.hear(.partial("Why did the export fail?")); await wait()
    let soon = agent.note?.text.contains("disk is full") == true
    agent.hear(.heard("why did the export fail"))
    check("answers before you finish talking, and only once", soon && asked() == count + 1 && agent.note != nil)
    count = asked()
    agent.hear(.listening); agent.hear(.partial("go SLOW")); agent.hear(.partial("go SLOW and")); agent.hear(.partial("go SLOW and WHOAMI")); agent.hear(.heard("go SLOW and WHOAMI now"))
    check("more words replace what it began", asked() == count + 3 && agent.log.last == "asked: go SLOW and WHOAMI now")
    agent.stop(); count = asked()
    agent.hear(.listening); agent.hear(.partial("write a note to")); agent.hear(.partial("yes")); agent.hear(.partial("use Opus"))
    check("doesn't start on half a sentence", asked() == count && !agent.working && agent.model == .sonnet)
    agent.hear(.partial("go SLOW")); agent.hear(.partial("stop"))
    check("stop works at once", !agent.working && agent.phase == .idle)
    agent.hear(.listening); agent.hear(.partial("Dispatch"))
    check("doesn't jump on a single word", asked() == count + 1 && !agent.working)
    opened = []
    agent.hear(.heard("WHICH")); await wait()
    let listens = opened.last == .reply && agent.note?.asks == true
    agent.hear(.listening); agent.hear(.partial("Downloads")); await wait(); agent.hear(.heard("downloads"))
    check("after a question you just answer, even with one word", listens && agent.log.last == "asked: Downloads" && agent.note?.text.contains("disk is full") == true)
    var said = "please WHICH one"
    agent.soFar = { said }
    opened = []; agent.hear(.listening); agent.hear(.partial("please WHICH one")); said = "please WHICH one of"; await wait()
    check("holds its question while you still talk", opened.isEmpty && agent.note == nil && agent.phase == .listening)
    agent.hear(.heard("please WHICH one now")); await wait()
    check("then asks and listens", opened.last == .reply && agent.note?.asks == true)
    agent.soFar = { "" }
    agent.stop(); opened = []; agent.mode = .ask
    agent.hear(.heard("JOB")); for _ in 0..<60 where agent.question == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
    let title = agent.question?.title
    agent.hear(.listening); agent.hear(.heard("yes")); await wait()
    check("a spoken yes answers an approval", title == "Open No Such App" && opened.contains(.reply) && agent.question == nil && agent.note?.text.contains("disk is full") == true && !agent.log.contains { $0.hasPrefix("declined") })
    agent.hear(.heard("JOB")); for _ in 0..<60 where agent.question == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
    agent.hear(.listening); agent.hear(.nothing)
    check("does everything by default", makeAgent().mode == .all)
    check("silence never counts as yes", agent.question != nil && agent.working)
    agent.stop()
    agent.mode = .auto
    agent.hear(.listening); agent.hear(.partial("use Haiku for this WHOAMI")); await wait()
    let quick = agent.note?.text
    agent.hear(.heard("use Haiku for this WHOAMI please")); await wait()
    check("keeps the model while the request grows", quick == "claude-haiku-5-5" && agent.note?.text == "claude-haiku-5-5")
    agent.stop()
    var hands: Bool?
    opened = []
    agent.setEars = { on, _ in hands = on }
    agent.teach()
    let asked = agent.teaching == 0
    agent.hear(.heard("This through")); agent.hear(.heard("This through")); agent.hear(.heard("Jarvis"))
    check("learns a voice in three tries, then listens for the name", asked && opened == [.name, .name, .name] && agent.names == ["this through"] && agent.teaching == nil && hands == true && agent.note?.text.hasPrefix("Got it") == true)
    agent.teach(); agent.hear(.heard("yes"))
    check("won't learn an everyday word", agent.teaching == nil && agent.names == ["this through"] && agent.note?.kind == .problem && !agent.working)
    agent.teach(); agent.hear(.trouble("no sound"))
    check("says so when it hears nothing", agent.teaching == nil && agent.note?.text == "no sound")

    // A doubtful step: Claude thinks twice, the person isn't asked.
    agent.mode = .all; agent.rule = { _ in .check("This may delete something.") }
    var tried = 0
    agent.openApp = { _ in tried += 1 }
    agent.hear(.heard("JOB for me")); await wait()
    check("a doubtful step goes back to Claude once, then happens", tried == 1 && agent.question == nil && agent.log.contains { $0.hasPrefix("checked: Open No Such App") })
    agent.rule = nil; agent.mode = .auto; agent.stop()
    // An engine that repeats itself.
    let told = ["открой", "клауд", "закрой", "эту", "вкладку"]
    check("old words are taken off, new ones stay", Ears.newWords("Джарвис открой Клауд закрой эту вкладку найди видео", after: "Джарвис открой Клауд", reported: told) == "найди видео" && Ears.newWords("Джарвис открой Клауд найди видео", after: "Джарвис открой Клауд", reported: []) == "найди видео")
    check("the same command may be given twice", Ears.newWords("закрой эту вкладку", after: "закрой эту вкладку", reported: told) == "закрой эту вкладку" && Ears.newWords("закрой эту вкладку закрой эту вкладку", after: "", reported: told) == "закрой эту вкладку")
    check("a new sentence is left alone", Ears.newWords("open the calendar", after: "open Notes", reported: ["open", "notes"]) == "open the calendar")
    check("the engine that is ahead counts, unless it heard something else", Ears.ahead("close this", "Close this tab.") == "Close this tab." && Ears.ahead("close this tab", "close this") == "close this tab" && Ears.ahead("close this tab", "clothes this tab now") == "close this tab")
    check("a misheard name is cut off", Ears.withoutMisheardName("Hey Margo open YouTube", "Open YouTube.") == "open YouTube" && Ears.withoutMisheardName("open YouTube", nil) == "open YouTube" && Ears.withoutMisheardName("write to Margo", "close it") == "write to Margo")
    // Several steps at once.
    var looks = 0
    let see = agent.look
    agent.look = { looks += 1; return .blind }
    var before2 = agent.log.count
    agent.hear(.heard("BATCH and DONE")); await wait()
    check("a sure task needs one look, not four", looks == 1 && agent.log.dropFirst(before2).filter { $0.hasPrefix("did: Wait") }.count == 3 && agent.note == nil)
    looks = 0; agent.hear(.heard("BATCH for me")); await wait()
    check("an unsure one looks again at the end", looks == 2)
    before2 = agent.log.count; agent.openApp = { _ in }; agent.frontName = { "Something" }
    agent.hear(.heard("FRONT please")); try? await Task.sleep(nanoseconds: 3_400_000_000); await wait()
    check("never types into the wrong app", agent.note?.text == "not in front" && !agent.log.dropFirst(before2).contains { $0.hasPrefix("did: Wait") })
    agent.look = see; agent.stop()
    // Writing down what is said.
    var page = ""
    agent.mayAct = { true }
    agent.frontApp = { 1 }
    agent.typeText = { page += $0 }
    agent.eraseText = { page.removeLast($0) }
    func settle() async { try? await Task.sleep(nanoseconds: 900_000_000) }
    agent.hear(.heard("WRITEDOWN please")); await wait()
    check("writing mode starts and listens", agent.writing && agent.visible && opened.last == .dictate)
    agent.hear(.listening); agent.hear(.partial("dear dana")); agent.hear(.heard("dear dana")); agent.hear(.heard("why did the export fail")); await settle()
    check("writes every sentence down instead of answering it", page == "Dear dana. Why did the export fail." && agent.note == nil && agent.writing)
    agent.hear(.heard("scratch that")); await settle()
    check("scratch that takes the last one back", page == "Dear dana.")
    agent.hear(.heard("write an essay")); await settle()
    check("never writes an answer in place of the words", page == "Dear dana. write an essay")
    agent.hear(.heard("the end")); agent.hear(.heard("stop writing")); await settle()
    check("stop writing ends it, after the last words", page.hasSuffix(" The end.") && !agent.writing && agent.talking && opened.last == .follow)
    agent.stop()
    agent.hear(.heard("WRITEDOWN please")); await wait(); page = ""
    agent.frontApp = { 2 }; agent.hear(.heard("secret words")); await settle()
    check("stops writing when another app comes to the front, and keeps the words", page.isEmpty && !agent.writing && agent.note?.text.contains("Secret words.") == true)
    agent.mayAct = { Hands.allowed }; agent.stop()
    check("Pieces of text keep line breaks apart", Hands.pieces("Hello, dear Dana 👩‍👩‍👧\nYes").joined() == "Hello, dear Dana 👩‍👩‍👧\rYes" && Hands.pieces("a\n\nb") == ["a", "\r", "\r", "b"])
    check("finds installed apps", Hands.apps().keys.contains("Safari") && Hands.apps().keys.contains("Calculator"))
    // API keys, kept in memory here instead of the Keychain.
    final class Pocket: KeyStore { var kept: [Service: String] = [:]
        func key(_ service: Service) -> String? { kept[service] }
        func save(_ key: String, _ service: Service) -> Bool { kept[service] = key; return true }
        func remove(_ service: Service) { kept[service] = nil } }
    UserDefaults.standard.removeObject(forKey: "service"); UserDefaults.standard.removeObject(forKey: "address")
    let pocket = Pocket(), fresh = Agent(keys: pocket)
    fresh.listen = { _ in }; fresh.setEars = { _, _ in }; fresh.look = { .blind }; fresh.openApp = { _ in }
    fresh.hear(.heard("what time is it")); for _ in 0..<40 where fresh.working { try? await Task.sleep(nanoseconds: 50_000_000) }
    check("without a key it asks for one", fresh.service == nil && fresh.note?.needsKey == true)
    fresh.showKeys = true
    let empty = await fresh.connect(.claude, key: " "), odd = await fresh.connect(.claude, key: "two words"), unsafe = await fresh.connect(.other, key: "k", address: "http://example.com")
    check("refuses keys and addresses that can't be right, and saves nothing", empty != nil && odd != nil && unsafe != nil && pocket.kept.isEmpty && fresh.service == nil)
    pocket.kept[.deepseek] = "k"; pocket.kept[.openai] = "k"
    check("uses a saved key and switches by voice", fresh.use(.deepseek) && fresh.service == .deepseek && !fresh.use(.gemini) && fresh.service == .deepseek)
    fresh.hear(.heard("switch to ChatGPT"))
    check("says which AI answers now", fresh.service == .openai && fresh.note?.text.hasPrefix("ChatGPT (OpenAI) from now on") == true)
    fresh.forgetKey(.openai)
    check("a deleted key is gone, and so is the AI", pocket.kept[.openai] == nil && fresh.service == nil)
    check("no key ever lands in the settings", !UserDefaults.standard.dictionaryRepresentation().values.contains { "\($0)" == "k" })
    check("the instructions fit the AI", Agent.instructions(.all, thousandths: true, code: false).contains("0 to 1000") && !Agent.instructions(.all, code: false).contains("\"code\"") && Agent.instructions(.all, code: true).contains("\"code\" hands") && Agent.instructions(.all, code: true).contains("are pixels") && !Agent.instructions(.all).contains("\\("))
    fresh.stop(); UserDefaults.standard.removeObject(forKey: "service")
    // A name of one's own.
    var restarted = 0
    agent.nameChanged = { restarted += 1 }
    let refused = agent.rename("stop"), still = agent.name
    let took = agent.rename(" MAGA ")
    check("takes a new name, forgets how the old one sounded, and answers to it", refused != nil && still == "Jarvis" && took == nil && agent.name == "MAGA" && agent.names.isEmpty && restarted == 1 && Agent.instructions(.all).contains("You are MAGA,") && WakeWord.request(in: "MAGA open Notes") == "open Notes")
    agent.rename("MAGA"); agent.rename("Jarvis")
    check("the same name changes nothing", restarted == 2)
    UserDefaults.standard.removeObject(forKey: "assistantName")
    // Commands without the AI.
    var sites: [String] = [], scrolled: [Double] = []
    agent.openSite = { sites.append($0.absoluteString); return true }; agent.scrollPage = { scrolled.append($0) }
    agent.frontID = { "com.google.Chrome" }; agent.mode = .all; agent.mayAct = { true }
    let logged = agent.log.count
    agent.hear(.listening); agent.hear(.partial("open YouTube and search for cats")); await wait(); agent.hear(.heard("open YouTube and search for cats"))
    check("searches at once, once, without the AI", sites == ["https://www.youtube.com/results?search_query=cats"] && agent.note == nil && agent.log.dropFirst(logged).filter { $0.hasPrefix("at once") }.count == 1)
    agent.hear(.heard("scroll down")); await wait()
    check("scrolls at once", scrolled == [650])
    agent.otherHearings = { _ in ["open YouTube and search for hats"] }
    agent.hear(.heard("open YouTube and search for cats")); await wait()
    check("when the engines disagree the AI decides", sites.count == 1 && agent.note != nil)
    agent.otherHearings = { _ in [] }; agent.mode = .ask; agent.hear(.heard("open YouTube")); await wait()
    check("asking mode stays asking mode", sites.count == 1)
    agent.mode = .auto; agent.mayAct = { Hands.allowed }; agent.stop()
    // Sleep.
    agent.setEars = { on, _ in hands = on }
    agent.handsFree = true; agent.docked = true
    agent.hear(.listening); agent.hear(.heard("go SLOW")); try? await Task.sleep(nanoseconds: 200_000_000)
    let awake = agent.visible && agent.working
    agent.hear(.listening); agent.hear(.partial("stop working"))
    check("stop working makes it vanish and stop at once", awake && agent.asleep && !agent.visible && !agent.working && !agent.talking && hands == false && !agent.hearsName)
    agent.summoned = true
    check("asleep it doesn't show, not even at the camera", !agent.visible)
    agent.summoned = false; agent.wake()
    check("waking brings it back, listening", !agent.asleep && agent.visible && hands == true)
    agent.hear(.listening); agent.hear(.heard("sleep"))
    check("one word is enough too", agent.asleep)
    opened = []; agent.talk()
    check("the shortcut wakes it and listens", !agent.asleep && opened == [.request])
    agent.stop(); agent.docked = false

    // Its own cursor, off the screen.
    let ghost = Ghost(shift: -6000)
    var steps: [Doing] = []
    agent.watch = { steps.append($0) }
    let place = CGPoint(x: 500, y: 300), screenTop = NSScreen.screens[0].frame.maxY
    await ghost.show(.at(place, click: true))
    check("the cursor goes to the place and ripples", ghost.visible && ghost.tip == place && ghost.ripples == 1 && ghost.panel.frame.minX == 500 - Ghost.inset - 6000 && ghost.panel.frame.maxY == screenTop - 300 + Ghost.inset)
    check("it is small, clear and never takes a click", ghost.panel.frame.width < 80 && ghost.panel.frame.height < 80 && ghost.panel.ignoresMouseEvents && !ghost.panel.isOpaque && !ghost.panel.canBecomeKey)
    await ghost.show(.done); try? await Task.sleep(nanoseconds: 1_500_000_000)
    check("it leaves when the work is done", !ghost.panel.isVisible)
    steps = []; agent.hear(.heard("open the calendar")); await wait(); try? await Task.sleep(nanoseconds: 200_000_000)
    let seen = steps; steps = []; agent.showsSteps = false; agent.hear(.heard("open Notes")); await wait()
    check("it shows steps, and can be switched off", seen.first == .press && seen.last == .done && !steps.contains(.press))
    agent.showsSteps = true; agent.stop(); agent.watch = nil

    // Two engines heard it differently.
    agent.otherHearings = { _ in ["VERSIONS please", "seen"] }
    agent.hear(.heard("version please")); await wait()
    check("Claude gets both versions of what was heard", agent.note?.text == "got both")
    agent.otherHearings = { _ in ["use Haiku for WHOAMI"] }
    agent.hear(.nothing); agent.hear(.heard("use high glue for WHOAMI")); await wait()
    check("a model name counts in either version", agent.note?.text == "claude-haiku-5-5")
    agent.otherHearings = { _ in [] }
    // A conversation: several tasks in a row, the name said once.
    agent.stop(); agent.note = nil; opened = []
    var apps: [String] = []
    agent.openApp = { apps.append($0) }
    let before = agent.log.count
    agent.hear(.listening); agent.hear(.partial("open Notes")); agent.hear(.heard("open notes")); await wait()
    check("opens an app at once, without Claude", apps == ["Notes"] && agent.note == nil)
    check("stays after a task and hears the next", agent.talking && agent.visible && opened.last == .follow)
    agent.hear(.listening); agent.hear(.heard("Why did the export fail?")); await wait()
    let second = agent.note?.text.contains("disk is full") == true && agent.talking && agent.phase == .listening && opened.last == .follow
    agent.hear(.listening)
    check("a second task works, and its answer stays", second && agent.note != nil)
    agent.hear(.heard("SILENT please")); await wait()
    agent.hear(.listening); agent.hear(.heard("open the calendar")); await wait()
    agent.hear(.listening); agent.hear(.heard("Why again?")); await wait()
    check("a third, fourth and fifth work too", apps == ["Notes", "Calendar"] && agent.note != nil && agent.talking && agent.log.dropFirst(before).filter { $0.hasPrefix("asked: ") }.count == 5)
    agent.hear(.listening); agent.hear(.heard("go SLOW")); try? await Task.sleep(nanoseconds: 300_000_000)
    let busy = agent.working
    agent.hear(.listening); agent.hear(.partial("WHOAMI too")); agent.hear(.heard("WHOAMI too"))
    let noted = agent.working && agent.log.last == "added: WHOAMI too"; await wait()
    check("more said during a task is added to it", busy && noted && agent.note?.text == "claude-sonnet-5-6")
    agent.hear(.listening); agent.hear(.heard("thank you"))
    check("thank you ends it", !agent.talking && !agent.visible && agent.phase == .idle)
    agent.hear(.listening); agent.hear(.heard("SILENT please")); await wait(); agent.hear(.nothing); try? await Task.sleep(nanoseconds: 1_700_000_000)
    check("so does silence", !agent.talking && !agent.visible)
    check("waits for your hands, not its own", Hands.busy(idle: 0.2, sinceOwn: 5) && !Hands.busy(idle: 0.2, sinceOwn: 0.2) && !Hands.busy(idle: 3, sinceOwn: 100))
    agent.stop()

    let perch = Perch(agent: agent, shift: -6000) // Off the screen.
    agent.stop()
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    let rest = perch.panel.frame
    agent.note = .init(kind: .answer, text: "Hello")
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    let open = perch.panel.frame
    agent.note = nil
    try? await Task.sleep(nanoseconds: 1_200_000_000)
    check("nothing to see or click at rest", !agent.visible && rest.width < 40 && perch.panel.ignoresMouseEvents)
    check("grows for a message, then shrinks back", open.width > 300 && open.height > 80 && perch.panel.frame == rest)
    check("hangs right under the camera", abs(open.midX + 6000 - Perch.camera.midX) < 1 && open.maxY == Perch.camera.minY)
    perch.pointerMoved(to: NSPoint(x: Perch.camera.midX, y: Perch.camera.maxY))
    try? await Task.sleep(nanoseconds: 100_000_000)
    let shown = agent.visible && !perch.panel.ignoresMouseEvents
    perch.pointerMoved(to: .zero)
    try? await Task.sleep(nanoseconds: 900_000_000)
    check("pointing at the camera shows it, leaving hides it", shown && !agent.visible)
    agent.note = .init(kind: .answer, text: "Which one?", asks: true)
    check("a question doesn't take the keyboard", !perch.panel.isKeyWindow && !perch.panel.canBecomeKey)
    check("stays above other apps, never takes the keyboard", perch.panel.level == .statusBar && perch.panel.collectionBehavior.contains(.canJoinAllSpaces) && !perch.panel.canBecomeKey)

    agent.stop()
    let window = CGRect(x: 100, y: 50, width: 900, height: 700)
    perch.dock(to: window)
    try? await Task.sleep(nanoseconds: 1_200_000_000)
    let docked = perch.panel.frame, top = NSScreen.screens[0].frame.maxY
    check("beside Claude's search button only the small wing shows", agent.resting && docked.width < 50 && docked.height < 40 && !perch.panel.ignoresMouseEvents)
    check("it sits in Claude's title bar", docked.minX == 100 + 215 - 6000 && docked.maxY == top - 50 - 3)
    perch.dock(to: window.offsetBy(dx: 40, dy: 20))
    check("it follows Claude's window", perch.panel.frame.minX == docked.minX + 40 && perch.panel.frame.maxY == docked.maxY - 20)
    perch.dock(to: window)
    perch.drag(to: NSPoint(x: 500, y: 500), ended: false)
    perch.drag(to: NSPoint(x: 560, y: 490), ended: true)
    check("it can be dragged", perch.panel.frame.minX == docked.minX + 60 && perch.panel.frame.maxY == docked.maxY - 10)
    perch.drag(to: NSPoint(x: 0, y: 0), ended: false)
    perch.drag(to: NSPoint(x: -9000, y: 9000), ended: true)
    check("it can't be dragged off the window", perch.panel.frame.minX == 100 - 6000 && perch.panel.frame.maxY == top - 50)
    let left = perch.panel.frame.minX
    perch.pointerMoved(to: NSPoint(x: perch.panel.frame.midX, y: perch.panel.frame.midY))
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    check("pointing at it opens the bar without moving the wing", !agent.resting && perch.panel.frame.width > 120 && perch.panel.frame.minX == left)
    let middle = NSPoint(x: perch.panel.frame.minX + 12, y: perch.panel.frame.maxY - 14)
    agent.hear(.heard("go SLOW")); agent.tuckAway()
    let shut = agent.resting && agent.visible && !agent.working && !agent.asleep
    perch.pointerMoved(to: middle)
    let staysShut = !agent.summoned
    perch.pointerMoved(to: .zero); perch.pointerMoved(to: middle)
    check("x stops and hides the bar, and the wing stays in Claude", shut && staysShut && agent.summoned)
    agent.tuckAway(); agent.hear(.listening)
    check("after x it still answers to its name", agent.phase == .listening && agent.visible)
    agent.stop()
    perch.dock(to: nil)
    try? await Task.sleep(nanoseconds: 1_200_000_000)
    check("in other apps it goes back to the camera, unseen", !agent.visible && perch.panel.frame == rest && perch.panel.ignoresMouseEvents)
    return failures
}

@MainActor var shownGhost: Ghost?
final class NoKeys: KeyStore { func key(_ service: Service) -> String? { nil }; func save(_ key: String, _ service: Service) -> Bool { false }; func remove(_ service: Service) {} }

/// With "photo:" before the state, the page behind is a picture, for the README.
@MainActor func show(_ asked: String) {
    let photo = asked.hasPrefix("photo:"), state = asked.replacingOccurrences(of: "photo:", with: "")
    if state == "newkey" || state == "welcome" { UserDefaults.standard.removeObject(forKey: "service") }
    let agent = state == "newkey" || state == "welcome" ? Agent(keys: NoKeys()) : makeAgent()
    agent.showSetup = state == "setup" || state == "welcome"
    agent.showKeys = state.hasPrefix("keys") || state == "newkey"
    // A page to look through. Both windows stay behind the wallpaper, because macOS draws nothing off the screen.
    let hidden = Int(CGWindowLevelForKey(.desktopWindow)) - 10
    let dark = state.hasSuffix("-dark")
    let camera = Perch.camera
    let back = NSWindow(contentRect: NSRect(x: camera.midX - 260, y: camera.minY - 680, width: 520, height: 680), styleMask: .borderless, backing: .buffered, defer: false)
    back.backgroundColor = dark ? NSColor(white: 0.12, alpha: 1) : .white
    let page = NSTextField(wrappingLabelWithString: Array(repeating: "Quarterly notes: revenue grew in the north, costs fell in the south, and the plan for spring is still open.", count: 22).joined(separator: " "))
    page.font = .systemFont(ofSize: 15); page.textColor = dark ? .white : .black
    page.frame = NSRect(x: 16, y: 10, width: 488, height: 660)
    back.contentView?.addSubview(page)
    if photo, let picture = NSImage(contentsOfFile: "docs/banner.png") {
        page.isHidden = true
        let view = NSImageView(frame: NSRect(x: -560, y: 30, width: 1536, height: 864))
        view.image = picture; view.imageScaling = .scaleAxesIndependently
        back.contentView?.addSubview(view)
    }
    back.level = .init(rawValue: hidden)
    back.orderFrontRegardless()
    let perch = Perch(agent: agent, level: .init(rawValue: hidden + 1))
    switch state.replacingOccurrences(of: "-dark", with: "") {
    case "summoned": agent.summoned = true
    case "ghost":
        let ghost = Ghost(level: .init(rawValue: hidden + 1)), top = NSScreen.screens[0].frame.maxY
        shownGhost = ghost
        Task { await ghost.show(.at(CGPoint(x: back.frame.midX, y: top - back.frame.maxY + 60), click: false)); try? await Hands.pause(1.35); await ghost.show(.press) }
    case "listening": agent.phase = .listening
    case "teach": agent.listen = { _ in }; agent.teach()
    case "answer": agent.note = .init(kind: .answer, text: "The export failed because the disk is full. Free up about 2 GB and try again.")
    case "question": agent.note = .init(kind: .answer, text: "There are two folders called Reports. Do you mean the one on the Desktop or the one in Documents?", asks: true)
    case "ask": agent.phase = .thinking; agent.question = .init(title: "Click “Send Message”", reason: "This may be hard to undo.")
    default: break
    }
    // Only this program's own windows, which needs no screen permission.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
        typealias Take = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let take = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"), to: Take.self)
        var ids: [UnsafeRawPointer?] = ((shownGhost.map { [$0.panel] } ?? []) + [perch.panel, back]).map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let top = NSScreen.screens[0].frame.maxY
        let rect = CGRect(x: back.frame.minX, y: top - back.frame.maxY, width: 520, height: state.hasPrefix("ghost") ? 140 : min(680, perch.panel.frame.height + 40))
        if let image = take(rect, CFArrayCreate(nil, &ids, ids.count, nil), 0)?.takeRetainedValue() {
            try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[4]))
        } else { print("no picture") }
        exit(0)
    }
}

/// "whole" and a request: the whole loop with the real Claude and no picture. Asks before doing anything, and is told no.
@MainActor func whole(_ all: String) async {
    let versions = all.split(separator: "|").map(String.init), request = versions[0]
    let agent = Agent(brain: Brain()), started = Date()
    agent.look = { .blind }
    agent.mode = .ask
    agent.listen = { _ in }
    agent.otherHearings = { _ in Array(versions.dropFirst()) }
    func note(_ text: String) { print(String(format: "%5.1f  ", Date().timeIntervalSince(started)) + text) }
    agent.hear(.listening)
    try? await Task.sleep(nanoseconds: 1_500_000_000)
    note("words settled"); agent.hear(.partial(request))
    try? await Task.sleep(nanoseconds: 900_000_000)
    note("stopped talking"); agent.hear(.heard(request))
    for _ in 0..<500 where agent.working && agent.question == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
    note("wants: \(agent.question?.title ?? "-")  says: \(agent.note?.text ?? "-")")
    agent.stop()
}

/// "dictation" and sentences, versions split by "|": what the real Claude would write down. Types nothing.
@MainActor func dictation(_ sentences: [String]) async {
    let agent = Agent(brain: Brain()), started = Date()
    var versions: [String] = []
    agent.listen = { _ in }; agent.mayAct = { true }; agent.frontApp = { 1 }; agent.look = { .blind }
    agent.otherHearings = { _ in Array(versions.dropFirst()) }
    agent.typeText = { print(String(format: "%5.1f  writes “%@”", Date().timeIntervalSince(started), $0.replacingOccurrences(of: "\n", with: "⏎"))) }
    agent.eraseText = { print("       takes back \($0) characters") }
    agent.beginWriting()
    for sentence in sentences {
        versions = sentence.split(separator: "|").map(String.init)
        print(String(format: "%5.1f  heard  %@", Date().timeIntervalSince(started), sentence)); agent.hear(.heard(versions[0]))
        try? await Task.sleep(nanoseconds: 3_500_000_000)
    }
    print("note:", agent.note?.text ?? "-"); agent.stop()
}

/// "tries", a request and the apps that don't open: what the real Claude does when a step fails. Nothing really happens.
@MainActor func tries(_ request: String, _ broken: String) async {
    let agent = Agent(brain: Brain()), started = Date()
    agent.listen = { _ in }; agent.mayAct = { true }; agent.look = { .blind }; agent.mode = .all
    if CommandLine.arguments.count > 5, let image = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[5]))) {
        let size = CGSize(width: image.pixelsWide, height: image.pixelsHigh), jpeg = image.representation(using: .jpeg, properties: [.compressionFactor: 0.75])!
        agent.look = { Shot(jpeg: jpeg, size: size, frame: CGRect(origin: .zero, size: size), app: "Safari", appPID: nil) }
    }
    func note(_ text: String) { print(String(format: "%5.1f  ", Date().timeIntervalSince(started)) + text) }
    agent.openApp = { app in if app.contains(broken) { note("open \(app): fails"); throw Trouble("There is no app called “\(app)”.") } else { note("open \(app): works") } }
    agent.rule = { action in
        if case .open = action { return .go }
        note("then: \(action.summary(target: nil))")
        return .refuse("The test ends here.")
    }
    agent.hear(.heard(request))
    for _ in 0..<400 where agent.working && agent.question == nil { try? await Task.sleep(nanoseconds: 50_000_000) }
    note("asked you: \(agent.question?.title ?? "nothing")  says: \(agent.note?.text ?? "-")"); agent.stop()
}

/// "real", a model, a picture and a request: asks the real Claude once and prints its answer. This uses your plan.
@MainActor func real(_ model: String, _ picture: String, _ request: String) async {
    let image = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: picture)))!
    let jpeg = image.representation(using: .jpeg, properties: [.compressionFactor: 0.75])!
    let brain = Brain()
    let started = Date()
    do {
        let raw = try await brain.ask("Request: \(request)\nPicture: \(image.pixelsWide)x\(image.pixelsHigh) pixels. App in front: \(CommandLine.arguments.count > 6 ? CommandLine.arguments[6] : "Mail").", jpeg: jpeg,
                                      setup: .init(model: model, effort: "low", systemPrompt: Agent.instructions(.all)))
        print(model, "|", request, "|", String(format: "%.1fs", Date().timeIntervalSince(started)), "|", (try? ReplyParser.parse(raw)).map { "\($0)" } ?? "UNREADABLE \(raw)")
    } catch { print(model, "|", request, "|", error) }
}

NSApplication.shared.setActivationPolicy(.accessory)
if CommandLine.arguments.count > 3, CommandLine.arguments[2] == "show" {
    MainActor.assumeIsolated { show(CommandLine.arguments[3]) }
} else if CommandLine.arguments.count > 3, CommandLine.arguments[2] == "tries", CommandLine.arguments.count > 4 {
    Task { @MainActor in await tries(CommandLine.arguments[3], CommandLine.arguments[4]); exit(0) }
} else if CommandLine.arguments.count > 3, CommandLine.arguments[2] == "dictation" {
    Task { @MainActor in await dictation(Array(CommandLine.arguments[3...])); exit(0) }
} else if CommandLine.arguments.count > 3, CommandLine.arguments[2] == "whole" {
    Task { @MainActor in await whole(CommandLine.arguments[3]); exit(0) }
} else if CommandLine.arguments.count > 5, CommandLine.arguments[2] == "real" {
    Task { @MainActor in await real(CommandLine.arguments[3], CommandLine.arguments[4], CommandLine.arguments[5]); exit(0) }
} else {
    Task { @MainActor in exit(await run()) }
}
NSApplication.shared.run()
