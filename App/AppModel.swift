import CaptionCore
import Foundation
import FoundationModels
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
    /// High-quality translation runs on Apple Intelligence.
    let hasAppleIntelligence: Bool = {
        if case .unavailable(.deviceNotEligible) = SystemLanguageModel.default.availability { return false }
        return true
    }()
    /// The system is recording the screen, whether or not our extension has connected.
    private(set) var screenRecorded = false
    /// Another app holds the port, so audio could be going there.
    private(set) var portTaken = false
    private(set) var pipActive = false
    /// What the captions say now, for the page inside the app.
    private(set) var caption = (source: "", translation: "")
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
    @ObservationIgnored private var starting = false
    @ObservationIgnored private var watching = false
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
        if !hasAppleIntelligence { settings.highFidelity = false }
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
        // Simulators lack the iOS 27 capture. The pictures in the guide should show it.
        if environment["GUIDE"] != nil { canCaptureDirectly = true }
        if environment["ENGLISH"] != nil { settings.interface = .english }
        if environment["TRANSLATION_ONLY"] != nil { settings.translationOnly = true }
        if let kind = environment["RECOGNITION"].flatMap(CaptionSettings.Recognition.init) { settings.recognition = kind }
        if environment["OPEN_WINDOW"] != nil {
            try? await Task.sleep(for: .seconds(2))
            pip.open()
        }
        if environment["PRESS_START"] != nil {
            try? await Task.sleep(for: .seconds(1))
            await start()
        }
        #endif
    }

    /// The one main button: opens the window and captures, or stops both.
    func toggleCaptions() {
        if capturing && (pipActive || !pip.isSupported) {
            stop()
        } else {
            Task { await start() }
        }
    }

    /// That page shows the captions itself, so the floating window would only repeat them.
    func watchOpened() {
        watching = true
        pip.close()
    }

    func watchClosed() {
        watching = false
        render()
    }

    /// For the page inside the app, which shows the captions itself.
    func toggleCapture() {
        if capturing { stop() } else { Task { await start(openWindow: false) } }
    }

    /// Starts whatever is not running yet, so it also brings back a window that another app closed.
    private func start(openWindow: Bool = true) async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        directProblem = nil
        if openWindow && pip.isSupported && !pipActive {
            pip.open()
            // The window can only open while this app is in front, so the system dialog has to wait for it.
            for _ in 0..<40 where !pipActive { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !capturing else { return }
        if canCaptureDirectly {
            direct?.start()
        } else {
            startPressed = now
            starter.press()
        }
    }

    private func stop() {
        pip.close()
        if capturingDirectly {
            direct?.stop()
        } else {
            starter.press() // iOS only lets the user stop a broadcast, in its own dialog
        }
    }

    /// Coming back to the app is a good moment to correct an earlier wrong answer.
    func becameActive() {
        guard launched, translationStatus == .supported else { return }
        Task { await refreshTranslationStatus() }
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

    // MARK: - Private

    private func connectParts() {
        let addLog: @Sendable (String) -> Void = { [weak self] message in
            Task { @MainActor in self?.log.addFromLink(message) }
        }
        receiver.onEvent = addLog
        receiver.onConnectedChange = { [weak self] connected in
            Task { @MainActor in
                self?.linkConnected = connected
                if connected { self?.alerts.requestPermission() }
            }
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
                if let errorCode {
                    self?.directProblem = errorCode
                    self?.pip.close()
                }
            }
        }
        direct?.onRunningChange = { [weak self] running in
            Task { @MainActor in
                self?.capturingDirectly = running
                // Asked only now: earlier, this dialog could get in the way of the window or the capture.
                if running { self?.alerts.requestPermission() }
            }
        }
        direct?.onCancel = { [weak self] in
            Task { @MainActor in self?.pip.close() }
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
            if translationStatus != .installed { translationStatus = .installed }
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
        let recognition = settings.recognition
        let words = language == .english ? Vocabulary.words(custom: settings.customWords) : []
        speechState = LocalText("准备中…", "Preparing…")
        speechTask = Task { [weak self, speech] in
            // Both runs share one engine, so the old one must be completely finished first.
            await previous?.value
            while !Task.isCancelled {
                do {
                    try await speech.run(language: language, recognition: recognition, words: words) { state in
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
            show(source: language.sample, translation: language.other.sample)
            return
        }
        show(
            source: store.recentSource(2, separator: language.separator),
            translation: store.recentTranslation(2, separator: language.other.separator))
    }

    private func show(source: String, translation: String) {
        if caption != (source, translation) { caption = (source, translation) }
        // Nobody sees the window then, and drawing it takes time away from the video.
        if watching && !pipActive { return }
        pip.show(source: source, translation: translation, settings: settings)
    }

    private func settingsChanged(from old: CaptionSettings) {
        settings.save()
        let languageChanged = settings.language != old.language
        if languageChanged {
            log.add("spoken language: \(settings.language.rawValue)")
            store.clear()
        }
        let wordsChanged = settings.recognition == .vocabulary && settings.customWords != old.customWords
        if settings.recognition != old.recognition { log.add("recognition: \(settings.recognition.rawValue)") }
        if languageChanged || settings.recognition != old.recognition || wordsChanged { startSpeech() }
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
            + " | \(settings.language.rawValue) \(settings.recognition.rawValue) speech \(seconds(speechLatency)) translation \(seconds(translationTime))")
    }
}
