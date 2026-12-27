import AVFoundation
import CaptionCore

/// Converts whatever ReplayKit or ScreenCaptureKit delivers (often 44.1 kHz stereo, sometimes big-endian)
/// into mono 16 kHz Int16.
final class MonoConverter {
    enum Failure: Error { case noFormat, noBuffer, copy(OSStatus) }

    private let output = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: LinkConfig.sampleRate, channels: 1, interleaved: true)!
    private var input: AVAudioFormat?
    private var converter: AVAudioConverter?

    func convert(_ sampleBuffer: CMSampleBuffer) throws -> Data? {
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frames > 0 else { return nil }
        guard let description = sampleBuffer.formatDescription else { throw Failure.noFormat }
        let format = AVAudioFormat(cmAudioFormatDescription: description)

        // The format can change mid-broadcast, for example when headphones connect.
        if format != input {
            input = format
            converter = AVAudioConverter(from: format, to: output)
            // Without this only the left channel would be kept.
            converter?.downmix = true
        }
        guard let converter else { throw Failure.noFormat }

        guard let source = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { throw Failure.noBuffer }
        source.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: source.mutableAudioBufferList)
        guard status == noErr else { throw Failure.copy(status) }

        let capacity = AVAudioFrameCount(Double(frames) * output.sampleRate / format.sampleRate) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { throw Failure.noBuffer }

        var supplied = false
        var conversionError: NSError?
        converter.convert(to: result, error: &conversionError) { _, inputStatus in
            // .noDataNow (not .endOfStream) keeps the resampler state for the next buffer.
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return source
        }
        if let conversionError { throw conversionError }
        guard result.frameLength > 0, let samples = result.int16ChannelData else { return nil }
        return Data(bytes: samples[0], count: Int(result.frameLength) * 2)
    }
}
