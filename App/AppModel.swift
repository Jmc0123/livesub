import CaptionCore
import Foundation
import Observation
import Translation
import UIKit

/// Connects the parts: audio in -> speech -> translation -> caption window.
@MainActor
@Observable
final class AppModel {
    private(set) var speechState = LocalText("准备中…", "Preparing…")
    private(set) var receivingAudio = false
    /// Sound is coming in through the broadcast extension or through the direct capture.
    var capturing: Bool { linkConnected || capturingDirectly }
    private var linkConnected = false
    private var capturingDirectly = false
    /// Error code of the last direct capture that failed.
    private(set) var directProblem: Int?
    private(set) var canCaptureDirectly = false
    /// The system is recording the screen, whether or not our extension has connected.
    private(set) var screenRecorded = false
    /// Another app holds the port, so audio could be going there.
    private(set) var portTaken = false
    private(set) var pipActive = false
    private(set) var translationStatus: LanguageAvailability.Status?
    private(set) var speechLatency: Double?
    private(set) var translationTime: Double?
    var settings = CaptionSettings.load() {
        didSet { if settings != oldValue { settingsChanged(from: oldValue) } }
    }

    let log = DebugLog()
    @ObservationIgnored let pip = CaptionPiP()
    @ObservationIgnored let starter = BroadcastStarter()

    @ObservationIgnored private let direct = makeDirectCapture()
    @ObservationIgnored private let receiver = AudioReceiver()
    @ObservationIgnored private let speech = SpeechEngine()
    @ObservationIgnored private let translation = TranslationEngine()
    @ObservationIgnored private let background = BackgroundAudio()
    @ObservationIgnored private let alerts = CaptionAlerts()
    @ObservationIgnored private var store = CaptionStore()
    @ObservationIgnored private var speechTask: Task<Void, Never>?
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var portOpen = false
    @ObservationIgnored private var startPressed = -Double.infinity
    @ObservationIgnored private var lastAudio = 0.0
    @ObservationIgnored private var lastCaption = 0.0
    @ObservationIgnored private var counts = (audio: 0, results: 0, translations: 0)

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func launch() async {
        guard !launched else { return }
        launched = true
        log.add("launch, iOS \(UIDevice.current.systemVersion)")

        canCaptureDirectly = direct?.isAvailable == true
        log.add("direct capture available: \(canCaptureDirectly)")
        connectParts()
        background.start()
        pip.prepare()
        startSpeech()
        render()
        // Its own task, so it does not stop if SwiftUI rebuilds the view.
        Task { await heartbeat() }
        await refreshTranslationStatus()
        #if DEBUG
        // The smoke test cannot tap the screen, so it asks the app to press its own start button.
        let environment = ProcessInfo.processInfo.environment
        if environment["ENGLISH"] != nil { settings.interface = .english }
        if environment["TRANSLATION_ONLY"] != nil { settings.translationOnly = true }
        if environment["OPEN_WINDOW"] != nil {
            try? await Task.sleep(for: .seconds(2))
            pip.open()
        }
        if environment["PRESS_START"] != nil {
            try? await Task.sleep(for: .seconds(1))
            startCapture()
        }
        #endif
    }

    var usesDirectCapture: Bool { settings.directCapture && canCaptureDirectly }

    /// Also stops, when capturing.
    func startCapture() {
        directProblem = nil
        if capturingDirectly {
            direct?.stop()
        } else if usesDirectCapture && !linkConnected {
            direct?.start()
        } else {
            startPressed = now
            starter.press()
        }
    }

    func refreshTranslationStatus() async {
        let checked = settings
        let status = await TranslationEngine.status(from: checked.language, highFidelity: checked.highFidelity)
        // The user may have switched language while this was running.
        guard checked.language == settings.language, checked.highFidelity == settings.highFidelity else { return }
        translationStatus = status
        log.add("translation model: \(status)")
        if status == .installed { translation.restart() }
    }

    func toggleWindow() {
        let opening = !pipActive
        pip.toggle()
        guard opening else { return }
        Task {
            // Wait for the window to open first: the permission dialog could interrupt it.
            try? await Task.sleep(for: .seconds(1))
            alerts.requestPermission()
        }
    }

    // MARK: - Private

