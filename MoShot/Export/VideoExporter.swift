import AVFoundation
import Foundation

/// Turns a master recording into a shareable H.264 MP4: resized, frame-rate limited,
/// and with every audio track mixed down to one.
enum VideoExporter {
    /// - Returns: the size of the MP4 in bytes.
    @concurrent
    static func export(
        masterURL: URL,
        spec: VideoExportSpec,
        to outputURL: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Int64 {
        let asset = AVURLAsset(url: masterURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let duration = try await asset.load(.duration)
        guard duration.seconds > 0 else { throw ExportError.emptyRecording }

        try? FileManager.default.removeItem(at: outputURL)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
        )
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        if !audioTracks.isEmpty {
            let mix = AVAssetReaderAudioMixOutput(
                audioTracks: audioTracks,
                audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]
            )
            mix.alwaysCopiesSampleData = false
            reader.add(mix)
            audioOutput = mix
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: spec.size.width,
                AVVideoHeightKey: spec.size.height,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: spec.bitrate,
                    AVVideoExpectedSourceFrameRateKey: spec.fps,
                    AVVideoMaxKeyFrameIntervalDurationKey: 2,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
        )
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: 2,
                    AVEncoderBitRateKey: 128_000,
                ]
            )
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        }

        guard reader.startReading() else {
            throw ExportError.readFailed(reader.error?.localizedDescription ?? "unknown")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw ExportError.writeFailed(writer.error?.localizedDescription ?? "unknown")
        }
        writer.startSession(atSourceTime: .zero)

        let minimumGap = 1 / spec.fps * 0.98
        var lastKept = CMTime.invalid
        var skipped: CMSampleBuffer?
        var lastPercent = -1

        var tracks = [EncoderFeed.Track(input: videoInput) {
            guard let sample = videoOutput.copyNextSampleBuffer() else {
                // The final frame decides how long the video runs; never drop it.
                return .end(skipped)
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            let percent = Int(min(time.seconds / duration.seconds, 1) * 100)
            if percent != lastPercent {
                lastPercent = percent
                progress(Double(percent) / 100)
            }
            if !lastKept.isValid || (time - lastKept).seconds >= minimumGap {
                lastKept = time
                skipped = nil
                return .sample(sample)
            }
            skipped = sample
            return .skipped
        }]
        if let audioInput, let audioOutput {
            tracks.append(EncoderFeed.Track(input: audioInput) {
                audioOutput.copyNextSampleBuffer().map(EncoderFeed.Step.sample) ?? .end(nil)
            })
        }

        let feed = EncoderFeed(writer: writer)
        do {
            try await feed.run(tracks)
            if reader.status == .failed {
                throw ExportError.readFailed(reader.error?.localizedDescription ?? "unknown")
            }
            try await feed.finish(at: duration, limit: EncoderFeed.finishLimit(bytes: (try? fileSize(of: outputURL)) ?? 0))
        } catch {
            let reading = UncheckedSendable(reader)
            writer.abandon(file: outputURL) { reading.value.cancelReading() }
            throw error
        }

        progress(1)
        return try fileSize(of: outputURL)
    }

    private static func fileSize(of url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }
}
