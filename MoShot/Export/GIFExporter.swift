import Accelerate
import AVFoundation
import CoreVideo
import Foundation

enum ExportError: LocalizedError {
    case noVideoTrack
    case readFailed(String)
    case writeFailed(String)
    case emptyRecording
    /// The system's encoder stopped taking frames or never closed the file.
    case encoderStalled

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: "The recording has no video track."
        case .readFailed(let detail): "Could not read the recording: \(detail)"
        case .writeFailed(let detail): "Could not write the file: \(detail)"
        case .emptyRecording: "The recording has no frames."
        case .encoderStalled: L10n.encoderStalled
        }
    }
}

/// Turns a master recording into a GIF.
enum GIFExporter {
    /// - Returns: the size of the GIF in bytes.
    @concurrent
    static func export(
        masterURL: URL,
        spec: GIFExportSpec,
        to outputURL: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Int64 {
        let asset = AVURLAsset(url: masterURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let duration = try await asset.load(.duration).seconds
        guard duration > 0 else { throw ExportError.emptyRecording }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw ExportError.readFailed(reader.error?.localizedDescription ?? "unknown")
        }

        let encoder = try GIFEncoder(
            url: outputURL,
            width: spec.size.width,
            height: spec.size.height,
            maxColors: spec.maxColors
        )
        let scaler = FrameScaler(width: spec.size.width, height: spec.size.height)

        // Source frames are snapped to a grid of 1/fps ticks; the last frame in a tick wins.
        // A static screen produces no source frames, so quiet stretches cost nothing.
        var held: (buffer: CVPixelBuffer, tick: Int)?
        var lastPercent = -1

        func flush(_ frame: (buffer: CVPixelBuffer, tick: Int)) throws {
            try scaler.withScaledPixels(frame.buffer) { pixels, bytesPerRow in
                try encoder.addFrame(pixels: pixels, bytesPerRow: bytesPerRow, time: Double(frame.tick) / spec.fps)
            }
        }

        do {
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
                let time = max(0, CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                let tick = Int((time * spec.fps).rounded())
                if let previous = held, tick > previous.tick {
                    try flush(previous)
                }
                held = (buffer, tick)

                let percent = Int(min(time / duration, 1) * 100)
                if percent != lastPercent {
                    lastPercent = percent
                    progress(Double(percent) / 100)
                }
            }
            if reader.status == .failed {
                throw ExportError.readFailed(reader.error?.localizedDescription ?? "unknown")
            }
            if let last = held {
                try flush(last)
            }
            guard encoder.frameCount > 0 else { throw ExportError.emptyRecording }
            let bytes = try encoder.finish(endTime: max(duration, Double(held?.tick ?? 0) / spec.fps))
            progress(1)
            return bytes
        } catch {
            reader.cancelReading()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }
}

/// Resamples BGRA pixel buffers to a fixed size.
final class FrameScaler {
    let width: Int
    let height: Int
    private let storage: UnsafeMutableRawPointer

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        storage = .allocate(byteCount: width * height * 4, alignment: 64)
    }

    deinit {
        storage.deallocate()
    }

    /// Calls `body` with BGRA rows of exactly `width` x `height`.
    func withScaledPixels<Result>(
        _ buffer: CVPixelBuffer,
        _ body: (UnsafeRawPointer, Int) throws -> Result
    ) throws -> Result {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else {
            throw ExportError.readFailed("pixel buffer has no base address")
        }
        let sourceWidth = CVPixelBufferGetWidth(buffer)
        let sourceHeight = CVPixelBufferGetHeight(buffer)
        let sourceRowBytes = CVPixelBufferGetBytesPerRow(buffer)

        if sourceWidth == width, sourceHeight == height {
            return try body(UnsafeRawPointer(base), sourceRowBytes)
        }

        var source = vImage_Buffer(
            data: base,
            height: vImagePixelCount(sourceHeight),
            width: vImagePixelCount(sourceWidth),
            rowBytes: sourceRowBytes
        )
        var destination = vImage_Buffer(
            data: storage,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: width * 4
        )
        let status = vImageScale_ARGB8888(&source, &destination, nil, vImage_Flags(kvImageHighQualityResampling))
        guard status == kvImageNoError else {
            throw ExportError.readFailed("scaling failed (\(status))")
        }
        return try body(UnsafeRawPointer(storage), width * 4)
    }
}