    private func connectParts() {
        let addLog: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in self?.log.addFromLink(message) }
        }
        receiver.onEvent = addLog
        receiver.onConnectedChange = { [weak self] connected in
            Task { @MainActor in self?.linkConnected = connected }
        }
        receiver.onPortTakenChange = { [weak self] taken in
            Task { @MainActor in self?.portTaken = taken }
        }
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
        direct?.onEvent = { [weak self] message, errorCode in
            Task { @MainActor in
                self?.log.add(message)
                if let errorCode { self?.directProblem = errorCode }
            }
        }
        direct?.onRunningChange = { [weak self] running in
            Task { @MainActor in self?.capturingDirectly = running }
        }
        direct?.onAudio = { [weak self, speech] pcm in
            speech.feed(pcm: pcm, uptimeNanos: DispatchTime.now().uptimeNanoseconds)
            Task { @MainActor in self?.audioArrived() }
        }
        starter.onEvent = { [weak self] in self?.log.add($0) }
        background.onEvent = { [weak self] in self?.log.add($0) }
        pip.onEvent = { [weak self] message in
            MainActor.assumeIsolated { self?.log.add(message) }
        }
        pip.onActiveChange = { [weak self] active in
            MainActor.assumeIsolated { self?.pipActive = active }
        }
        pip.onLost = { [weak self] in
            MainActor.assumeIsolated { self?.windowLost() }
        }
        alerts.onTap = { [weak self] in self?.reopenWindow() }
        translation.configure(from: settings.language, highFidelity: settings.highFidelity)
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

    /// Usually means another app opened its own Picture in Picture window: iOS allows only one.
    private func windowLost() {
        guard capturing, UIApplication.shared.applicationState != .active else { return }
        log.add("caption window lost, notifying")
        alerts.windowClosed(settings.interface)
    }

    private func reopenWindow() {
        Task {
            // PiP can only start once the app is fully in front.
            for _ in 0..<20 where UIApplication.shared.applicationState != .active {
                try? await Task.sleep(for: .milliseconds(100))
            }
            pip.open()
        }
    }

    private func startSpeech() {
        let previous = speechTask
        previous?.cancel()
        let language = settings.language
        let fast = settings.fastRecognition
        speechState = LocalText("准备中…", "Preparing…")
        speechTask = Task { [weak self, speech] in
            // Both runs share one engine, so the old one must be completely finished first.
            await previous?.value
            while !Task.isCancelled {
                do {
                    try await speech.run(language: language, fast: fast) { state in
                        Task { @MainActor in
                            self?.speechState = state
                            self?.log.add("speech: \(state.english)")
                        }
                    } onOutput: { output in
                        Task { @MainActor in self?.recognised(output, language: language) }
                    }
                } catch {
                    if Task.isCancelled { return }
                    self?.speechState = (error as? SpeechEngine.Failure)?.text
                        ?? LocalText(error.localizedDescription, error.localizedDescription)
                    self?.log.add("speech stopped: \(error)")
                    // Retrying cannot help when the device itself is not supported.
                    if case SpeechEngine.Failure.unavailable = error { return }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func recognised(_ output: SpeechEngine.Output, language: SpokenLanguage) {
        // A last result can still arrive just after switching language.
        guard language == settings.language else { return }
        counts.results += 1
        lastCaption = now
        speechLatency = output.latency
        guard let segment = store.apply(text: output.text, isFinal: output.isFinal) else { return }
        if segment.translatedRevision != segment.revision { translation.submit(segment) }
        render()
    }

    private func render() {
        let language = settings.language
        if store.segments.isEmpty && !receivingAudio {
            // Sample text, so size and font can be adjusted before anything plays.
            pip.show(source: language.sample, translation: language.other.sample, settings: settings)
            return
        }
        pip.show(
            source: store.recentSource(2, separator: language.separator),
            translation: store.recentTranslation(2, separator: language.other.separator),
            settings: settings)
    }

    private func settingsChanged(from old: CaptionSettings) {
        settings.save()
        let languageChanged = settings.language != old.language
        if languageChanged {
            log.add("spoken language: \(settings.language.rawValue)")
            store.clear()
        }
        if languageChanged || settings.fastRecognition != old.fastRecognition { startSpeech() }
        if languageChanged || settings.highFidelity != old.highFidelity {
            translation.configure(from: settings.language, highFidelity: settings.highFidelity)
            translationStatus = nil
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
            checkScreenRecording()
            updatePort()
            if receivingAudio && now - lastAudio > 2 { receivingAudio = false }
            if lastCaption > 0 && now - lastCaption > 10 {
                store.clear()
                lastCaption = 0
            }
            if ticks % 5 == 0 { render() } // keeps the PiP window fresh even without new text
            if ticks % 50 == 0 { logHeartbeat() }
        }
    }

    /// Tells "the broadcast never started" apart from "it started but the extension did not connect".
    private func checkScreenRecording() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let recorded = scene?.traitCollection.sceneCaptureState == .active
        guard recorded != screenRecorded else { return }
        screenRecorded = recorded
        log.add("screen recording: \(recorded ? "on" : "off")")
    }

    /// The extension tries to connect every second, so opening the port just after a broadcast starts is soon enough.
    /// The open window and the start button also count, in case iOS reports the recording late.
    private func updatePort() {
        // The direct capture does not use the port at all.
        let needed = !capturingDirectly
            && (pipActive || screenRecorded || linkConnected || now - startPressed < 120)
        guard needed != portOpen else { return }
        portOpen = needed
        if needed { receiver.start() } else { receiver.stop() }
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
            + " | \(settings.language.rawValue) speech \(seconds(speechLatency)) translation \(seconds(translationTime))")
    }
}
