import Foundation

/// Finds where speech begins and ends from loudness alone, in about a fifth of a second.
/// The speech recogniser would take two seconds to say the same.
public struct Endpointer: Sendable {
    public enum Event: Sendable, Equatable { case began, ended }

    // Rooms and microphones differ. These are the three values to tune if speech is missed or cut off.
    private static let marginOverNoise = 9.0  // dB
    private static let quietestVoice = -62.0  // dB, full scale
    private static let shortestSpeech = 0.06  // seconds

    /// Silence that ends a sentence, in seconds.
    public static let patience = 0.22
    /// Silence that is enough once the words already form a complete command.
    public static let shortPatience = 0.12
    public var patience = Endpointer.patience

    private static let noiseRise = 1.5  // dB per second: a fan is learnt in seconds, a sentence is not
    private static let noiseFallTime = 0.15  // seconds

    private var noise = -60.0
    private var voiced = 0.0
    private var silent = 0.0
    public private(set) var isSpeaking = false

    public init() {}

    /// Takes the loudness (dB, full scale) of the next stretch of sound.
    public mutating func hear(level: Double, for duration: Double) -> Event? {
        let isVoice = level > max(noise + Self.marginOverNoise, Self.quietestVoice)
        noise = level > noise
            ? min(level, noise + Self.noiseRise * duration)
            : noise + (level - noise) * min(1, duration / Self.noiseFallTime)
        voiced = isVoice ? voiced + duration : (isSpeaking ? voiced : 0)
        silent = isVoice ? 0 : silent + duration
        if !isSpeaking, voiced >= Self.shortestSpeech {
            isSpeaking = true
            return .began
        }
        if isSpeaking, silent >= patience {
            isSpeaking = false
            voiced = 0
            return .ended
        }
        return nil
    }
}

/// What short spoken phrases mean, in English and Hindi, in either script.
public enum SpokenWords {
    /// Lower-case words without punctuation; common Hindi words are turned into Roman letters.
    static func words(_ text: String) -> [String] {
        visible(text).lowercased().replacing("’", with: "'")
            .split { !($0.isLetter || $0.isNumber || "'&₹".contains($0)) }
            .map { roman[String($0)] ?? String($0) }
    }

    /// Without soft hyphens, zero-width spaces and the like.
    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
    }

    private static let roman = [
        "रुको": "ruko", "रुक": "ruk", "जाओ": "jao", "बस": "bas", "नहीं": "nahi", "मत": "mat", "हाँ": "haan", "हां": "haan",
        "जी": "ji", "ठीक": "theek", "है": "hai", "खोलो": "kholo", "खोल": "khol", "दो": "do", "करो": "karo", "कर": "kar",
        "बंद": "band", "चलाओ": "chalao", "पर": "par", "पे": "pe", "में": "mein", "को": "ko", "इसे": "ise", "इसको": "isko",
        "ये": "ye", "यह": "ye", "ऊपर": "upar", "नीचे": "neeche", "हटाओ": "hatao", "हटा": "hata", "डिलीट": "delete",
        "याद": "yaad", "रखना": "rakhna", "रखो": "rakho", "रख": "rakh", "भेजो": "bhejo", "भेज": "bhej", "सेंड": "send", "मैसेज": "message", "सर्च": "search", "और": "aur", "के": "ke",
        // Names of buttons
        "भेजें": "send", "खरीदें": "buy", "ख़रीदें": "buy", "भुगतान": "payment", "ऑर्डर": "order", "हटाएं": "delete", "हटाएँ": "delete", "मिटाएं": "delete", "मिटाएँ": "delete",
        "पोस्ट": "post", "शेयर": "share", "स्वीकार": "accept", "साइन": "sign", "लॉग": "log", "आउट": "out", "अप": "up", "करें": "karein",
        "यूट्यूब": "youtube", "गूगल": "google", "क्रोम": "chrome", "व्हाट्सएप": "whatsapp", "जीमेल": "gmail",
    ]

    private static let stops: Set = ["wait", "stop", "ruko", "ruk", "rukiye", "bas", "no", "nahi", "nahin", "cancel"]
    private static let stopPhrases = [["hold", "on"], ["ek", "minute"], ["one", "minute"], ["one", "second"], ["ek", "second"]]
    private static let aroundStops: Set = ["hold", "on", "ek", "one", "a", "minute", "second", "jao", "ja", "karo", "jarvis", "please", "it"]
    private static let noises: Set = ["hmm", "hm", "mm", "mhm", "uh", "um", "ah", "oh", "er", "huh", "aa", "umm", "uhh"]
    private static let connectors: Set = ["and", "aur", "or", "ya", "then", "phir", "the", "to", "a", "an", "of", "for", "with",
                                          "ke", "ki", "ka", "ko", "mein", "se", "par", "pe", "my", "that", "which", "but", "lekin"]
    private static let negations: Set = ["no", "nahi", "nahin", "mat", "don't", "dont", "not", "never", "na", "without", "bina", "can't", "won't", "shouldn't"]

    /// True when the user wants the current work to stop right now.
    public static func interrupts(_ text: String) -> Bool {
        let words = words(text)
        guard let first = words.first else { return false }
        return stops.contains(first) || stopPhrases.contains { words.starts(with: $0) }
    }

    /// True when the sentence says nothing beyond "stop".
    public static func isOnlyStop(_ text: String) -> Bool {
        interrupts(text) && words(text).allSatisfy { stops.contains($0) || aroundStops.contains($0) || noises.contains($0) }
    }

    /// True when more words are clearly coming, as in "open Chrome and".
    public static func isUnfinished(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces).hasSuffix(",") || words(text).last.map(connectors.contains) ?? false
    }

    public static func isNoise(_ text: String) -> Bool { words(text).allSatisfy(noises.contains) }

    /// True when the words ask for something not to happen.
    static func isNegative(_ words: [String]) -> Bool {
        (words.last == "na" ? words.dropLast() : words[...]).contains(where: negations.contains)  // "bhej do na" is friendly, not a no
    }

    /// True for a spoken no to an open question.
    public static func declines(_ text: String) -> Bool { interrupts(text) || words(text).contains(where: negations.contains) }
}
