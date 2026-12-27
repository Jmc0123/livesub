import AVFoundation
import AVKit
import UIKit

/// The view that Picture in Picture is attached to. It must stay on screen until PiP starts.
final class CaptionLayerView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
}

/// Used on the main thread only.
final class CaptionPiP: NSObject {
    let view = CaptionLayerView()
    var onEvent: ((String) -> Void)?
    var onActiveChange: ((Bool) -> Void)?
    /// PiP closed although nobody tapped a close or return button in this app.
    var onLost: (() -> Void)?

    private let renderer = CaptionRenderer()
    private var controller: AVPictureInPictureController?
    private var paused = false
    private var closingOnPurpose = false

    override init() {
        super.init()
        view.backgroundColor = .black
        view.displayLayer.videoGravity = .resizeAspect
    }

    /// Call after the audio session is active, otherwise PiP may report that it is not possible.
    func prepare() {
        guard controller == nil else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            onEvent?("PiP is not supported on this device")
            return
        }
        let controller = AVPictureInPictureController(contentSource: .init(
            sampleBufferDisplayLayer: view.displayLayer, playbackDelegate: self))
        controller.delegate = self
        // Leaving the app must not open the window. It opens only when the user taps the button.
        controller.canStartPictureInPictureAutomaticallyFromInline = false
        controller.requiresLinearPlayback = true // hides the skip buttons
        self.controller = controller
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            closingOnPurpose = true
            controller.stopPictureInPicture()
        } else {
            open()
        }
    }

    func open() {
        guard let controller, !controller.isPictureInPictureActive else { return }
        onEvent?("PiP start requested, possible: \(controller.isPictureInPicturePossible)")
        controller.startPictureInPicture()
    }

    func show(source: String, translation: String, settings: CaptionSettings) {
        // The layer must not paint anything itself, or a clear frame would still look black.
        view.backgroundColor = settings.clearBackground ? .clear : .black
        view.isOpaque = !settings.clearBackground
        guard !paused, let frame = renderer.frame(
            source: source, translation: translation, settings: settings) else { return }
        let output = view.displayLayer.sampleBufferRenderer
        if output.status == .failed || output.requiresFlushToResumeDecoding {
            onEvent?("display layer flushed: \(output.error?.localizedDescription ?? "resume needed")")
            output.flush()
        }
        output.enqueue(frame)
    }
}

extension CaptionPiP: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        closingOnPurpose = false
        onEvent?("PiP started")
        onActiveChange?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onEvent?("PiP stopped, on purpose: \(closingOnPurpose)")
        onActiveChange?(false)
        if !closingOnPurpose { onLost?() }
        closingOnPurpose = false
    }

    /// Called when the user taps the "return to app" button on the PiP window.
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        closingOnPurpose = true
        completionHandler(true)
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
    ) {
        onEvent?("PiP failed: \(error)")
        onActiveChange?(false)
    }
}

extension CaptionPiP: AVPictureInPictureSampleBufferPlaybackDelegate {
    /// The PiP play/pause button freezes the captions.
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        paused = !playing
        controller.invalidatePlaybackState()
    }

    /// An infinite range makes the system treat this as a live stream.
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        paused
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
        onEvent?("PiP size \(newRenderSize.width)x\(newRenderSize.height)")
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval skipInterval: CMTime,
        completion completionHandler: @escaping @Sendable () -> Void
    ) {
        completionHandler()
    }
}
