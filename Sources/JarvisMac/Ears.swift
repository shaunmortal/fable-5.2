import AVFoundation
import JarvisCore

/// Listens all the time and reports what was said.
public actor Ears {
    public enum Event: Sendable {
        case speech(Listener.Event)
        /// Loudness from 0 to 1, for showing that Jarvis hears something.
        case loudness(Double)
        case failed(String)
    }

    private static let quietest = -60.0, loudest = -20.0  // dB
    /// Two steps of sound at a time keep the recogniser busy half as often, for 10 ms more delay.
    private static let stepsPerFeed = 2
    private static let visibleChange = 0.03  // of the loudness; less than this cannot be seen
    private static let deviceChangeTime: Duration = .milliseconds(500)
    /// A microphone that is gone again this soon, so many times in a row, is not going to stay.
    private static let brief: Duration = .seconds(2), mostBriefTries = 4

    private let report: @Sendable (Event) -> Void
    private let isCommand: @Sendable (String) -> Bool
    private var listener: Listener
    private(set) var microphone: Microphone?
    private var recognizer: Recognizer?
    private var pending: [Float] = []
    private var shownLoudness = 0.0
    private var listening: Task<Void, Never>?
    /// Goes up with every start and stop. Whatever was under way can tell by it that it is no longer wanted.
    private var round = 0
    private var briefTries = 0

    public init(isCommand: @escaping @Sendable (String) -> Bool, report: @escaping @Sendable (Event) -> Void) {
        self.isCommand = isCommand
        self.report = report
        listener = Listener(isCommand: isCommand)
    }

    /// Gets a microphone ready ahead of time, so that Jarvis hears from the first word on. It stays off.
    public static func prepareMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }  // looking at the microphone could bring up macOS's question
        try? Microphone.prepare()  // whatever is wrong is reported when the user starts to speak
    }

    /// Loads the speech model, which then stays in memory. Once is enough.
    public static func warmUp(_ language: SpokenLanguage) async {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Microphone.rate, channels: 1) else { return }
        await (try? Recognizer(language: language, names: [], soundFormat: format) { _ in })?.stop()
    }

    public func start(_ language: SpokenLanguage, names: [String], source: SoundSource = .microphone) async throws {
        round += 1
        let mine = round
        await release()
        guard mine == round else { throw CancellationError() }  // stopped in the meantime
        listener = Listener(isCommand: isCommand)
        // The microphone comes first: it keeps what is said while the recogniser is still getting ready.
        let microphone = try await Microphone.open(source)
        self.microphone = microphone
        do {
            let recognizer = try await Recognizer(language: language, names: names, soundFormat: microphone.format) { [weak self] in await self?.take($0, in: mine) }
            guard mine == round else {
                await recognizer.stop()
                throw CancellationError()
            }
            self.recognizer = recognizer
        } catch {
            guard mine == round else { throw CancellationError() }
            await release()
            throw error
        }
        let sound = microphone.sound, opened = ContinuousClock.now
        listening = Task { [weak self] in
            for await samples in sound { await self?.hear(samples) }
            let wasBrief = ContinuousClock.now - opened < Self.brief
            try? await Task.sleep(for: Self.deviceChangeTime)
            await self?.carryOn(after: mine, wasBrief: wasBrief, language, names, source)
        }
    }

    /// The sound ends by itself when the microphone goes away, for example when headphones are connected. Starts again with the new one.
    private func carryOn(after ended: Int, wasBrief: Bool, _ language: SpokenLanguage, _ names: [String], _ source: SoundSource) async {
        guard ended == round else { return }  // stopped on purpose in the meantime
        briefTries = wasBrief ? briefTries + 1 : 0
        guard briefTries < Self.mostBriefTries else { return await fail("The microphone keeps switching itself off. Open Jarvis again when it is ready.", in: ended) }
        report(.speech(.flush))  // whoever was speaking is not heard any more
        // In a task of its own, because starting cancels the one this runs in.
        Task {
            do {
                try await start(language, names: names, source: source)
            } catch is CancellationError {
            } catch { await fail("The microphone stopped: \(error.localizedDescription)", in: ended + 1) }  // the round that `start` began
        }
    }

    /// Reports a problem once and stops, instead of failing again with every step of sound.
    private func fail(_ reason: String, in failed: Int) async {
        guard failed == round else { return }
        await stop()
        report(.failed(reason))
    }

    public func stop() async {
        round += 1
        await release()
    }

    private func release() async {
        listening?.cancel()
        listening = nil
        microphone?.stop()
        microphone = nil
        pending = []
        // Taken out before waiting, so that a recogniser started in the meantime is left alone.
        let old = recognizer
        recognizer = nil
        await old?.stop()
    }

    private func hear(_ samples: [Float]) async {
        guard let recognizer, let format = microphone?.format else { return }
        let mine = round, level = Microphone.level(samples)
        pending += samples
        if pending.count >= samples.count * Self.stepsPerFeed {
            let sound = pending
            pending = []
            do { try await recognizer.feed(Self.buffer(sound, format)) } catch { return await fail("Speech recognition stopped: \(error.localizedDescription)", in: mine) }
            guard mine == round else { return }
            show(level)
        }
        handle(listener.hear(level: level, for: Double(samples.count) / format.sampleRate))
    }

    private func show(_ level: Double) {
        let loudness = min(max((level - Self.quietest) / (Self.loudest - Self.quietest), 0), 1)
        guard abs(loudness - shownLoudness) > Self.visibleChange else { return }
        shownLoudness = loudness
        report(.loudness(loudness))
    }

    private static func buffer(_ samples: [Float], _ format: AVAudioFormat) throws -> sending AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else {
            throw HandsError("Out of memory for sound.")
        }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }

    private func take(_ output: Recognizer.Output, in heard: Int) async {
        guard heard == round else { return }
        switch output {
        case .partial(let text): handle(listener.partial(text))
        case .final(let text): handle(listener.final(text))
        case .failed(let reason): await fail(reason, in: heard)
        }
    }

    private func handle(_ events: [Listener.Event]) {
        for event in events {
            report(.speech(event))
            if event == .flush { Task { await flush() } }
        }
    }

    private func flush() async {
        let mine = round
        do { try await recognizer?.flush() } catch { return await fail("Speech recognition stopped: \(error.localizedDescription)", in: mine) }
        if mine == round { handle(listener.flushed()) }
    }
}
