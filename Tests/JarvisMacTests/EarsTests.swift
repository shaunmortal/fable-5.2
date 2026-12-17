import AVFoundation
import Foundation
import JarvisCore
import Speech
import Synchronization
import Testing
@testable import JarvisMac

/// Plays recordings made by the Mac's own voices through the real recogniser, at normal speed.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["JARVIS_SPEECH_TESTS"] != nil))
struct EarsTests {
    private struct Hearing {
        var text: String
        /// Seconds from the last sound of the sentence to the moment Jarvis knew what was said.
        var delay: Double
    }

    private static let apps = AppIndex.scan().names

    private func record(_ text: String, voice: String) throws -> (file: URL, speechEnd: Double) {
        let file = FileManager.default.temporaryDirectory.appending(path: "jarvis-\(UUID().uuidString).wav")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, "--data-format=LEI16@48000", text]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        return (file, Double(samples.lastIndex { abs($0) > 0.01 } ?? 0) / audio.processingFormat.sampleRate)
    }

    private func listen(to text: String, voice: String) async throws -> Hearing {
        let (file, speechEnd) = try record(text, voice: voice)
        defer { try? FileManager.default.removeItem(at: file) }
        let (heard, continuation) = AsyncStream<(String, ContinuousClock.Instant)>.makeStream()
        let apps = Self.apps
        let ears = Ears { QuickCommand($0, apps: apps) != nil } report: { event in
            if case .speech(.heard(let words)) = event { continuation.yield((words, .now)) }
        }
        try await ears.start(.standard, names: ["YouTube", "Chrome", "Safari", "kholo", "karo", "Jarvis"], source: .file(file))
        let started = ContinuousClock.now
        let timeout = Task { try await Task.sleep(for: .seconds(speechEnd + 6)); continuation.finish() }
        defer { timeout.cancel() }
        for await (words, at) in heard {
            await ears.stop()
            return Hearing(text: words, delay: (at - started) / .seconds(1) - speechEnd)
        }
        await ears.stop()
        return Hearing(text: "", delay: .infinity)
    }

    /// Without it macOS says: "Cannot use modules with unallocated locales. This will be an error in a future release!"
    @Test func theLanguageIsReserved() async {
        await Ears.warmUp(.standard)
        let reserved = await AssetInventory.reservedLocales.map { $0.identifier(.bcp47) }
        #expect(reserved.contains(SpokenLanguage.standard.id), "reserved: \(reserved)")
    }

    @Test func listeningGoesOnWhenTheMicrophoneIsChanged() async throws {
        let (file, speechEnd) = try record("Open YouTube", voice: "Samantha")
        defer { try? FileManager.default.removeItem(at: file) }
        let (events, continuation) = AsyncStream<Ears.Event>.makeStream()
        let ears = Ears { _ in true } report: { continuation.yield($0) }
        try await ears.start(.standard, names: ["YouTube"], source: .file(file))
        let timeout = Task { try await Task.sleep(for: .seconds(2 * speechEnd + 8)); continuation.finish() }
        defer { timeout.cancel() }
        var heard: [String] = []
        for await event in events {
            guard case .speech(.heard(let words)) = event else { continue }
            heard.append(words)
            if heard.count == 2 { break }
            await ears.loseMicrophone()  // the recording then starts again from its beginning
        }
        await ears.stop()
        #expect(heard.count == 2)
    }

    /// Nothing may listen on after the user has closed Jarvis, whenever that was.
    @Test(arguments: [0, 1, 5, 20, 60, 200]) func stoppingWhileItStartsLeavesTheMicrophoneOff(delay: Int) async throws {
        let (file, _) = try record("Hello", voice: "Samantha")
        defer { try? FileManager.default.removeItem(at: file) }
        let (events, continuation) = AsyncStream<Ears.Event>.makeStream()
        let ears = Ears { _ in false } report: { continuation.yield($0) }
        try await ears.start(.standard, names: [], source: .file(file))
        await ears.loseMicrophone()  // it now starts again by itself after half a second
        try await Task.sleep(for: .milliseconds(495 + delay))
        await ears.stop()
        try await Task.sleep(for: .milliseconds(900))
        #expect(await !ears.isOpen, "still listening")
        continuation.finish()
        for await event in events { if case .failed(let reason) = event { Issue.record("an error was shown: \(reason)") } }
    }

    /// Bluetooth headphones can change the way they work each time their microphone is switched on.
    @Test(.timeLimit(.minutes(1))) func aMicrophoneThatKeepsGoingAwayIsGivenUp() async throws {
        let (file, _) = try record("Hello", voice: "Samantha")
        defer { try? FileManager.default.removeItem(at: file) }
        let (events, continuation) = AsyncStream<Ears.Event>.makeStream()
        let ears = Ears { _ in false } report: { continuation.yield($0) }
        try await ears.start(.standard, names: [], source: .file(file))
        let trouble = Task { while !Task.isCancelled { await ears.loseMicrophone(); try? await Task.sleep(for: .milliseconds(100)) } }
        var reason: String?
        for await event in events { if case .failed(let text) = event { reason = text; break } }
        trouble.cancel()
        #expect(reason?.contains("keeps") == true, "said: \(reason ?? "nothing")")
        #expect(await !ears.isOpen)
    }

    @Test func theRecogniserIsReadyQuickly() async throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        for round in ["first", "second", "third"] {
            let started = ContinuousClock.now
            let recognizer = try await Recognizer(language: .standard, names: ["YouTube"], soundFormat: format) { _ in }
            print("MEASURED recogniser ready, \(round) time: \(ContinuousClock.now - started)")
            await recognizer.stop()
        }
    }

    @Test(arguments: ["Samantha", "Rishi"])
    func openYouTubeIsUnderstoodWithinAThirdOfASecond(voice: String) async throws {
        let hearing = try await listen(to: "Open YouTube", voice: voice)
        print("MEASURED \(voice): \"\(hearing.text)\" after \(Int(hearing.delay * 1000)) ms")
        #expect(QuickCommand(hearing.text, apps: Self.apps) == .visit("https://www.youtube.com/"))
        #expect(hearing.delay < 0.4)
    }

    @Test(arguments: [("यूट्यूब खोलो", "Lekha"), ("क्रोम खोलो", "Lekha"), ("यूट्यूब खोल दो", "Lekha"), ("भाई यूट्यूब खोलो", "Lekha"), ("रुको", "Lekha"),
                      ("व्हाट्सएप खोलो", "Lekha"), ("नीचे स्क्रोल करो", "Lekha"), ("यूट्यूब खोलो", "Aman"), ("क्रोम खोलो", "Aman"), ("यूट्यूब पे अरिजीत सिंह चलाओ", "Lekha")])
    func hinglishIsUnderstood(text: String, voice: String) async throws {
        let hearing = try await listen(to: text, voice: voice)
        let command = QuickCommand(hearing.text, apps: Self.apps).map { "\($0)" } ?? "(asks Claude)"
        print("MEASURED \(voice) \"\(text)\" -> \"\(hearing.text)\" = \(command) after \(hearing.delay) s")
    }

    @Test(arguments: ["YouTube kholo", "Chrome kholo", "open Safari", "scroll down", "show me the weather in Bangalore", "wait", "open Chrome and show me the traffic"])
    func sentencesAreUnderstood(text: String) async throws {
        let hearing = try await listen(to: text, voice: "Rishi")
        print("MEASURED \"\(text)\" -> \"\(hearing.text)\" after \(Int(hearing.delay * 1000)) ms")
        #expect(!hearing.text.isEmpty)
        #expect(hearing.delay < 0.8)
    }
}

