import CaptionCore
import CoreMedia
import CoreVideo
import UIKit

/// Draws captions into video frames, because Picture in Picture can only show video.
final class CaptionRenderer {
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero

    func frame(source: String, translation: String, settings: CaptionSettings) -> CMSampleBuffer? {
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
            draw(source: source, translation: translation, size: size, settings: settings)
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

    private func draw(source: String, translation: String, size: CGSize, settings: CaptionSettings) {
        // UIRectFill replaces the old pixels, also with a clear colour. Frames are reused, so this is needed.
        (settings.clearBackground ? UIColor.clear : UIColor.black).setFill()
        UIRectFill(CGRect(origin: .zero, size: size))

        let padding = settings.shape.padding
        let half = (size.height - padding * 3) / 2
        let side = settings.shape.sidePadding
        let box = CGRect(x: side, y: padding, width: size.width - side * 2, height: half)
        drawTail(source, in: box, fontSize: settings.fontSize, weight: .medium, color: .white,
                 outlined: settings.clearBackground)
        drawTail(translation, in: box.offsetBy(dx: 0, dy: half + padding),
                 fontSize: settings.fontSize, weight: .semibold, color: .systemYellow,
                 outlined: settings.clearBackground)
    }

    /// The largest font up to `size` whose single line fits the box. Without this, a large setting in a
    /// low window would leave no room for any text.
    private func font(size: Double, weight: UIFont.Weight, height: Double) -> UIFont {
        var size = size
        while size > 12 {
            let font = UIFont.systemFont(ofSize: size, weight: weight)
            // Mixed sample: Chinese characters use a fallback font with taller lines.
            if ("Ag国" as NSString).size(withAttributes: [.font: font]).height <= height { return font }
            size -= 2
        }
        return .systemFont(ofSize: size, weight: weight)
    }

    private func drawTail(
        _ text: String, in box: CGRect, fontSize: Double, weight: UIFont.Weight, color: UIColor, outlined: Bool
    ) {
        let font = font(size: fontSize, weight: weight, height: box.height)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let visible = TextTail.longestFitting(text) { candidate in
            let bounds = (candidate as NSString).boundingRect(
                with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                options: options, attributes: attributes, context: nil)
            return bounds.height <= box.height
        }
        if outlined {
            // A black edge keeps the text readable on a bright picture. Drawn first, so the letters stay full size.
            let edge = attributes.merging([.strokeColor: UIColor.black, .strokeWidth: 16]) { $1 }
            (visible as NSString).draw(with: box, options: options, attributes: edge, context: nil)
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
