import Accelerate
import AVFoundation
import CoreAudio
import JarvisCore
import os
import ScreenCaptureKit
import Synchronization

/// Where the sound comes from: the microphone, what the Mac plays, such as the others in a call, or a recording played at normal speed
/// for trying things out.
public enum SoundSource: Sendable { case microphone, speakers, file(URL) }

/// Delivers sound in steps of about 10 ms. The usual way to read a microphone, a tap, only delivers every 100 ms.
final class Microphone {
    static let rate = 48_000.0
    private static let buffered = 300  // steps, about three seconds

    /// One channel of sound at the rate it is delivered in.
    private(set) var format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    private let engine = AVAudioEngine()
    private let continuation: AsyncStream<[Float]>.Continuation
    let sound: AsyncStream<[Float]>
    private var player: Task<Void, any Error>?
    private var speakers: (stream: SCStream, tap: SpeakerTap)?
    private var watcher: (any NSObjectProtocol)?
    /// The microphone and the speakers it was made for.
    private let devices = currentDevices

    /// One that is ready but switched off. Getting ready takes half a second, which would swallow the first words.
    private static let prepared = Mutex<Microphone?>(nil)

    static func prepare() throws { try prepared.withLock { $0 = try $0 ?? Microphone(.microphone) } }

    /// Switches the sound on: at once with a prepared microphone, unless another one was plugged in or chosen since.
    static func open(_ source: SoundSource) async throws -> sending Microphone {
        if case .microphone = source, let ready = prepared.withLock({ $0.take() }), ready.devices == currentDevices, (try? ready.start()) != nil { return ready }
        let microphone = try Microphone(source)
        if case .speakers = source { try await microphone.listenToSpeakers() } else { try microphone.start() }
        return microphone
    }

    private init(_ source: SoundSource) throws {
        (sound, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(Self.buffered))
        switch source {
        case .microphone: try connect()
        case .speakers: break  // started in `open`, which can wait
        case .file(let url): try play(url)
        }
    }

    deinit { stop() }

    func stop() {
        watcher.map(NotificationCenter.default.removeObserver)
        player?.cancel()
        speakers?.stream.stopCapture { _ in }
        engine.stop()
        continuation.finish()
    }

    private func start() throws {
        guard player == nil else { return }
        // Connecting headphones stops the engine. The sound then ends, and `Ears` starts again with the new microphone.
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [continuation, weak engine] _ in
            if engine?.isRunning == false { continuation.finish() }
        }
        try engine.start()
    }

    private func connect() throws {
        // Takes what the Mac itself is playing out of the sound, so that a video does not give commands. Not every microphone supports it.
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
            engine.inputNode.isVoiceProcessingAGCEnabled = false  // a steady level makes pauses easier to find
        } catch {
            try engine.inputNode.setVoiceProcessingEnabled(false)
        }
        // With voice processing the Mac's own microphones come as five channels or more, but the result can be had as one, at any rate.
        // Without it, the sound only comes as it is recorded.
        let recorded = engine.inputNode.outputFormat(forBus: 0), isProcessed = engine.inputNode.isVoiceProcessingEnabled
        guard recorded.channelCount > 0, recorded.sampleRate > 0,
              let single = AVAudioFormat(standardFormatWithSampleRate: isProcessed ? Self.rate : recorded.sampleRate, channels: 1) else {
            throw HandsError("No microphone was found.")
        }
        format = single
        // ponytail: copies and hands over on the audio thread, which strict real-time code would avoid. A late step only costs 10 ms of sound.
        let sink = AVAudioSinkNode { [continuation] _, frames, buffers in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffers))
            guard let samples = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            continuation.yield(Array(UnsafeBufferPointer(start: samples, count: Int(frames))))
            return noErr
        }
        engine.attach(sink)
        engine.connect(engine.inputNode, to: sink, format: isProcessed ? single : recorded)
        engine.prepare()
    }

    /// What the Mac plays, without Jarvis's own sound. It comes with the screen, so it needs the permission Jarvis has for seeing it.
    private func listenToSpeakers() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw HandsError("No display was found.") }
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = Int(Self.rate)
        configuration.channelCount = 1
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)  // the picture is not used: a tiny one each second
        let tap = SpeakerTap(continuation)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: tap)
        try stream.addStreamOutput(tap, type: .audio, sampleHandlerQueue: nil)
        try stream.addStreamOutput(tap, type: .screen, sampleHandlerQueue: nil)  // without it every picture is logged as lost
        try await stream.startCapture()
        speakers = (stream, tap)
    }

    private static var currentDevices: [AudioObjectID] {
        [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice].map(AudioObjectID.standard)
    }

    private func play(_ url: URL) throws {
        let step = 480
        let file = try AVAudioFile(forReading: url)
        guard let original = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw HandsError("The recording cannot be read.") }
        try file.read(into: original)
        let frames = Int(Double(original.frameLength) * Self.rate / file.processingFormat.sampleRate)
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames + step)) else { throw HandsError("The recording is too long.") }
        nonisolated(unsafe) var rest: AVAudioPCMBuffer? = original
        var failure: NSError?
        converter.convert(to: converted, error: &failure) { _, status in
            defer { rest = nil }
            status.pointee = rest == nil ? .endOfStream : .haveData
            return rest
        }
        if let failure { throw failure }
        guard let data = converted.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: data, count: Int(converted.frameLength)))
        player = Task.detached { [continuation] in
            let started = ContinuousClock.now
            Logger(subsystem: "Jarvis", category: "speed").notice("The recording starts")
            let silence = [Float](repeating: 0, count: step)
            var index = 0
            while !Task.isCancelled {
                let start = index * step
                continuation.yield(start + step <= samples.count ? Array(samples[start..<start + step]) : silence)
                index += 1
                try await Task.sleep(until: started + .milliseconds(10) * index)
            }
        }
    }

    /// Loudness in dB below the loudest possible sound.
    static func level(_ samples: [Float]) -> Double {
        let silence: Float = 1e-6
        return 20 * log10(Double(max(vDSP.rootMeanSquare(samples), silence)))
    }
}

/// Hands on the sound of the speakers as it comes. When the stream stops, for example because the permission was taken back, the sound
/// ends and `Ears` starts again.
private final class SpeakerTap: NSObject, SCStreamOutput, SCStreamDelegate {
    private let continuation: AsyncStream<[Float]>.Continuation

    init(_ continuation: AsyncStream<[Float]>.Continuation) { self.continuation = continuation }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        try? buffer.withAudioBufferList { list, _ in
            guard let first = list.first, let data = first.mData else { return }
            let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            continuation.yield(Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count)))
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) { continuation.finish() }
}

extension AudioObjectID {
    /// The device the Mac uses right now, for example for `kAudioHardwarePropertyDefaultOutputDevice`.
    static func standard(_ kind: AudioObjectPropertySelector) -> AudioObjectID {
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var property = AudioObjectPropertyAddress(mSelector: kind, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device)  // on failure it stays unknown
        return device
    }
}
