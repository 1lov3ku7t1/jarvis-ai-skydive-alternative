import AVFoundation
import Speech

/// Turns speech into text on this Mac only. If a language can't be done on the Mac, it says so
/// instead of sending the audio anywhere. Hands-free, it drops everything said before Jarvis's name.
final class Ears {
    enum Event: Equatable {
        case listening
        /// What was said so far, whenever the words settle for a moment. More may follow.
        case partial(String)
        case heard(String)
        case nothing
        case trouble(String)
    }

    /// What the microphone was opened for: a request, learning the name, the answer to a question, or whatever comes next in a conversation.
    enum Purpose { case request, name, reply, follow, dictate }

    /// Always called on the main thread.
    var onEvent: ((Event) -> Void)?
    /// How loud the microphone is, 0 to 1. Safe to read from anywhere.
    var level: Float { tap.level }
    /// Which microphone is on, if any.
    var microphone: String? { engine?.id }
    /// The request as heard up to now.
    var soFar: String { phase == .request ? best : "" }
    /// What else the same words may have been: the second engine's version, then the first one's other guesses.
    var otherHearings: [String] {
        let other = withoutName(second.map { Self.newWords($0.text(since: since), after: secondBefore, reported: reported) } ?? secondText), inRussian = withoutName(russianText)
        var seen: Set<String> = [best]
        return ([other, inRussian, words] + guesses.map(withoutName)).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private var best: String {
        if speaksRussian { return withoutName(russianText) }
        return words.isEmpty ? withoutName(secondText) : Self.ahead(words, withoutName(secondText))
    }

    /// Another engine heard the name, this one wrote something else for it: "Hey Margo open YouTube". The request starts where the other's does.
    static func withoutMisheardName(_ text: String, _ request: String?) -> String {
        func plain(_ word: Substring) -> String { word.lowercased().filter(\.isLetter) }
        let words = text.split(separator: " ")
        guard let start = request?.split(separator: " ").first.map(plain), let place = words.prefix(4).firstIndex(where: { plain($0) == start }) else { return text }
        return words[place...].joined(separator: " ")
    }

    /// The engines take turns being late with the last words. When one only has more of the same, it counts.
    static func ahead(_ first: String, _ second: String) -> String {
        func plain(_ text: String) -> [String] { text.lowercased().split(separator: " ").map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty } }
        let one = plain(first), two = plain(second)
        return two.count > one.count && two.count <= one.count + 3 && Array(two.prefix(one.count)) == one ? second : first
    }

    /// Both languages are heard all the time. On the wrong one an engine is unsure or stays silent: in tests the Russian
    /// one was 56 to 100% sure of Russian and 6 to 39% of English.
    private var speaksRussian: Bool { russianness > 0.5 }

    /// 0 for English, 1 for Russian, in between while the engines haven't made up their minds.
    private var russianness: Double {
        let letters = russianText.filter(\.isLetter)
        guard !letters.isEmpty else { return 0 }
        let share = Double(letters.filter { ("а"..."я").contains($0.lowercased()) || $0.lowercased() == "ё" }.count) / Double(letters.count)
        guard share > 0.5 else { return 0 }
        let other = second?.confidence(since: since)
        if let sure = russian?.confidence(since: russianSince) { return sure > (other ?? 0.4) ? 1 : 0 }
        if let other, other > 0.7 { return 0 }
        return share > 0.85 && russianText.split(separator: " ").count > 1 ? 0.8 : 0.4
    }

