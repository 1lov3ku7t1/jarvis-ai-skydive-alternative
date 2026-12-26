import AVFoundation
import Speech

/// A second speech engine that hears the same sound. The two make different mistakes, so Claude can work out from both
/// what was really said: in 48 noisy test sentences that took the wrong words from 28% down to 12%.
protocol SecondHearing: AnyObject {
    /// Seconds of sound so far.
    var now: Double { get }
    /// Called on the main thread when the words change.
    var onChange: (() -> Void)? { get set }
    func text(since: Double) -> String
    /// How sure the engine is of those words, 0 to 1. nil while it doesn't say.
    func confidence(since: Double) -> Double?
    func receive(_ buffer: AVAudioPCMBuffer)
    /// Nobody speaks right now, so what was heard can be written down without waiting for more.
    func flush()
    func finish()
}

/// Apple's newer engines, on this Mac only. Russian has one of its own. It is used when its language is already here and never downloads anything.
@available(macOS 26, *)
final class SecondEar: SecondHearing, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let lock = NSLock()
    private struct Word { var end: Double, text: String, sure: Double? }
    private var converter: AVAudioConverter?
    private var seconds = 0.0
    private var settled: [Word] = []
    private var latest: [Word] = []
    private var reading: Task<Void, Never>?
    var onChange: (() -> Void)?

    private static let names = ["Claude", "Haiku", "Sonnet", "Opus", "YouTube"]
    private static let russianNames = ["Клод", "Клауд", "Хайку", "Соннет", "Опус", "ютуб", "вкладку"]

    static func make(_ language: String) async -> SecondEar? {
        let wanted = Locale(identifier: language)
        if language.hasPrefix("ru") {
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted), await here(locale, DictationTranscriber.installedLocales) else { return nil }
            let engine = DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults],
                                              attributeOptions: [.audioTimeRange, .transcriptionConfidence])
            return await start(engine, [WakeWord.name == "Jarvis" ? "Джарвис" : WakeWord.name] + russianNames) { ear in
                for try await result in engine.results { guard ear.take(result.text, result.range, result.isFinal) else { return } }
            }
        }
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted), await here(locale, SpeechTranscriber.installedLocales) else { return nil }
        let engine = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        return await start(engine, [WakeWord.name, "Hey \(WakeWord.name)"] + names) { ear in
            for try await result in engine.results { guard ear.take(result.text, result.range, result.isFinal) else { return } }
        }
    }

    private static func here(_ locale: Locale, _ installed: [Locale]) -> Bool { installed.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) } }

    private static func start(_ engine: any SpeechModule, _ names: [String], _ read: @escaping (SecondEar) async throws -> Void) async -> SecondEar? {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine]) else { return nil }
        // Ahead of background work such as a render, and the model stays loaded.
        let analyzer = SpeechAnalyzer(modules: [engine], options: .init(priority: .userInitiated, modelRetention: .processLifetime)), context = AnalysisContext()
        context.contextualStrings[.general] = names
        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(600))
        do {
            try await analyzer.setContext(context)
            try await analyzer.start(inputSequence: stream)
        } catch { return nil }
        let ear = SecondEar(analyzer, format, input)
        // The first engine goes on alone if this one fails.
        ear.reading = Task { [weak ear] in if let ear { try? await read(ear) } }
        return ear
    }

    private init(_ analyzer: SpeechAnalyzer, _ format: AVAudioFormat, _ input: AsyncStream<AnalyzerInput>.Continuation) {
        self.analyzer = analyzer
        self.format = format
        self.input = input
    }

    private func take(_ text: AttributedString, _ range: CMTimeRange, _ final: Bool) -> Bool {
        let words = text.runs.map { run in
            Word(end: run.audioTimeRange?.end.seconds ?? range.end.seconds, text: String(text[run.range].characters), sure: run.transcriptionConfidence)
        }
        lock.withLock {
            if final {
                settled = settled.filter { $0.end > seconds - 60 } + words
                latest = []
            } else { latest = words }
        }
        DispatchQueue.main.async { self.onChange?() }
        return !Task.isCancelled
    }

    var now: Double { lock.withLock { seconds } }

    /// Goes by where words end: the silence before a word counts as part of it, so its start can lie far back.
    func text(since: Double) -> String {
        lock.withLock { (settled + latest).filter { $0.end > since }.map(\.text).joined() }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func confidence(since: Double) -> Double? {
        let words = lock.withLock { (settled + latest).filter { $0.end > since && $0.sure != nil } }
        let letters = words.reduce(0) { $0 + $1.text.count }
        return letters == 0 ? nil : words.reduce(0) { $0 + $1.sure! * Double($1.text.count) } / Double(letters)
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        if converter == nil || converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        guard out.frameLength > 0 else { return }
        lock.withLock { seconds += Double(out.frameLength) / format.sampleRate }
        input.yield(AnalyzerInput(buffer: out))
    }

    func flush() {
        let heard = CMTime(seconds: now, preferredTimescale: 48000)
        Task { [analyzer] in try? await analyzer.finalize(through: heard) }
    }

    func finish() {
        onChange = nil
        input.finish()
        reading?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