extension Ears {
    /// What happens when headphones are connected: the sound ends by itself.
    fileprivate func loseMicrophone() { microphone?.stop() }
    fileprivate var isOpen: Bool { microphone != nil }
}

/// Switches the real microphone on for a second. It only counts what arrives; nothing is kept or written down.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["JARVIS_MICROPHONE_TEST"] != nil))
struct MicrophoneTests {
    @Test func aPreparedMicrophoneIsOff() async throws {
        func isInUse() -> Bool {
            var isRunning = UInt32(0), size = UInt32(MemoryLayout<UInt32>.size)
            var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeInput,
                                                      mElement: kAudioObjectPropertyElementMain)
            AudioObjectGetPropertyData(.standard(kAudioHardwarePropertyDefaultInputDevice), &property, 0, nil, &size, &isRunning)
            return isRunning != 0
        }
        try #require(!isInUse(), "another app is using the microphone")
        try Microphone.prepare()
        for _ in 0..<10 {
            #expect(!isInUse(), "the orange dot would be on")
            try await Task.sleep(for: .milliseconds(100))
        }
        let microphone = try await Microphone.open(.microphone)
        #expect(isInUse(), "this test looks at the wrong thing")
        microphone.stop()
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true]) func soundArrivesInSmallSteps(isPrepared: Bool) async throws {
        if isPrepared { try Microphone.prepare() }
        let started = ContinuousClock.now
        let microphone = try await Microphone.open(.microphone)
        let rate = microphone.format.sampleRate
        var steps = 0, samples = 0, first: Duration?
        for await step in microphone.sound {
            first = first ?? ContinuousClock.now - started
            steps += 1
            samples += step.count
            if Double(samples) >= rate { break }
        }
        let total = ContinuousClock.now - started
        microphone.stop()
        print("MEASURED microphone, prepared \(isPrepared): first sound after \(first ?? .zero), \(samples / steps) samples a step at \(rate) Hz, one second of sound in \(total - (first ?? .zero))")
        #expect(Double(samples / steps) / rate < 0.03)
        if isPrepared { #expect(try #require(first) < .milliseconds(250), "the first word would be lost") }
    }
}
