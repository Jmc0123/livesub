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

    private let renderer = CaptionRenderer()
    private var controller: AVPictureInPictureController?
    private var paused = false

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
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.requiresLinearPlayback = true // hides the skip buttons
        self.controller = controller
    }

    func toggle() {
        guard let controller else { return }
        if controller.isPictureInPictureActive {
            controller.stopPictureInPicture()
        } else {
            onEvent?("PiP start requested, possible: \(controller.isPictureInPicturePossible)")
            controller.startPictureInPicture()
        }
    }

    func show(english: String, chinese: String, settings: CaptionSettings) {
        guard !paused, let frame = renderer.frame(english: english, chinese: chinese, settings: settings) else { return }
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
        onEvent?("PiP started")
        onActiveChange?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        onEvent?("PiP stopped")
        onActiveChange?(false)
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
