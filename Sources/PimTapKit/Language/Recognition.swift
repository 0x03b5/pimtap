import AppKit
import Vision
import NaturalLanguage
import Translation
import SwiftUI

struct RecognizedLine: Identifiable, Sendable, Equatable {
    let id = UUID()
    var text: String
    var selected = true
    var uncertain = false
    var bounds = CGRect.zero
}

enum LocalRecognition {
    static func read(_ image: CGImage) throws -> [RecognizedLine] {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant", "ja-JP", "ko-KR", "fr-FR", "de-DE", "es-ES"]
            .filter((try request.supportedRecognitionLanguages()).contains)
        try VNImageRequestHandler(cgImage: image).perform([request])
        let rows = (request.results ?? []).compactMap { observation -> RecognizedLine? in
            guard let first = observation.topCandidates(1).first, !first.string.cleaned.isEmpty else { return nil }
            return RecognizedLine(text: first.string, uncertain: first.confidence < 0.7, bounds: observation.boundingBox)
        }
        guard !rows.isEmpty else { throw LanguageIssue.noText }
        return rows
    }
}

struct TranslationInput: Equatable, Identifiable, Sendable {
    let id = UUID()
    let text: String
    let source: String
    let target: String
    var download = false
    static let languages = ["zh-Hans", "en", "zh-Hant", "ja", "ko", "fr", "de", "es", "it", "pt", "ru", "ar", "nl", "th", "vi", "hi", "id", "tr", "pl", "uk"]
    static func name(_ code: String) -> String {
        code.isEmpty ? L.text("language.auto") : (L.locale.localizedString(forIdentifier: code) ?? code)
    }
    static func detect(_ text: String) -> String {
        // NaturalLanguage often guesses another language (or none) for short words like “Hi”.
        var han = 0, latin = 0, other = 0
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            if scalar.properties.isIdeographic { han += 1 }
            else if scalar.isASCII { latin += 1 }
            else { other += 1 }
        }
        guard han + latin + other > 0 else { return "" }
        if other == 0 && han == 0 && (latin <= 24 || text.contains(where: { "{};=_".contains($0) }) || text.contains("//")) {
            return "en"
        }
        if other == 0 && han > 0 {
            if latin > han * 4 && NLLanguageRecognizer.dominantLanguage(for: text) == .english { return "en" }
            // Shared characters such as “你好” must not select a separate Traditional
            // Chinese language pack just because the probabilistic detector guessed it.
            if let simplified = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false), simplified != text {
                return "zh-Hant"
            }
            return "zh-Hans"
        }
        let language = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? ""
        if languages.contains(language) { return language }
        if han > other { return "zh-Hans" }
        return latin > other ? "en" : ""
    }
    static func google(_ code: String) -> String {
        switch code { case "zh-Hans": "zh-CN"; case "zh-Hant": "zh-TW"; default: code }
    }
}

@available(macOS 15, *)
struct DeviceTranslation: View {
    let input: TranslationInput
    @ObservedObject var session: LanguageSession
    var body: some View {
        let source = Locale.Language(identifier: input.source)
        let target = Locale.Language(identifier: input.target)
        let model = session
        let request = input
        return Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            .translationTask(source: source, target: target) { @Sendable translator in
                do {
                    try await Task.sleep(for: .milliseconds(320))
                    let state = await LanguageAvailability().status(from: source, to: target)
                    try Task.checkCancellation()
                    if state == .unsupported || (state != .installed && !request.download) {
                        let supported = state != .unsupported
                        await MainActor.run {
                            guard request.id == model.input?.id else { return }
                            model.needsPack = supported
                            model.problems[.apple] = L.text(supported ? "language.pack" : "language.unsupported")
                        }
                        return
                    }
                    if request.download { try await translator.prepareTranslation() }
                    let text = try await translator.translate(request.text).targetText
                    await MainActor.run {
                        guard request.id == model.input?.id, !Task.isCancelled else { return }
                        model.results[.apple] = text
                    }
                } catch {
                    await MainActor.run {
                        guard request.id == model.input?.id, !Task.isCancelled else { return }
                        model.problems[.apple] = L.text("language.localFailed")
                    }
                }
            }
    }
}
