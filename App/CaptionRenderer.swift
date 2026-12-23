import CaptionCore
import CoreMedia
import CoreVideo
import UIKit

/// Draws captions into video frames, because Picture in Picture can only show video.
final class CaptionRenderer {
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero

    func frame(english: String, chinese: String, settings: CaptionSettings) -> CMSampleBuffer? {
        let size = settings.shape.canvas
        guard let pixels = makePixelBuffer(size) else { return nil }

        CVPixelBufferLockBaseAddress(pixels, [])
        if let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixels),
            width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            // Core Graphics starts at the bottom left, UIKit text at the top left.
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            draw(english: english, chinese: chinese, size: size, fontSize: settings.fontSize)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])

        guard let format = try? CMVideoFormatDescription(imageBuffer: pixels) else { return nil }
        let timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        guard let sample = try? CMSampleBuffer(imageBuffer: pixels, formatDescription: format, sampleTiming: timing) else {
            return nil
        }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }

    private func draw(english: String, chinese: String, size: CGSize, fontSize: Double) {
        UIColor.black.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))

        let padding = 28.0
        let half = (size.height - padding * 3) / 2
        let box = CGRect(x: padding, y: padding, width: size.width - padding * 2, height: half)
        drawTail(english, in: box, font: .systemFont(ofSize: fontSize, weight: .medium), color: .white)
        drawTail(chinese, in: box.offsetBy(dx: 0, dy: half + padding),
                 font: .systemFont(ofSize: fontSize, weight: .semibold), color: .systemYellow)
    }

    private func drawTail(_ text: String, in box: CGRect, font: UIFont, color: UIColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let visible = TextTail.longestFitting(text) { candidate in
            let bounds = (candidate as NSString).boundingRect(
                with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                options: options, attributes: attributes, context: nil)
            return bounds.height <= box.height
        }
        (visible as NSString).draw(with: box, options: options, attributes: attributes, context: nil)
    }

    private func makePixelBuffer(_ size: CGSize) -> CVPixelBuffer? {
        if pool == nil || poolSize != size {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: Int(size.width),
                kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolSize = size
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
