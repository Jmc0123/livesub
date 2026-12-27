import AVFoundation
import CaptionCore
import os
import ReplayKit

/// Runs in its own process while the system screen broadcast is on.
/// It has a memory limit of roughly 50 MB, so it only converts audio and passes it on.
final class SampleHandler: RPBroadcastSampleHandler {
    private let sender = AudioSender()
    private let converter = MonoConverter()
    private var lastStatus = 0.0
    private var audioBuffers = 0
    private var loggedFormat = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        sender.onGiveUp = { [weak self] in
            // Another queue on purpose: finishing may call broadcastFinished, which waits for the sender's queue.
            DispatchQueue.main.async {
                self?.finishBroadcastWithError(NSError(domain: "LiveSub", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: // Both languages: the extension cannot read the app's settings.
                        "连不上 LiveSub，请先打开 LiveSub 再开始抓取。\nCould not reach LiveSub. Open LiveSub first, then start again."
                ]))
            }
        }
        sender.start()
        sender.send(.status("broadcast started"))
    }

    override func broadcastPaused() { sender.send(.status("broadcast paused")) }
    override func broadcastResumed() { sender.send(.status("broadcast resumed")) }

    override func broadcastFinished() {
        sender.send(.status("broadcast finished"))
        sender.stop()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Video frames and microphone audio are deliberately ignored.
        guard sampleBufferType == .audioApp else { return }
        audioBuffers += 1

        if !loggedFormat, let format = sampleBuffer.formatDescription {
            loggedFormat = true
            sender.send(.status("source audio: \(format.audioStreamBasicDescription.map { "\($0)" } ?? "unknown")"))
        }

        do {
            if let pcm = try converter.convert(sampleBuffer) {
                sender.send(.audio(uptimeNanos: DispatchTime.now().uptimeNanoseconds, pcm: pcm))
            }
        } catch {
            sendStatus("audio conversion failed: \(error)")
        }
        sendStatus("buffers \(audioBuffers), dropped \(sender.droppedPackets), memory left \(os_proc_available_memory() / 1_048_576) MB")
    }

    /// At most one status message every five seconds.
    private func sendStatus(_ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastStatus >= 5 else { return }
        lastStatus = now
        sender.send(.status(text))
    }
}