    private enum Phase { case off, waitingForName, request }
    private let tap = Tap()
    private var engine: SoundSource?
    /// Another app has been playing sound, and when it was last heard.
    private var lastPlaying = Date.distantPast
    private var quietWorks = true
    private var engineSince = Date()
    /// A video or music is on, so some of its words may slip in.
    var besideSound: Bool { Date().timeIntervalSince(lastPlaying) < 4 }
    /// Microphones that sent nothing but zeros.
    private var silent: Set<String> = []
    private var watch: Timer?
    private var awake: NSObjectProtocol?
    private var second: SecondHearing?
    private var russian: SecondHearing?
    private var russianSince = 0.0
    private var russianText = ""
    private var russianBefore = ""
    private var secondBefore = ""
    private var waits = 0
    /// The last words passed on, to recognise them if they come again.
    private var reported: [String] = []
    /// Where in the second engine's sound this stretch of speech began.
    private var since = 0.0
    private var secondText = ""
    private var guesses: [String] = []
    /// The other versions of the request that just ended.
    private(set) var lastHearings: [String] = []
    private var warned = false
    private static let noSound = "I get no sound from any microphone. Check System Settings, Sound, Input."
    private var early: Timer?
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var phase = Phase.off
    private var afterName = false
    private var transcript = Transcript()
    private var words = ""
    private var timer: Timer?
    private var piece = 0
    private var failures = 0
    private var began = Date()
    private var purpose = Purpose.request
    private var naming: Bool { purpose == .name }
    /// Until when a request started by a click may stay without words. The engine can need 8 seconds for its first ones.
    private var patience: Date?
    /// What macOS writes when this person says the name.
    var learned: [String] = []
    private var handsFree = false
    private var language = "en-US"
    private var observers: [NSObjectProtocol] = []
    /// Sound from a file in place of the microphone, for the checks.
    var recording: ((@escaping (AVAudioPCMBuffer) -> Void) -> Void)?
    /// Every raw result, for the checks. Never saved.
    var onResult: ((String) -> Void)?

    static let languages: [(id: String, name: String)] = [
        ("en-US", "English"), ("ru-RU", "Русский"), ("es-ES", "Español"), ("de-DE", "Deutsch"),
        ("fr-FR", "Français"), ("tr-TR", "Türkçe"), ("zh-CN", "中文"),
    ]
    /// Work starts long before this, so waiting a little for more words costs nothing.
    private static let quiet = 1.8
    private var pause: Double { purpose == .dictate ? 1.1 : Self.quiet }
    /// How long the words must stay the same before work starts on them: briefly once the voice is silent, longer while it isn't.
    private static let settled = 0.15, silence = 0.3, talking = 0.9, noisy = 0.4
    private static let firstWords = 15.0
    private static let nextWords = 25.0
    private static let writingWords = 90.0

