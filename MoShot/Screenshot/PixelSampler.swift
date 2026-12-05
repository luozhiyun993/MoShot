import CoreGraphics
import Foundation

/// The pixels around the pointer, for the magnifier.
struct PixelSample {
    /// `PixelSampler.count` pixels on each side, centred on the pointer.
    var image: CGImage
    var red: Int
    var green: Int
    var blue: Int

    var color: CGColor {
        CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    func colorText(hex: Bool) -> String {
        hex ? String(format: "#%02X%02X%02X", red, green, blue) : "\(red), \(green), \(blue)"
    }
}

/// Reads small squares of pixels out of a frozen screen image.
@MainActor
final class PixelSampler {
    /// Pixels shown on each side of the magnifier.
    static let count = 9
    /// Size of one magnified pixel in points.
    static let cell: CGFloat = 12

    private let image: CGImage
    /// Pixels per point of `image`.
    private let scale: CGFloat
    private let context: CGContext

    init?(image: CGImage, scale: CGFloat) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Self.count, height: Self.count, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        self.image = image
        self.scale = scale
        self.context = context
        context.interpolationQuality = .none
    }

    /// - Parameter point: in points, origin at the top-left of the screen.
    func sample(at point: CGPoint) -> PixelSample? {
        let count = Self.count
        let half = count / 2
        let pixelX = min(max(Int(point.x * scale), 0), image.width - 1)
        let pixelY = min(max(Int(point.y * scale), 0), image.height - 1)
        let wanted = CGRect(x: pixelX - half, y: pixelY - half, width: count, height: count)
        let available = wanted.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !available.isNull, let piece = image.cropping(to: available) else { return nil }

        // Pixels beyond the edge of the screen stay black.
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: count, height: count))
        let fromTop = available.minY - wanted.minY
        context.draw(piece, in: CGRect(
            x: available.minX - wanted.minX,
            y: CGFloat(count) - fromTop - available.height,
            width: available.width,
            height: available.height
        ))
        guard let data = context.data, let result = context.makeImage() else { return nil }
        // The bitmap's first row is the top row.
        let offset = half * context.bytesPerRow + half * 4
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return PixelSample(image: result, red: Int(bytes[offset]), green: Int(bytes[offset + 1]), blue: Int(bytes[offset + 2]))
    }
}
