import CaptionCore
import Foundation
import Translation

/// Runs one translation at a time, in the order chosen by `TranslationScheduler`.
@MainActor
final class TranslationEngine {
    var onTranslated: ((TranslationRequest, String, TimeInterval) -> Void)?
    var onError: ((String) -> Void)?
    private var source = SpokenLanguage.english
    private var highFidelity = false
    private var scheduler = TranslationScheduler()
    private var session: TranslationSession?
    private var startedAt: TimeInterval?
    /// Results from before a restart carry an older number and are ignored.
    private var generation = 0

    static func strategy(highFidelity: Bool) -> TranslationSession.Strategy {
        highFidelity ? .highFidelity : .lowLatency
    }

    static func status(from source: SpokenLanguage, highFidelity: Bool) async -> LanguageAvailability.Status {
        let status = await LanguageAvailability(preferredStrategy: strategy(highFidelity: highFidelity))
            .status(from: source.translationLanguage, to: source.other.translationLanguage)
        // iPadOS 27.3 sometimes reports an installed language as not downloaded, so a real translation decides.
        guard status == .supported, await canTranslate(from: source, highFidelity: highFidelity) else { return status }
        return .installed
    }

    /// Fails without showing anything when the language really is missing.
    private static func canTranslate(from source: SpokenLanguage, highFidelity: Bool) async -> Bool {
        let session = TranslationSession(
            installedSource: source.translationLanguage, target: source.other.translationLanguage,
            preferredStrategy: strategy(highFidelity: highFidelity))
        let limit = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { session.cancel() }
        }
        defer { limit.cancel() }
        return (try? await session.translate(source.sample)) != nil
    }

    /// Changes direction or quality. Work queued for the old setup is dropped.
    func configure(from source: SpokenLanguage, highFidelity: Bool) {
        self.source = source
        self.highFidelity = highFidelity
        restart()
        scheduler.reset()
    }

    func submit(_ segment: CaptionSegment) {
        scheduler.submit(TranslationRequest(
            segmentID: segment.id, revision: segment.revision,
            text: source == .english ? Slang.plain(segment.source) : segment.source, isFinal: segment.isFinal))
        pump()
    }

    /// Called several times a second, so throttled live text is picked up once its interval has passed.
    func tick() {
        if let startedAt, now - startedAt > 6 {
            onError?("translation took over 6 s, restarting session")
            restart()
        }
        pump()
    }

    func restart() {
        generation += 1
        session?.cancel()
        session = nil
        startedAt = nil
        scheduler.finish()
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func pump() {
        guard let request = scheduler.next(now: now) else { return }
        let session = self.session ?? TranslationSession(
            installedSource: source.translationLanguage, target: source.other.translationLanguage,
            preferredStrategy: Self.strategy(highFidelity: highFidelity))
        self.session = session
        let started = now
        let generation = self.generation
        startedAt = started

        Task {
            do {
                let text = try await session.translate(request.text).targetText
                guard generation == self.generation else { return }
                onTranslated?(request, text, now - started)
            } catch {
                guard generation == self.generation else { return }
                onError?("translation failed: \(error)")
                self.session = nil
            }
            startedAt = nil
            scheduler.finish()
            pump()
        }
    }
}