    /// Names it should expect, which makes "open Obsidian" come out right.
    private static let expected: [String] = {
        let apps = ["/Applications", "/System/Applications"].flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        return ["Haiku", "Sonnet", "Opus", "Fable"] + apps.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }.prefix(90)
    }()

    // MARK: Control

    func set(handsFree: Bool, language: String) {
        let changed = language != self.language
        self.handsFree = handsFree
        self.language = language
        if changed { shutDown() }
        if handsFree { if phase == .off { open(.waitingForName) } } else if phase == .waitingForName { shutDown() }
    }

    /// The engines are told which name to expect, so a new one means starting them again.
    func nameChanged() {
        guard phase != .off else { return }
        shutDown()
        if handsFree { open(.waitingForName) }
    }

    /// Starts a request without the name being said.
    func listen(_ purpose: Purpose = .request) {
        self.purpose = purpose
        patience = nil
        open(.request)
    }

    /// Ends the request now and hands over what was heard.
    func finish() { if phase == .request { endRequest() } }

    func cancel() {
        guard phase == .request else { return }
        words = ""
        patience = nil
        handsFree ? startPiece(.waitingForName) : shutDown()
    }

    // MARK: Microphone

    private func open(_ wanted: Phase) {
        phase = wanted
        SFSpeechRecognizer.requestAuthorization { speech in
            AVCaptureDevice.requestAccess(for: .audio) { microphone in
                DispatchQueue.main.async {
                    guard self.phase == wanted else { return }
                    guard speech == .authorized, microphone else {
                        return self.fail("Allow Microphone and Speech Recognition for Jarvis in System Settings, Privacy & Security.")
                    }
                    guard self.startEngine() else { return }
                    if wanted == .request { self.patience = Date().addingTimeInterval(self.purpose == .dictate ? Self.writingWords : self.purpose == .follow ? (self.besideSound ? 10 : Self.nextWords) : Self.firstWords); self.tap.forgetPeak() }
                    self.startPiece(wanted)
                }
            }
        }
    }

    private func startEngine() -> Bool {
        if engine != nil { return true }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.supportsOnDeviceRecognition else {
            fail("This language can't be recognized on this Mac without sending audio to Apple. Add it in System Settings, Keyboard, Dictation.")
            return false
        }
        self.recognizer = recognizer
        startSecond()
        // Without this macOS may slow Jarvis down, because it has no window in front.
        if awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Listening") }
        if let recording { recording(tap.receive); return true }
        if Speakers.playing { lastPlaying = Date() }
        let choices = Microphone.choices()
        engineSince = Date()
        if besideSound, quietWorks {
            engine = QuietMicrophone(receive: tap.receive) { [weak self] in
                guard let self, self.engine?.id == QuietMicrophone.name else { return }
                self.quietWorks = false
                self.changeMicrophone()
            }
        }
        if engine == nil {
        guard let device = choices.first(where: { !silent.contains($0.uniqueID) }) ?? choices.first,
              let microphone = Microphone(device, receive: tap.receive) else { fail("No microphone found."); return false }
        engine = microphone
        }
        // Plugging in or losing a microphone means choosing again.
        for name in [AVCaptureDevice.wasConnectedNotification, .AVCaptureDeviceWasDisconnected, .AVCaptureSessionRuntimeError] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.engine != nil, self.engine?.id != QuietMicrophone.name, Microphone.choices().first?.uniqueID != self.engine?.id || name == .AVCaptureSessionRuntimeError else { return }
                self.silent = []
                self.changeMicrophone()
            })
        }
        watch = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkSound() }
        return true
    }

    private func startSecond() {
        guard #available(macOS 26, *), second == nil else { return }
        let language = language
        Task { @MainActor in
            guard let ear = await SecondEar.make(language) else { return }
            if let more = await SecondEar.make("ru-RU"), language.hasPrefix("en") {
                if self.phase == .off || self.russian != nil { more.finish() } else {
                    more.onChange = { [weak self] in self?.russianChanged() }
                    self.russianSince = 0
                    self.russian = more
                    self.tap.also(self.second, more)
                }
            }
            guard self.engine != nil || self.recording != nil, self.second == nil, self.phase != .off, self.language == language else { return ear.finish() }
            ear.onChange = { [weak self] in self?.secondChanged() }
            self.since = 0
            self.second = ear
            self.tap.also(ear, self.russian)
        }
    }

    /// The second engine can catch the name or words that the first one missed.
    private func secondChanged() {
        guard let second, phase != .off, saidSomething else { return }
        let text = Self.newWords(second.text(since: since), after: secondBefore, reported: reported)
        guard !text.isEmpty, text != secondText else { return }
        let before = best
        secondText = text
        if phase == .waitingForName {
            guard WakeWord.request(in: text, learned: learned) != nil else { return }
            wake()
        }
        if words.isEmpty || best != before { settle() }
    }

    private func russianChanged() {
        guard let russian, phase != .off, saidSomething else { return }
        let text = Self.newWords(russian.text(since: russianSince), after: russianBefore, reported: reported)
        guard !text.isEmpty, text != russianText else { return }
        russianText = text
        if phase == .waitingForName {
            guard WakeWord.request(in: text, learned: learned) != nil else { return }
            wake()
        }
        if speaksRussian || words.isEmpty { settle() }
    }

    /// The newer engines may repeat what was already passed on, so everything up to the end of that is taken off.
    static func newWords(_ text: String, after before: String, reported: [String]) -> String {
        let all = text.split(separator: " "), old = before.split(separator: " ")
        func plain(_ word: Substring) -> String { word.lowercased().filter(\.isLetter) }
        let words = all.map(plain)
        for tail in [Array(reported.suffix(3)), Array(old.suffix(3).map(plain))] where !tail.isEmpty && words.count > tail.count {
            // The last place it stands, unless nothing is left then: the same command may be given twice.
            let places = (0...(words.count - tail.count)).filter { Array(words[$0..<$0 + tail.count]) == tail }
            if let place = places.last(where: { $0 + tail.count < words.count }) { return all.dropFirst(place + tail.count).joined(separator: " ") }
        }
        if !old.isEmpty, all.count > old.count, Double(zip(words, old).filter { $0 == plain($1) }.count) >= Double(old.count) * 0.6 { return all.dropFirst(old.count).joined(separator: " ") }
        if !old.isEmpty {
            for count in stride(from: min(words.count, old.count, 2), to: 0, by: -1) where Array(words.prefix(count)) == old.suffix(count).map(plain) && words.count > count {
                return all.dropFirst(count).joined(separator: " ")
            }
        }
        return text
    }

    /// On a busy Mac an engine can be seconds late. Words that come although nothing was said since are old ones,
    /// unless they follow the name, which may have come late itself.
    private var saidSomething: Bool { afterName || tap.lastLoud > began.addingTimeInterval(phase == .waitingForName ? -1.5 : -0.3) || began.timeIntervalSinceNow > -0.1 }

    private func wake() {
        phase = .request
        purpose = .request
        afterName = true
        onEvent?(.listening)
    }

    /// A working microphone always has a little noise. Nothing but zeros means it is muted or not really there.
    private func checkSound() {
        if Speakers.playing { lastPlaying = Date() }
        // Changes only between sentences: the switch takes a moment, and no word should fall into it.
        if quietWorks, let id = engine?.id, besideSound != (id == QuietMicrophone.name), phase == .waitingForName || best.isEmpty { return changeMicrophone() }
        // Nothing arrives at all, for example after the sound output was changed.
        if engine != nil, Date().timeIntervalSince(max(engineSince, tap.lastSound)) > 3 { return changeMicrophone() }
        guard let engine, tap.dead > 1.2 else { return }
        if engine.id == QuietMicrophone.name { quietWorks = false; return changeMicrophone() }
        silent.insert(engine.id)
        if Microphone.choices().contains(where: { !silent.contains($0.uniqueID) }) { return changeMicrophone() }
        guard phase == .waitingForName, !warned else { return }
        warned = true
        onEvent?(.trouble(Self.noSound))
    }

    /// The current request goes on, now with sound from another microphone.
    private func changeMicrophone() {
        stopMicrophone()
        _ = startEngine()
    }

    private func stopMicrophone() {
        watch?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine?.stop()
        engine = nil
        tap.forgetSilence()
    }

    private func stopEngine() {
        piece += 1
        timer?.invalidate()
        early?.invalidate()
        task?.cancel()
        task = nil
        tap.send(to: nil)
        tap.also(nil, nil)
        russian?.finish()
        russian = nil
        russianText = ""
        second?.finish()
        second = nil
        secondText = ""
        stopMicrophone()
    }

    private func shutDown() {
        phase = .off
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        words = ""
        stopEngine()
    }

    private func fail(_ message: String) {
        shutDown()
        onEvent?(.trouble(message))
    }

    // MARK: Recognition, one stretch of speech at a time

    /// `again` goes on with the same stretch of speech, so sound the engine dropped is given to it once more.
    private func startPiece(_ phase: Phase, again: Bool = false) {
        task?.cancel()
        timer?.invalidate()
        early?.invalidate()
        // The second engine can be a moment behind, so while waiting for the name it may look back a little further.
        let back = self.phase == .waitingForName && phase == .waitingForName ? 1.5 : again ? 2.5 : 0.9
        if let second, !again { secondBefore = second.text(since: since) }
        since = (second?.now ?? 0) - back
        if let russian, !again { russianBefore = russian.text(since: russianSince) }
        russianSince = (russian?.now ?? 0) - back
        russianText = ""
        secondText = ""
        guesses = []
        waits = 0
        if phase == .waitingForName { purpose = .request }
        self.phase = phase
        piece += 1
        let mine = piece
        afterName = false
        words = ""
        began = Date()
        transcript = Transcript()
        startFirst(phase, mine, replay: again ? 2.5 : 0.3)
        if phase == .request {
            if !again { onEvent?(.listening) }
            wait(patience.map { max(0.1, $0.timeIntervalSinceNow) } ?? 6)
        } else {
            wait(50) // A fresh start now and then keeps recognition light.
        }
    }

    private func startFirst(_ phase: Phase, _ mine: Int, replay: Double) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = purpose == .dictate && phase == .request
        // Few words weigh more: while waiting for the name, nothing else matters.
        request.contextualStrings = phase == .waitingForName || naming ? [WakeWord.name, "Hey \(WakeWord.name)"] : [WakeWord.name] + Self.expected
        tap.send(to: request, replay: replay)
        task = recognizer?.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let others = result?.transcriptions.dropFirst().map(\.formattedString) ?? []
            let paused = result?.speechRecognitionMetadata != nil
            let ended = error != nil || result?.isFinal == true
            DispatchQueue.main.async {
                self.onResult?("\(self.piece == mine ? "" : "late ")“\(text)”\(paused ? " paused" : "")\(ended ? " ended \(error?.localizedDescription ?? "")" : "")")
                guard self.piece == mine else { return }
                if !text.isEmpty { self.failures = 0; self.hear(text, others, paused) }
                if ended, self.piece == mine { self.pieceEnded(failed: error != nil && text.isEmpty) }
            }
        }
    }

    private func hear(_ text: String, _ others: [String], _ paused: Bool) {
        let before = transcript.text
        transcript.add(text, pieceFinished: paused)
        if !others.isEmpty { guesses = Array(others.prefix(3)) }
        guard transcript.text != before || phase == .waitingForName && !others.isEmpty else { return }
        if phase == .waitingForName {
            // The engine's second guesses often hold the name when its first one doesn't.
            guard let request = ([transcript.text] + others).lazy.compactMap({ WakeWord.request(in: $0, learned: self.learned) }).first else { return wait(Self.quiet) }
            words = request
            wake()
        } else {
            // The engine rewrites itself as it goes and may drop the name again. What is left is then the request.
            words = afterName ? WakeWord.request(in: transcript.text, learned: learned) ?? Self.withoutMisheardName(transcript.text, [secondText, russianText].lazy.compactMap { WakeWord.request(in: $0, learned: self.learned) }.first) : naming ? transcript.text : withoutName(transcript.text)
        }
        settle()
    }

    private func settle() {
        wait(best.isEmpty ? purpose == .dictate ? Self.writingWords : 6 : pause)
        early?.invalidate()
        guard !best.isEmpty, !naming || afterName else { return }
        let since = Date()
        early = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self, self.phase == .request else { return timer.invalidate() }
            // The engine writes words down a moment after they are said, so the microphone knows first whether someone has stopped talking.
            let same = Date().timeIntervalSince(since), quiet = Date().timeIntervalSince(self.tap.lastLoud)
            guard same >= (self.besideSound ? Self.noisy : Self.talking) || same >= Self.settled && quiet >= Self.silence && !self.besideSound else { return }
            timer.invalidate()
            if self.russianness == 0.4 { return } // The end of the sentence will tell.
            if self.russian != nil, self.russianText.isEmpty, (self.second?.confidence(since: self.since) ?? 1) < 0.5 { return }
            // Someone who talks on without a real pause still sees their words appear.
            if self.purpose == .dictate, Date().timeIntervalSince(self.began) > 12 { return self.endRequest() }
            self.onEvent?(.partial(self.best.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    /// People may still say the name when they don't need to. Only at the start, so "who plays Jarvis in the film" stays whole.
    private func withoutName(_ text: String) -> String {
        if purpose == .dictate { return text }
        guard let rest = WakeWord.request(in: text, learned: learned) else { return text }
        return text.split(separator: " ").count - rest.split(separator: " ").count <= 1 + WakeWord.name.split(separator: " ").count ? rest : text
    }

    private func wait(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.pieceEnded(failed: false) }
    }

    private func pieceEnded(failed: Bool) {
        // The engine also stops when nobody has spoken for a while. That is no failure; only stopping at once is.
        failures = failed && Date().timeIntervalSince(began) < 2 ? failures + 1 : 0
        if phase == .request {
            // The first engine gave up, but the others have words. The pause at the end decides, not this.
            if failed, !best.isEmpty, second != nil { return task = nil }
            // English sounds wrong and Russian hasn't answered yet: on a busy Mac it is a second or two behind.
            if !failed, waits < 3, russian != nil, russianText.isEmpty, tap.lastLoud > began, (second?.confidence(since: since) ?? 0) < 0.55 {
                waits += 1
                return wait(0.8)
            }
            guard failed, best.isEmpty, failures < 5, let patience, patience.timeIntervalSinceNow > 0.5 else { return endRequest() }
            return startPiece(.request, again: true)
        }
        guard phase == .waitingForName else { return }
        if failures > 20 { return fail("Speech recognition keeps stopping. Turn listening for “\(WakeWord.name)” off and on again.") }
        guard failures > 0 else { return startPiece(.waitingForName, again: failed) }
        piece += 1
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self, self.phase == .waitingForName, self.engine != nil else { return }
            self.startPiece(.waitingForName, again: true)
        }
    }

    private func endRequest() {
        let heard = best.trimmingCharacters(in: .whitespacesAndNewlines)
        lastHearings = otherHearings
        if !heard.isEmpty { reported = Array((reported + heard.split(separator: " ").map { $0.lowercased().filter(\.isLetter) }).suffix(40)) }
        if purpose == .dictate, !heard.isEmpty {
            // Goes straight on listening, so no word is lost between two sentences.
            patience = Date().addingTimeInterval(Self.writingWords)
            startPiece(.request)
            return onEvent?(.heard(heard)) ?? ()
        }
        let clicked = patience != nil && (purpose == .request || purpose == .name), silent = tap.dead > 1
        patience = nil
        handsFree ? startPiece(.waitingForName) : shutDown()
        if !heard.isEmpty { return onEvent?(.heard(heard)) ?? () }
        // Someone who clicked is waiting for something to happen, so never give up without a word.
        guard clicked else { return onEvent?(.nothing) ?? () }
        onEvent?(.trouble(silent ? Self.noSound
                                 : "I heard sound but no words. Click the wing and say it again."))
    }
}

