import AVFoundation
import CoreAudio

/// Something that delivers sound as 16 kHz mono.
protocol SoundSource: AnyObject {
    var id: String { get }
    func stop()
}

/// Whether another app is playing through the Mac's own speakers, where the microphone would hear it.
enum Speakers {
    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) -> T {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = value, size = UInt32(MemoryLayout<T>.size)
        _ = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return value
    }

    static var playing: Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let output = read(system, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), input = read(system, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0))
        func builtIn(_ device: AudioObjectID) -> Bool { read(device, kAudioDevicePropertyTransportType, UInt32(0)) == kAudioDeviceTransportTypeBuiltIn }
        // With headphones the microphone can't hear it anyway.
        guard #available(macOS 14.2, *), builtIn(output), builtIn(input) else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return false }
        return processes.contains { read($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) != 0 && read($0, kAudioProcessPropertyPID, pid_t(0)) != getpid() }
    }
}

/// The microphone with macOS's echo cancelling, as in video calls: it takes out what the Mac itself is playing.
/// Measured on this MacBook with speech from its speakers: 18 of 24 words heard without it, none with it.
final class QuietMicrophone: SoundSource {
    static let name = "quiet"
    let id = QuietMicrophone.name
    private let engine = AVAudioEngine()
    /// Starting takes up to a second, so it never happens on the main thread.
    private let queue = DispatchQueue(label: "kestrel.quiet", qos: .userInteractive)

    init(receive: @escaping (AVAudioPCMBuffer) -> Void, failed: @escaping () -> Void) {
        queue.async { [engine] in if !Self.start(engine, receive) { DispatchQueue.main.async(execute: failed) } }
    }

    private static func start(_ engine: AVAudioEngine, _ receive: @escaping (AVAudioPCMBuffer) -> Void) -> Bool {
        let node = engine.inputNode
        do {
            try node.setVoiceProcessingEnabled(true)
            // The video should stay as loud as it was.
            node.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        } catch { return false }
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let one = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let wanted = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: one, to: wanted) else { return false }
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            // The first channel is the cleaned one.
            guard let first = buffer.floatChannelData?[0], let mono = AVAudioPCMBuffer(pcmFormat: one, frameCapacity: buffer.frameLength),
                  let out = AVAudioPCMBuffer(pcmFormat: wanted, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * 16000 / format.sampleRate) + 32) else { return }
            mono.frameLength = buffer.frameLength
            memcpy(mono.floatChannelData![0], first, Int(buffer.frameLength) * MemoryLayout<Float>.size)
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : mono
            }
            if out.frameLength > 0 { receive(out) }
        }
        engine.prepare()
        do { try engine.start() } catch { node.removeTap(onBus: 0); return false }
        return true
    }

    func stop() {
        queue.async { [engine] in
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
    }
}

/// Sound from one chosen microphone, always as 16 kHz mono. The Mac's own microphone comes first: AirPods can
/// be connected and still send pure silence, and using them as a microphone makes music sound worse.
final class Microphone: NSObject, SoundSource, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kestrel.sound", qos: .userInteractive)
    private let receive: (AVAudioPCMBuffer) -> Void
    let id: String

    /// The microphones worth trying, best first. The last ones are made by apps, or are a phone that may be in a pocket.
    static func choices() -> [AVCaptureDevice] {
        let all = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        let standard = AVCaptureDevice.default(for: .audio)?.uniqueID
        func rank(_ device: AVCaptureDevice) -> Int {
            if device.uniqueID == "BuiltInMicrophoneDevice" { return 0 }
            return device.uniqueID == standard ? 1 : 2
        }
        return all.filter { rank($0) < 2 }.sorted { rank($0) < rank($1) }
    }

    init?(_ device: AVCaptureDevice, receive: @escaping (AVAudioPCMBuffer) -> Void) {
        self.receive = receive
        id = device.uniqueID
        super.init()
        let output = AVCaptureAudioDataOutput()
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input), session.canAddOutput(output) else { return nil }
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: true]
        output.setSampleBufferDelegate(self, queue: queue)
        session.addInput(input)
        session.addOutput(output)
        queue.async { [session] in session.startRunning() } // Takes a moment, so not on the main thread.
    }

    func stop() { queue.async { [session] in session.stopRunning() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let description = sample.formatDescription else { return }
        let count = AVAudioFrameCount(sample.numSamples)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description), frameCapacity: count) else { return }
        buffer.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { return }
        receive(buffer)
    }
}
