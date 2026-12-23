import CaptionCore
import Foundation
import Translation

/// Runs one translation at a time, in the order chosen by `TranslationScheduler`.
@MainActor
final class TranslationEngine {
    static let source = Locale.Language(identifier: "en")
    static let target = Locale.Language(identifier: "zh-Hans")

    var onTranslated: ((TranslationRequest, String, TimeInterval) -> Void)?
    var onError: ((String) -> Void)?
    var highFidelity = false {
        didSet { if oldValue != highFidelity { restart() } }
    }

    private var scheduler = TranslationScheduler()
    private var session: TranslationSession?
    private var startedAt: TimeInterval?
    /// Results from before a restart carry an older number and are ignored.
    private var generation = 0

    static func strategy(highFidelity: Bool) -> TranslationSession.Strategy {
        highFidelity ? .highFidelity : .lowLatency
    }

    static func status(highFidelity: Bool) async -> LanguageAvailability.Status {
        await LanguageAvailability(preferredStrategy: strategy(highFidelity: highFidelity))
            .status(from: source, to: target)
    }

    func submit(_ segment: CaptionSegment) {
        scheduler.submit(TranslationRequest(
            segmentID: segment.id, revision: segment.revision, text: segment.source, isFinal: segment.isFinal))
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
            installedSource: Self.source, target: Self.target,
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
