import CoreGraphics
import Foundation

enum OutputFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case gif
    case mp4

    var id: String { rawValue }
    var fileExtension: String { rawValue }
    var label: String { self == .gif ? "GIF" : "MP4" }
}

enum GIFPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case small
    case standard
    case high

    var id: String { rawValue }

    var fps: Double {
        switch self {
        case .small: 10
        case .standard: 15
        case .high: 20
        }
    }

    /// Longest side in pixels; `nil` keeps the selection's 1x size.
    var maxLongSide: Int? {
        switch self {
        case .small: 480
        case .standard: 720
        case .high: nil
        }
    }

    var maxColors: Int {
        switch self {
        case .small: 128
        case .standard, .high: 256
        }
    }
}

enum VideoPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case standard
    case high

    var id: String { rawValue }

    var fps: Double {
        switch self {
        case .standard: 30
        case .high: 60
        }
    }
}

struct PixelSize: Equatable, Hashable, Codable, Sendable {
    var width: Int
    var height: Int
}

/// The high-quality recording every export is derived from.
struct MasterRecording: Equatable, Identifiable, Sendable {
    let id: UUID
    let url: URL
    /// Size of the selection in points.
    let pointSize: CGSize
    /// Size of the encoded video in pixels.
    let pixelSize: PixelSize
    let duration: TimeInterval
    let hasAudio: Bool
    let createdAt: Date
}

struct GIFExportSpec: Equatable, Sendable {
    var fps: Double
    var size: PixelSize
    var maxColors: Int
}

struct VideoExportSpec: Equatable, Sendable {
    var fps: Double
    var size: PixelSize
    var bitrate: Int
}

enum ExportSizing {
    /// H.264 hardware encoders are only guaranteed up to 4096 x 2304.
    static let maxMasterWidth = 4096
    static let maxMasterHeight = 2304

    static func masterPixelSize(pointSize: CGSize, scale: CGFloat) -> PixelSize {
        let width = Double(pointSize.width * scale)
        let height = Double(pointSize.height * scale)
        let fit = min(1, Double(maxMasterWidth) / max(width, 1), Double(maxMasterHeight) / max(height, 1))
        return PixelSize(width: even(width * fit), height: even(height * fit))
    }

    static func gifSpec(preset: GIFPreset, pointSize: CGSize, masterSize: PixelSize) -> GIFExportSpec {
        // GIFs start from the 1x point size; a 2x GIF is four times the data for little gain in chat.
        var width = min(Double(pointSize.width), Double(masterSize.width))
        var height = min(Double(pointSize.height), Double(masterSize.height))
        if let limit = preset.maxLongSide {
            let factor = min(1, Double(limit) / max(width, height, 1))
            width *= factor
            height *= factor
        }
        let size = PixelSize(width: max(2, Int(width.rounded())), height: max(2, Int(height.rounded())))
        return GIFExportSpec(fps: preset.fps, size: size, maxColors: preset.maxColors)
    }

    static func videoSpec(preset: VideoPreset, pointSize: CGSize, masterSize: PixelSize) -> VideoExportSpec {
        let size: PixelSize
        switch preset {
        case .standard:
            size = PixelSize(
                width: min(even(Double(pointSize.width)), masterSize.width),
                height: min(even(Double(pointSize.height)), masterSize.height)
            )
        case .high:
            size = masterSize
        }
        let raw = Double(size.width * size.height) * preset.fps * 0.04
        let bitrate = Int(min(max(raw, 1_000_000), 20_000_000))
        return VideoExportSpec(fps: preset.fps, size: size, bitrate: bitrate)
    }

    /// One step down for a GIF that came out over budget: frame rate first, then size if it is far over.
    static func downgraded(_ spec: GIFExportSpec, overshoot: Double) -> GIFExportSpec {
        var next = spec
        next.fps = max(5, (spec.fps * 2 / 3).rounded())
        if overshoot > 1.5 {
            next.size = PixelSize(
                width: max(2, Int((Double(spec.size.width) * 0.75).rounded())),
                height: max(2, Int((Double(spec.size.height) * 0.75).rounded()))
            )
        }
        return next
    }

    private static func even(_ value: Double) -> Int {
        max(2, Int(value.rounded(.down)) / 2 * 2)
    }
}

/// A value the compiler cannot prove is safe to pass between threads, but which this code
/// only ever touches from one place at a time.
struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
