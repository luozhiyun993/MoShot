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
        var videoDone = false
        var audioDone = audioInput == nil
        var lastPercent = -1

        do {
            while !videoDone || !audioDone {
                try Task.checkCancellation()
                var moved = false

                if !videoDone, videoInput.isReadyForMoreMediaData {
                    moved = true
                    if let sample = videoOutput.copyNextSampleBuffer() {
                        let time = CMSampleBufferGetPresentationTimeStamp(sample)
                        if !lastKept.isValid || (time - lastKept).seconds >= minimumGap {
                            guard videoInput.append(sample) else {
                                throw ExportError.writeFailed(writer.error?.localizedDescription ?? "append failed")
                            }
                            lastKept = time
                            skipped = nil
                        } else {
                            skipped = sample
                        }
                        let percent = Int(min(time.seconds / duration.seconds, 1) * 100)
                        if percent != lastPercent {
                            lastPercent = percent
                            progress(Double(percent) / 100)
                        }
                    } else {
                        // The final frame decides how long the video runs; never drop it.
                        if let last = skipped {
                            videoInput.append(last)
                        }
                        videoInput.markAsFinished()
                        videoDone = true
                    }
                }

                if !audioDone, let audioInput, let audioOutput, audioInput.isReadyForMoreMediaData {
                    moved = true
                    if let sample = audioOutput.copyNextSampleBuffer() {
                        guard audioInput.append(sample) else {
                            throw ExportError.writeFailed(writer.error?.localizedDescription ?? "append failed")
                        }
                    } else {
                        audioInput.markAsFinished()
                        audioDone = true
                    }
                }

                if !moved {
                    try await Task.sleep(for: .milliseconds(2))
                }
            }

            if reader.status == .failed {
                throw ExportError.readFailed(reader.error?.localizedDescription ?? "unknown")
            }
            writer.endSession(atSourceTime: duration)
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw ExportError.writeFailed(writer.error?.localizedDescription ?? "unknown")
            }
        } catch {
            reader.cancelReading()
            if writer.status == .writing {
                writer.cancelWriting()
            }
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }

        progress(1)
        let attributes = try FileManager.default.attributesOfItem(atPath: outputURL.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }
}
