import AVFoundation

// Plays recordings into Jarvis's ears, at normal speed and without a sound, and writes down what it heard.
// Arguments: result file, "name" or "click", loudness, seconds of silence first, recording.
let arguments = CommandLine.arguments
let started = Date()
var lines: [String] = []
/// When the last word of the recording was over, known once it was played that far.
var spoken: Date?
func note(_ line: String) {
    lines.append(String(format: "%6.2f  ", Date().timeIntervalSince(started)) + (spoken.map { String(format: "%+.2f after the last word  ", Date().timeIntervalSince($0)) } ?? "") + line)
    try? lines.joined(separator: "\n").write(toFile: arguments[1], atomically: true, encoding: .utf8)
}
if arguments[2] == "live" {
    // The real microphone. Writes down numbers, never words.
    let ears = Ears()
    var words = 0
    ears.onResult = { words = max(words, $0.split(separator: " ").count) }
    ears.onEvent = { if case .trouble(let why) = $0 { note("trouble \(why)") } }
    ears.set(handsFree: true, language: "en-US")
    var second = 0
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
        second += 1
        note(String(format: "%@ loudness %.2f, words %d", ears.microphone ?? "no microphone", ears.level, words))
        if second == 8 { ears.set(handsFree: false, language: "en-US"); exit(0) }
    }
    RunLoop.main.run()
}
let gain = Float(arguments[3])!, silence = Double(arguments[4])!
let file = try! AVAudioFile(forReading: URL(fileURLWithPath: arguments[5]))
let sound = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
try! file.read(into: sound)

let samples = sound.floatChannelData![0], lastLoud = (0..<Int(sound.frameLength)).last { abs(samples[$0]) > 0.02 } ?? 0

let ears = Ears()
var fed = false
ears.recording = { receive in
    if fed { return }
    fed = true
    Thread.detachNewThread {
        let rate = file.processingFormat.sampleRate, size = 1024, quiet = Int(silence * rate), total = Int(sound.frameLength)
        var at = 0, next = Date()
        while true {
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(size))!
            buffer.frameLength = AVAudioFrameCount(size)
            for i in 0..<size {
                let place = at + i - quiet
                buffer.floatChannelData![0][i] = (place >= 0 && place < total ? sound.floatChannelData![0][place] * gain : 0) + Float.random(in: -0.0005...0.0005)
            }
            receive(buffer)
            if at <= lastLoud + quiet, at + size > lastLoud + quiet { DispatchQueue.main.async { spoken = Date() } }
            at += size
            next += Double(size) / rate
            Thread.sleep(until: next)
        }
    }
}
ears.onEvent = { event in
    note("\(event)")
    if case .partial = event { note("   also: \(ears.otherHearings)") } else if case .heard = event { note("   also: \(ears.lastHearings)") }
    if case .heard = event, arguments[2] != "many", arguments[2] != "dictate" { exit(0) }
    if case .heard = event, arguments[2] == "many" { ears.listen(.follow) } // As the app does after each sentence.
}
ears.onResult = { note("    " + $0) }
note("start \(arguments[2...].joined(separator: " "))")
if arguments[2] == "name" || arguments[2] == "many" { ears.set(handsFree: true, language: "en-US") } else { ears.listen(arguments[2] == "dictate" ? .dictate : arguments[2] == "reply" ? .reply : .request) }
DispatchQueue.main.asyncAfter(deadline: .now() + silence + Double(sound.frameLength) / file.processingFormat.sampleRate + 12) { note("end"); exit(0) }
RunLoop.main.run()
