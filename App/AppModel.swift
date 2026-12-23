import CaptionCore
import Foundation
import Observation
import Translation
import UIKit

/// Connects the parts: audio in -> speech -> translation -> caption window.
@MainActor
@Observable
final class AppModel {
    private(set) var speechState = "准备中…"
    private(set) var receivingAudio = false
    private(set) var pipActive = false
    private(set) var translationStatus: LanguageAvailability.Status?
    private(set) var englishLatency: Double?
    private(set) var translationTime: Double?
    var settings = CaptionSettings.load() {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }

    let log = DebugLog()
    @ObservationIgnored let pip = CaptionPiP()

    @ObservationIgnored private let receiver = AudioReceiver()
    @ObservationIgnored private let speech = SpeechEngine()
    @ObservationIgnored private let translation = TranslationEngine()
    @ObservationIgnored private let background = BackgroundAudio()
    @ObservationIgnored private var store = CaptionStore()
    @ObservationIgnored private var speechTask: Task<Void, Never>?
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var lastAudio = 0.0
    @ObservationIgnored private var lastCaption = 0.0
    @ObservationIgnored private var counts = (audio: 0, results: 0, translations: 0)

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func launch() async {
        guard !launched else { return }
        launched = true
        log.add("launch, iOS \(UIDevice.current.systemVersion)")

        connectParts()
        background.start()
        pip.prepare()
        receiver.start()
        startSpeech()
        render()
        // Its own task, so it does not stop if SwiftUI rebuilds the view.
        Task { await heartbeat() }
        await refreshTranslationStatus()
    }

    func refreshTranslationStatus() async {
        let status = await TranslationEngine.status(highFidelity: settings.highFidelity)
        translationStatus = status
        log.add("translation model: \(status)")
        if status == .installed { translation.restart() }
    }

    // MARK: - Private

    private func connectParts() {
        let addLog: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in self?.log.add(message) }
        }
        receiver.onEvent = addLog
        receiver.onPacket = { [weak self, speech] packet in
            switch packet {
            case let .audio(uptimeNanos, pcm):
                // Goes straight to the recogniser without waiting for the main thread.
                speech.feed(pcm: pcm, uptimeNanos: uptimeNanos)
                Task { @MainActor in self?.audioArrived() }
            case let .status(text):
                addLog("ext: \(text)")
            }
        }
        background.onEvent = { [weak self] in self?.log.add($0) }
        pip.onEvent = { [weak self] message in
            MainActor.assumeIsolated { self?.log.add(message) }
        }
        pip.onActiveChange = { [weak self] active in
            MainActor.assumeIsolated { self?.pipActive = active }
        }
        translation.highFidelity = settings.highFidelity
        translation.onError = { [weak self] in self?.log.add($0) }
        translation.onTranslated = { [weak self] request, text, seconds in
            guard let self else { return }
            counts.translations += 1
            translationTime = seconds
            if store.applyTranslation(id: request.segmentID, revision: request.revision, text: text) { render() }
        }
    }

    private func audioArrived() {
        counts.audio += 1
        lastAudio = now
        if !receivingAudio { receivingAudio = true }
    }

    private func startSpeech() {
        speechTask?.cancel()
        let fast = settings.fastRecognition
        speechTask = Task { [weak self, speech] in
            while !Task.isCancelled {
                do {
                    try await speech.run(fast: fast) { state in
                        Task { @MainActor in
                            self?.speechState = state
                            self?.log.add("speech: \(state)")
                        }
                    } onOutput: { output in
                        Task { @MainActor in self?.recognised(output) }
                    }
                } catch {
                    if Task.isCancelled { return }
                    self?.speechState = error.localizedDescription
                    self?.log.add("speech stopped: \(error)")
                    // Retrying cannot help when the device itself is not supported.
                    if case SpeechEngine.Failure.unavailable = error { return }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func recognised(_ output: SpeechEngine.Output) {
        counts.results += 1
        lastCaption = now
        englishLatency = output.latency
        guard let segment = store.apply(text: output.text, isFinal: output.isFinal) else { return }
        if segment.translatedRevision != segment.revision { translation.submit(segment) }
        render()
    }

    private func render() {
        pip.show(english: store.recentSource(2), chinese: store.recentTranslation(2), settings: settings)
    }

    private func settingsChanged(from old: CaptionSettings) {
        settings.save()
        if settings.fastRecognition != old.fastRecognition { startSpeech() }
        if settings.highFidelity != old.highFidelity {
            translation.highFidelity = settings.highFidelity
            Task { await refreshTranslationStatus() }
        }
        render()
    }

    /// Drives time-based work and proves in the log that the app is still alive in the background.
    private func heartbeat() async {
        var ticks = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            ticks += 1
            speech.fillSilenceIfIdle()
            translation.tick()
            if receivingAudio && now - lastAudio > 2 { receivingAudio = false }
            if lastCaption > 0 && now - lastCaption > 10 {
                store.clear()
                lastCaption = 0
            }
            if ticks % 5 == 0 { render() } // keeps the PiP window fresh even without new text
            if ticks % 50 == 0 { logHeartbeat() }
        }
    }

    private func logHeartbeat() {
        let state = switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2fs", $0) } ?? "-" }
        log.add("alive (\(state)) audio \(counts.audio) results \(counts.results) translations \(counts.translations)"
            + " | EN \(seconds(englishLatency)) ZH \(seconds(translationTime))")
    }
}
