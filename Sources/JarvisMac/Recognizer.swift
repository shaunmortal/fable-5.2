import AVFoundation
import JarvisCore
import os
import Speech

/// A language Jarvis can listen to.
public struct SpokenLanguage: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// Apple's dictation engine writes words down as they are spoken. The other engine knows more languages but is slower.
    let usesDictation: Bool

    public static let all = [
        SpokenLanguage(id: "en-IN", name: "English and Hinglish", usesDictation: true),
        SpokenLanguage(id: "hi-IN", name: "Hindi (हिन्दी)", usesDictation: true),
        SpokenLanguage(id: "kn-IN", name: "Kannada (ಕನ್ನಡ)", usesDictation: false),
        SpokenLanguage(id: "mul-IN", name: "Mixed Indian languages", usesDictation: false),
    ]
    public static let standard = all[0]

    private var locale: Locale { Locale(identifier: id) }

    fileprivate var engine: Engine {
        usesDictation
            ? .dictation(DictationTranscriber(locale: locale, contentHints: [.shortForm], transcriptionOptions: [],
                                              reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: []))
            : .general(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: []))
    }

    public var isInstalled: Bool {
        get async {
            let installed = usesDictation ? await DictationTranscriber.installedLocales : await SpeechTranscriber.installedLocales
            return installed.contains { $0.identifier(.bcp47) == id }
        }
    }

    /// Puts Jarvis's name down for this language, which takes 3 ms and downloads nothing. A later macOS will not recognise speech without it.
    fileprivate func reserve() async {
        do {
            try await AssetInventory.reserve(locale: locale)
        } catch {
            // Not a reason to stop: where it is needed, the recogniser itself says what is wrong.
            Logger(subsystem: "Jarvis", category: "speech").error("\(id) could not be reserved: \(error)")
        }
    }

    /// Downloads Apple's model for this language. Only ever called because the user clicked the button for it.
    public func download() async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [engine.module]) else { return }
        try await request.downloadAndInstall()
    }
}

private enum Engine {
    case dictation(DictationTranscriber), general(SpeechTranscriber)

    var module: any SpeechModule {
        switch self {
        case .dictation(let engine): engine
        case .general(let engine): engine
        }
    }
}

/// Turns sound into text on this Mac. Nothing that is said leaves the computer at this stage.
actor Recognizer {
    enum Output: Sendable { case partial(String), final(String), failed(String) }

    /// A word list helps with names. Too long a list makes every word sound like one of them.
    private static let mostNames = 100

    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private var reading: Task<Void, Never>?

    init(language: SpokenLanguage, names: [String], soundFormat: AVAudioFormat, report: @escaping @Sendable (Output) async -> Void) async throws {
        guard await language.isInstalled else {
            throw HandsError("The speech model for \(language.name) is not on this Mac yet. Download it in Settings.")
        }
        await language.reserve()
        let engine = language.engine
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module]), let converter = AVAudioConverter(from: soundFormat, to: format) else {
            throw HandsError("Speech recognition is not available on this Mac.")
        }
        analyzer = SpeechAnalyzer(modules: [engine.module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        output = format
        self.converter = converter
        let context = AnalysisContext()
        context.contextualStrings = [.general: Array(names.prefix(Self.mostNames))]
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        try await analyzer.start(inputSequence: stream)
        reading = Task {
            do {
                switch engine {
                case .dictation(let engine): for try await result in engine.results { await report(Self.output(result.text, result.isFinal)) }
                case .general(let engine): for try await result in engine.results { await report(Self.output(result.text, result.isFinal)) }
                }
            } catch {
                if !Task.isCancelled { await report(.failed("Speech recognition stopped: \(error.localizedDescription)")) }
            }
        }
    }

    private static func output(_ text: AttributedString, _ isFinal: Bool) -> Output {
        let words = String(text.characters)
        return isFinal ? .final(words) : .partial(words)
    }

    func feed(_ sound: AVAudioPCMBuffer) throws {
        let room = AVAudioFrameCount(Double(sound.frameLength) * output.sampleRate / sound.format.sampleRate) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: room) else { throw HandsError("Out of memory for sound.") }
        nonisolated(unsafe) var rest: AVAudioPCMBuffer? = sound  // the converter calls back before `convert` returns
        var failure: NSError?
        converter.convert(to: converted, error: &failure) { _, status in
            defer { rest = nil }
            status.pointee = rest == nil ? .noDataNow : .haveData
            return rest
        }
        if let failure { throw failure }
        if converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
    }

    /// Makes the recogniser decide now. Waiting for it to notice the silence by itself takes two seconds.
    func flush() async throws { try await analyzer.finalize(through: nil) }

    func stop() async {
        reading?.cancel()
        input.finish()
        await analyzer.cancelAndFinishNow()
    }
}
