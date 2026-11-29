import SwiftUI
import Translation

/// One direction of translation, for example English → Spanish.
struct LangPair: Hashable, Identifiable {
    let source: Locale.Language
    let target: Locale.Language
    var id: String { source.maximalIdentifier + ">" + target.maximalIdentifier }
}

enum TranslateError: LocalizedError {
    case empty
    var errorDescription: String? { "Nothing to translate." }
}

/// Apple's on-device translator only hands out a `TranslationSession` inside a SwiftUI
/// `.translationTask`. The broker keeps one small hidden host view per language pair (see
/// `TranslationHosts`); each host serves the queued requests for its pair. Everything runs on the
/// phone: no text leaves the device.
@MainActor
final class TranslationBroker: ObservableObject {
    static let shared = TranslationBroker()

    @Published private(set) var pairs: [LangPair] = []

    private final class Job {
        let text: String
        let prepareOnly: Bool
        let continuation: CheckedContinuation<String, Error>
        init(text: String, prepareOnly: Bool, continuation: CheckedContinuation<String, Error>) {
            self.text = text
            self.prepareOnly = prepareOnly
            self.continuation = continuation
        }
    }

    private var queues: [LangPair: [Job]] = [:]
    private var waiters: [LangPair: CheckedContinuation<Void, Never>] = [:]
    private var cache: [String: String] = [:]
    private var supported: [Locale.Language] = []
    private var loadedSupported = false

    // MARK: Languages

    func loadSupportedLanguages() async {
        guard !loadedSupported else { return }
        supported = await LanguageAvailability().supportedLanguages
        loadedSupported = true
    }

    /// The translation-engine language that best matches an app language.
    func translationLanguage(for lang: AppLanguage) -> Locale.Language {
        let candidates = supported.filter { item in
            let full = Locale.Language(identifier: item.maximalIdentifier)
            guard full.languageCode?.identifier == lang.translationCode else { return false }
            if let script = lang.translationScript, full.script?.identifier != script { return false }
            return true
        }
        if let region = lang.translationRegion,
           let exact = candidates.first(where: { Locale.Language(identifier: $0.maximalIdentifier).region?.identifier == region }) {
            return exact
        }
        if let first = candidates.first { return first }
        var identifier = lang.translationCode
        if let script = lang.translationScript { identifier += "-" + script }
        if let region = lang.translationRegion { identifier += "-" + region }
        return Locale.Language(identifier: identifier)
    }

    // MARK: Translating

    /// Translates `text` from one app language to another.
    func translate(_ text: String, from: AppLanguage, to: AppLanguage) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TranslateError.empty }
        if from == to { return trimmed }

        // Chinese to Chinese (Mandarin, Taiwan, Cantonese): same written language, convert the characters.
        if from.isChinese && to.isChinese {
            if from.translationScript == to.translationScript { return trimmed }
            return Self.convertChineseScript(trimmed, toTraditional: to.translationScript == "Hant")
        }

        await loadSupportedLanguages()
        let pair = LangPair(source: translationLanguage(for: from), target: translationLanguage(for: to))
        let key = pair.id + "|" + trimmed
        if let hit = cache[key] { return hit }
        var result = try await enqueue(pair, text: trimmed, prepareOnly: false)
        if to.isChinese, let script = to.translationScript {
            // The engine may return the other script; make sure the reader gets the one they asked for.
            result = Self.convertChineseScript(result, toTraditional: script == "Hant")
        }
        if cache.count > 2000 { cache.removeAll() }
        cache[key] = result
        return result
    }

    /// Asks iOS to download the languages for a pair, so translation works offline.
    func prepare(from: AppLanguage, to: AppLanguage) async throws {
        if from == to || (from.isChinese && to.isChinese) { return }
        await loadSupportedLanguages()
        let pair = LangPair(source: translationLanguage(for: from), target: translationLanguage(for: to))
        _ = try await enqueue(pair, text: "", prepareOnly: true)
    }

    private func enqueue(_ pair: LangPair, text: String, prepareOnly: Bool) async throws -> String {
        if !pairs.contains(pair) { pairs.append(pair) }
        return try await withCheckedThrowingContinuation { continuation in
            queues[pair, default: []].append(Job(text: text, prepareOnly: prepareOnly, continuation: continuation))
            if let waiter = waiters.removeValue(forKey: pair) { waiter.resume() }
        }
    }

    /// Runs inside the pair's `.translationTask` for as long as its host view exists.
    func serve(_ pair: LangPair, session: TranslationSession) async {
        while !Task.isCancelled {
            if var queue = queues[pair], !queue.isEmpty {
                let job = queue.removeFirst()
                queues[pair] = queue
                do {
                    if job.prepareOnly {
                        try await session.prepareTranslation()
                        job.continuation.resume(returning: "")
                    } else {
                        let response = try await session.translate(job.text)
                        job.continuation.resume(returning: response.targetText)
                    }
                } catch {
                    job.continuation.resume(throwing: error)
                }
            } else {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                        if let queue = queues[pair], !queue.isEmpty {
                            waiter.resume()
                        } else {
                            waiters[pair]?.resume()
                            waiters[pair] = waiter
                        }
                    }
                } onCancel: {
                    Task { @MainActor in
                        TranslationBroker.shared.waiters.removeValue(forKey: pair)?.resume()
                    }
                }
            }
        }
    }

    static func convertChineseScript(_ text: String, toTraditional: Bool) -> String {
        let transform = StringTransform(rawValue: toTraditional ? "Hans-Hant" : "Hant-Hans")
        return text.applyingTransform(transform, reverse: false) ?? text
    }
}

/// Invisible views that own the translation sessions. Placed once, behind the app's tabs.
struct TranslationHosts: View {
    @ObservedObject private var broker = TranslationBroker.shared

    var body: some View {
        ZStack {
            ForEach(broker.pairs) { pair in
                TranslationHost(pair: pair)
            }
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TranslationHost: View {
    let pair: LangPair

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(source: pair.source, target: pair.target) { session in
                await TranslationBroker.shared.serve(pair, session: session)
            }
    }
}
