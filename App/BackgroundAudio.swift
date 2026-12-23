import AVFoundation

/// Plays silence, mixed with other apps, so iOS keeps this app running while Twitch is in front.
@MainActor
final class BackgroundAudio {
    var onEvent: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var observers: [NSObjectProtocol] = []

    func start() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        observe()
        resume()
    }

    private func resume() {
        do {
            let session = AVAudioSession.sharedInstance()
            // .mixWithOthers is essential: without it, starting captions would pause Twitch.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if !engine.isRunning { try engine.start() }

            let silence = AVAudioPCMBuffer(
                pcmFormat: player.outputFormat(forBus: 0), frameCapacity: 44_100)!
            silence.frameLength = silence.frameCapacity // new buffers are zero-filled
            player.stop()
            player.scheduleBuffer(silence, at: nil, options: .loops)
            player.play()
            onEvent?("background audio running")
        } catch {
            onEvent?("background audio failed: \(error)")
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let ended = raw == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated {
                self?.onEvent?("audio interruption \(ended ? "ended" : "began")")
                if ended { self?.resume() }
            }
        })
        // Fired when headphones connect or disconnect. The engine stops itself first.
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
        })
    }
}
