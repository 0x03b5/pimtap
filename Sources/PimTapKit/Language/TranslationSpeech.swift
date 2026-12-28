import AVFoundation

enum SpeechTarget: Equatable {
    case original
    case result(TranslationSource)
}

@MainActor
protocol TranslationSpeaking: AnyObject {
    func speak(_ text: String, language: String, completion: @escaping () -> Void) -> Bool
    func stop()
}

/// One player for all translation and screenshot windows. Only an explicit
/// button press starts speech. Switching rows replaces the current utterance.
@MainActor
final class TranslationSpeech: NSObject, TranslationSpeaking, AVSpeechSynthesizerDelegate {
    static let shared = TranslationSpeech()
    private let volume: Float
    init(volume: Float = 1) { self.volume = volume }

    private lazy var synthesizer: AVSpeechSynthesizer = {
        let player = AVSpeechSynthesizer()
        player.delegate = self
        return player
    }()
    private var current: AVSpeechUtterance?
    private var completion: (() -> Void)?

    static func locale(for language: String) -> String {
        switch language {
        case "zh-Hans": "zh-CN"
        case "zh-Hant": "zh-TW"
        case "en": "en-US"
        default: language
        }
    }

    static func utterance(_ text: String, language: String) -> AVSpeechUtterance? {
        guard !text.isEmpty, !language.isEmpty else { return nil }
        let code = locale(for: language)
        func matches(_ voice: AVSpeechSynthesisVoice) -> Bool {
            guard voice.voiceTraits.isEmpty else { return false }
            return voice.language == code || (!code.contains("-") && voice.language.hasPrefix(code + "-"))
        }
        let preferred = AVSpeechSynthesisVoice(language: code)
        guard let voice = preferred.flatMap({ matches($0) ? $0 : nil })
            ?? AVSpeechSynthesisVoice.speechVoices().first(where: matches) else { return nil }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        return utterance
    }

    func speak(_ text: String, language: String, completion: @escaping () -> Void) -> Bool {
        stop()
        guard let utterance = Self.utterance(text, language: language) else { return false }
        self.completion = completion
        current = utterance
        utterance.volume = volume
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        guard current != nil else { return }
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        let callback = completion
        current = nil
        completion = nil
        callback?()
    }

    private nonisolated func ended(_ utterance: AVSpeechUtterance) {
        // macOS can deliver both cancel and finish after a replacement has started.
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, let current, ObjectIdentifier(current) == id else { return }
            finish()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { ended(utterance) }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { ended(utterance) }
}
