import AVFoundation
import CaptionCore
import Foundation
import Speech

/// On-device speech recognition fed with external audio.
final class SpeechEngine: @unchecked Sendable {
    struct Output: Sendable {
        let text: String
        let isFinal: Bool
        /// Seconds from the sound being captured to this result.
        let latency: Double?
    }

    enum Failure: Error {
        case unavailable, unsupportedLocale, noAudioFormat

        var text: LocalText {
            switch self {
            case .unavailable: LocalText("这台设备不支持 Apple 的本地语音识别", "This device does not support Apple's on-device speech recognition")
            case .unsupportedLocale: LocalText("这台设备不支持识别这种语言", "This device cannot recognise this language")
            case .noAudioFormat: LocalText("语音模型还没准备好", "The speech model is not ready yet")
            }
        }
    }

    private let sourceFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: LinkConfig.sampleRate, channels: 1, interleaved: true)!

    // Audio arrives on the network queue while results arrive elsewhere, hence the lock.
    private let lock = NSLock()
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var clock = StreamClock()
    private var lastAudio = 0.0
    private var filledSilence = 0.0

    /// Runs until cancelled or until the recogniser fails.
    func run(
        language: SpokenLanguage,
        recognition: CaptionSettings.Recognition,
        words: [String],
        onState: @escaping @Sendable (LocalText) -> Void,
        onOutput: @escaping @Sendable (Output) -> Void
    ) async throws {
        if recognition == .vocabulary {
            // Apple's newer SpeechTranscriber ignores word lists. Only the dictation model uses them.
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.speechLocale) else {
                throw Failure.unsupportedLocale
            }
            let transcriber = DictationTranscriber(
                locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                reportingOptions: [.volatileResults], attributeOptions: [])
            try await transcribe(
                with: transcriber, results: transcriber.results, words: words, language: language,
                onState: onState, onOutput: onOutput, text: { $0.text })
        } else {
            guard SpeechTranscriber.isAvailable else { throw Failure.unavailable }
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.speechLocale) else {
                throw Failure.unsupportedLocale
            }
            let transcriber = SpeechTranscriber(
                locale: locale,
                transcriptionOptions: [],
                reportingOptions: recognition == .fast ? [.volatileResults, .fastResults] : [.volatileResults],
                attributeOptions: [])
            try await transcribe(
                with: transcriber, results: transcriber.results, words: [], language: language,
                onState: onState, onOutput: onOutput, text: { $0.text })
        }
    }

    private func transcribe<Results: AsyncSequence & Sendable>(
        with module: any SpeechModule,
        results: Results,
        words: [String],
        language: SpokenLanguage,
        onState: @escaping @Sendable (LocalText) -> Void,
        onOutput: @escaping @Sendable (Output) -> Void,
        text: (Results.Element) -> AttributedString
    ) async throws where Results.Element: SpeechModuleResult {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            onState(LocalText("正在下载\(language.label.chinese)语音模型…", "Downloading \(language.label.english) speech model…"))
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw Failure.noAudioFormat
        }

        let analyzer = SpeechAnalyzer(
            modules: [module],
            options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings = [.general: words]
            try await analyzer.setContext(context)
        }
        // Bounded, so a stalled recogniser cannot use up all memory.
        let (stream, continuation) = AsyncStream.makeStream(
            of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(500))

        try await analyzer.start(inputSequence: stream)
        open(continuation, format: format)
        defer { close() }
        onState(LocalText("识别已就绪", "Ready"))

        try await withTaskCancellationHandler {
            for try await result in results {
                let now = ProcessInfo.processInfo.systemUptime
                onOutput(Output(
                    text: String(text(result).characters),
                    isFinal: result.isFinal,
                    latency: latency(at: result.range.end.seconds, now: now)))
            }
        } onCancel: {
            continuation.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    func feed(pcm: Data, uptimeNanos: UInt64) {
        lock.withLock {
            lastAudio = ProcessInfo.processInfo.systemUptime
            filledSilence = 0
            push(pcm, capturedAt: Double(uptimeNanos) / 1e9)
        }
    }

    /// Some apps send nothing at all while paused. A little silence lets the recogniser finish its phrase.
    func fillSilenceIfIdle() {
        lock.withLock {
            guard lastAudio > 0, filledSilence < 1.5,
                  ProcessInfo.processInfo.systemUptime - lastAudio > 0.6 else { return }
            let seconds = 0.3
            filledSilence += seconds
            push(Data(count: Int(LinkConfig.sampleRate * seconds) * 2), capturedAt: nil)
        }
    }

    // MARK: - Private

    private func open(_ continuation: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) {
        lock.withLock {
            input = continuation
            targetFormat = format
            converter = format == sourceFormat ? nil : AVAudioConverter(from: sourceFormat, to: format)
            clock = StreamClock()
        }
    }

    private func close() {
        lock.withLock {
            input?.finish()
            input = nil
        }
    }

    private func latency(at time: Double, now: Double) -> Double? {
        lock.withLock { clock.latency(ofStreamTime: time, now: now) }
    }

    /// Caller must hold the lock.
    private func push(_ pcm: Data, capturedAt uptime: Double?) {
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard let input, frames > 0,
              let source = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frames),
              let samples = source.int16ChannelData else { return }
        source.frameLength = frames
        pcm.withUnsafeBytes { bytes in
            UnsafeMutableRawPointer(samples[0]).copyMemory(from: bytes.baseAddress!, byteCount: Int(frames) * 2)
        }
        guard let buffer = convert(source) else { return }
        input.yield(AnalyzerInput(buffer: buffer))
        clock.advance(seconds: Double(frames) / LinkConfig.sampleRate, capturedAt: uptime)
    }

    private func convert(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter, let targetFormat else { return source }
        let capacity = AVAudioFrameCount(
            Double(source.frameLength) * targetFormat.sampleRate / sourceFormat.sampleRate) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return nil }
        var supplied = false
        converter.convert(to: result, error: nil) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return source
        }
        return result.frameLength > 0 ? result : nil
    }
}