/// Passes sound from the audio thread to the current request, and measures it.
private final class Tap: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var loudness: Float = 0
    private var loudest: Float = 0
    private var zeros = 0.0
    private var others: [SecondHearing] = []
    /// The engines rest while it is quiet. `floor` is how loud quiet is here, in dB.
    private var floor: Float = -60
    private var smooth: Float = -60
    private var open = 0.0
    private var arrived = Date.distantPast
    /// Something was said since the engines were last told about a silence.
    private var unflushed = false
    var lastSound: Date { lock.withLock { arrived } }
    private var lastLoudness = Date.distantPast
    /// When something was last louder than the room.
    var lastLoud: Date { lock.withLock { lastLoudness } }
    private var held: [(buffer: AVAudioPCMBuffer, given: Bool)] = []
    /// The last moments of sound, for a new request to start with. Kept in memory only.
    private var recent: [AVAudioPCMBuffer] = []

    var level: Float { lock.withLock { loudness } }
    var peak: Float { lock.withLock { loudest } }
    func forgetPeak() { lock.withLock { loudest = 0 } }
    /// For how many seconds in a row the sound has been nothing but zeros.
    var dead: Double { lock.withLock { zeros } }
    func also(_ ears: SecondHearing?...) { lock.withLock { others = ears.compactMap { $0 } } }
    func forgetSilence() { lock.withLock { zeros = 0 } }

    func send(to new: SFSpeechAudioBufferRecognitionRequest?, replay: Double = 0) {
        let old = lock.withLock { () -> SFSpeechAudioBufferRecognitionRequest? in
            defer { request = new; if new == nil { loudness = 0; recent = [] } }
            if let new {
                var length = 0.0, first = recent.count
                while first > 0, length < replay { first -= 1; length += Double(recent[first].frameLength) / recent[first].format.sampleRate }
                recent[first...].forEach(new.append)
                let replayed = recent[first...].map(ObjectIdentifier.init)
                for i in held.indices where replayed.contains(ObjectIdentifier(held[i].buffer)) { held[i].given = true }
            }
            return request
        }
        old?.endAudio()
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        var sum: Float = 0
        let count = Int(buffer.frameLength)
        if let samples = buffer.floatChannelData?[0], count > 0 {
            for i in 0..<count { sum += samples[i] * samples[i] }
            sum = (sum / Float(count)).squareRoot()
        }
        let loud = min(1, max(0, (20 * log10(max(sum, 0.00001)) + 50) / 40))
        let db = 20 * log10(max(sum, 0.00001)), length = Double(count) / buffer.format.sampleRate
        let (current, ears, give) = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, [SecondHearing], [(buffer: AVAudioPCMBuffer, given: Bool)]) in
            loudness += (loud - loudness) * (loud > loudness ? 0.6 : 0.2)
            loudest = max(loudest, loudness)
            zeros = sum == 0 ? zeros + Double(count) / buffer.format.sampleRate : 0
            recent.append(buffer)
            var stored = recent.reduce(0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
            while stored > 3 { stored -= Double(recent.removeFirst().frameLength) / buffer.format.sampleRate }
            arrived = Date()
            smooth += (db - smooth) * Float(min(1, length / 0.03))
            floor = min(smooth, floor + Float(length) * 1.5)
            if smooth > max(-62, floor + 6) {
                open = 1.4
                lastLoudness = Date()
                unflushed = true
            } else { open -= length }
            held.append((buffer, false))
            guard open > 0 else {
                // Half a second is kept, so the start of the next word isn't lost.
                var kept = held.reduce(0) { $0 + Double($1.buffer.frameLength) / $1.buffer.format.sampleRate }
                while kept > 0.5 { kept -= Double(held.removeFirst().buffer.frameLength) / buffer.format.sampleRate }
                return (nil, [], [])
            }
            defer { held = [] }
            return (request, others, held)
        }
        let silent = lock.withLock { () -> Bool in
            guard unflushed, Date().timeIntervalSince(lastLoudness) > 0.22 else { return false }
            unflushed = false
            return true
        }
        for piece in give {
            if !piece.given { current?.append(piece.buffer) }
            ears.forEach { $0.receive(piece.buffer) }
        }
        if silent { ears.forEach { $0.flush() } }
    }
}
