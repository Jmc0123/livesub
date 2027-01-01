import CaptionCore
import CoreMedia
import Foundation

/// Gets the device's sound inside this app, without the broadcast extension and its countdown. Needs iOS 27.
protocol DirectCapture: AnyObject {
    var isAvailable: Bool { get }
    /// All of these are called on a private queue.
    var onAudio: (@Sendable (Data) -> Void)? { get set }
    var onRunningChange: (@Sendable (Bool) -> Void)? { get set }
    /// The text is for the log. The code is set only when something went wrong.
    var onEvent: (@Sendable (String, _ errorCode: Int?) -> Void)? { get set }
    /// The user closed the system dialog without choosing anything.
    var onCancel: (@Sendable () -> Void)? { get set }
    func start()
    func stop()
}

func makeDirectCapture() -> (any DirectCapture)? {
    // The simulator SDK does not contain ScreenCaptureKit.
    #if canImport(ScreenCaptureKit)
    if #available(iOS 27.0, *) { return ScreenAudioCapture() }
    #endif
    return nil
}

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit

@available(iOS 27.0, *)
final class ScreenAudioCapture: NSObject, DirectCapture, @unchecked Sendable {
    var onAudio: (@Sendable (Data) -> Void)?
    var onRunningChange: (@Sendable (Bool) -> Void)?
    var onEvent: (@Sendable (String, Int?) -> Void)?
    var onCancel: (@Sendable () -> Void)?

    // All mutable state below is only touched on this queue.
    private let queue = DispatchQueue(label: "livesub.direct", qos: .userInitiated)
    private let converter = MonoConverter()
    private var stream: SCStream?
    private var chosenAt: TimeInterval?
    private var observing = false
    private var loggedConversionError = false

    var isAvailable: Bool { SCContentSharingPicker.shared.isAvailable }

    /// Shows the system's own sharing dialog. iOS offers no way to start without it.
    func start() {
        queue.async {
            if !self.observing {
                self.observing = true
                SCContentSharingPicker.shared.add(self)
            }
            DispatchQueue.main.async {
                let picker = SCContentSharingPicker.shared
                var configuration = SCContentSharingPickerConfiguration()
                configuration.showsMicrophoneControl = false
                picker.defaultConfiguration = configuration
                picker.isActive = true
                picker.present(using: .display)
                self.onEvent?("direct capture: dialog requested", nil)
            }
        }
    }

    func stop() {
        queue.async {
            guard let stream = self.stream else { return }
            stream.stopCapture { [weak self] _ in self?.ended(stream, message: "stopped in the app", code: nil) }
        }
    }

    private func begin(_ filter: SCContentFilter) {
        // Sound only: no output is added for the picture, so no frame ever reaches this app.
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = true
        // Videos played inside LiveSub need captions too. Its own background sound is silent.
        configuration.excludesCurrentProcessAudio = false
        configuration.sampleRate = 48_000
        configuration.channelCount = 1

        if let old = stream {
            stream = nil // its late callbacks are ignored from here on
            old.stopCapture { _ in }
        }
        let new = SCStream(filter: filter, configuration: configuration, delegate: self)
        stream = new
        chosenAt = ProcessInfo.processInfo.systemUptime
        loggedConversionError = false
        do {
            try new.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        } catch {
            ended(new, message: "no audio output: \(error)", code: (error as NSError).code)
            return
        }
        new.startCapture { [weak self] error in
            guard let self else { return }
            if let error {
                self.ended(new, message: "could not start: \(error)", code: (error as NSError).code)
            } else {
                self.queue.async {
                    guard self.stream === new else { return }
                    self.onEvent?("direct capture: started", nil)
                    self.onRunningChange?(true)
                }
            }
        }
    }

    /// An active picker stays available in the system's own controls, so it is switched off when not needed.
    private func closeDialog() {
        DispatchQueue.main.async { SCContentSharingPicker.shared.isActive = false }
    }

    private func ended(_ ended: SCStream, message: String, code: Int?) {
        queue.async {
            guard self.stream === ended else { return }
            self.stream = nil
            self.closeDialog()
            self.onEvent?("direct capture: \(message)", code)
            self.onRunningChange?(false)
        }
    }
}

@available(iOS 27.0, *)
extension ScreenAudioCapture: SCContentSharingPickerObserver {
    func contentSharingPicker(
        _ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?
    ) {
        queue.async { self.begin(filter) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        closeDialog()
        onEvent?("direct capture: dialog cancelled", nil)
        onCancel?()
    }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        closeDialog()
        onEvent?("direct capture: dialog failed: \(error)", (error as NSError).code)
    }
}

@available(iOS 27.0, *)
extension ScreenAudioCapture: SCStreamDelegate, SCStreamOutput {
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let code = (error as NSError).code
        // Stopping from the status bar or Control Center is not a problem.
        let onPurpose = code == SCStreamError.Code.userStopped.rawValue
        ended(stream, message: "stopped: \(error)", code: onPurpose ? nil : code)
    }

    /// Runs on `queue`.
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, stream === self.stream else { return }
        if let chosenAt {
            self.chosenAt = nil
            // Shows whether this way really is faster than the three-second countdown.
            let wait = ProcessInfo.processInfo.systemUptime - chosenAt
            onEvent?("direct capture: first audio after \(String(format: "%.2f", wait)) s", nil)
        }
        do {
            if let pcm = try converter.convert(sampleBuffer) { onAudio?(pcm) }
        } catch {
            guard !loggedConversionError else { return }
            loggedConversionError = true
            onEvent?("direct capture: audio conversion failed: \(error)", nil)
        }
    }
}
#endif
