import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import MoShot

/// Writes small synthetic "screen recordings" to feed the exporters.
enum SyntheticMaster {
    /// A white screen with a blue square. The square moves during the first half and then
    /// stands still; like ScreenCaptureKit, no frames are written while nothing changes,
    /// apart from one closing frame at the end.
    static func make(
        width: Int = 320, height: Int = 240, duration: Double = 2, fps: Int = 30, withAudio: Bool = false
    ) async throws -> MasterRecording {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoShotTests-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
        )
        writer.add(input)

        var audioInput: AVAssetWriterInput?
        if withAudio {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ])
            audio.expectsMediaDataInRealTime = false
            writer.add(audio)
            audioInput = audio
        }

        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let movingFrames = Int(duration / 2 * Double(fps))
        var times = (0..<movingFrames).map { CMTime(value: CMTimeValue($0), timescale: CMTimeScale(fps)) }
        times.append(CMTime(seconds: duration, preferredTimescale: 600))
        // Sound goes in beside the picture it belongs to: a writer that gets much of one track and
        // nothing of the other stops taking the first.
        let audioTotal = Int(duration * 48_000)
        var audioWritten = 0
        func writeAudio(upTo end: Int) async throws {
            guard let audioInput else { return }
            while audioWritten < min(end, audioTotal) {
                try await waitForRoom(in: audioInput, of: writer)
                let count = min(4_800, audioTotal - audioWritten)
                audioInput.append(try silence(frames: count, at: audioWritten))
                audioWritten += count
            }
        }
        for (index, time) in times.enumerated() {
            try await writeAudio(upTo: Int(time.seconds * 48_000))
            try await waitForRoom(in: input, of: writer)
            let step = min(index, movingFrames - 1)
            let buffer = try pixelBuffer(width: width, height: height, squareX: 10 + step * 4)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()

        try await writeAudio(upTo: audioTotal)
        audioInput?.markAsFinished()

        writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }

        return MasterRecording(
            id: UUID(), url: url,
            pointSize: CGSize(width: width / 2, height: height / 2),
            pixelSize: PixelSize(width: width, height: height),
            duration: duration, hasAudio: withAudio, createdAt: Date()
        )
    }

    /// Waits for the encoder, but not forever, and lets go of it properly when it does not answer.
    private static func waitForRoom(in input: AVAssetWriterInput, of writer: AVAssetWriter) async throws {
        let clock = SuspendingClock()
        let start = clock.now
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing, start.duration(to: clock.now) < .seconds(20) else {
                let error = writer.error ?? ExportError.encoderStalled
                if writer.status == .writing { writer.cancelWriting() }
                throw error
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    private static func pixelBuffer(width: Int, height: Int, squareX: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer
        )
        guard let buffer else { throw CocoaError(.fileWriteUnknown) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = (base + y * rowBytes).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let inSquare = x >= squareX && x < squareX + 40 && y >= 80 && y < 120
                row[x] = inSquare ? 0xFF1E_6FD9 : 0xFFFF_FFFF
            }
        }
        return buffer
    }

    private static func silence(frames: Int, at offset: Int) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let byteCount = frames * 4
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: byteCount, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        guard let format, let block else { throw CocoaError(.fileWriteUnknown) }
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: block, offsetIntoDestination: 0, dataLength: byteCount)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: frames,
            presentationTimeStamp: CMTime(value: CMTimeValue(offset), timescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        guard let sample else { throw CocoaError(.fileWriteUnknown) }
        return sample
    }
}

// A stalled encoder would otherwise hang the whole run without naming the test.
@Suite(.timeLimit(.minutes(1))) struct ExportPipelineTests {
    private func outputDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MoShotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func request(
        _ master: MasterRecording, format: OutputFormat, directory: URL,
        gifPreset: GIFPreset = .high, videoPreset: VideoPreset = .standard, budget: Int64 = 0
    ) -> ExportRequest {
        ExportRequest(
            master: master, format: format, gifPreset: gifPreset, videoPreset: videoPreset,
            budgetBytes: budget, outputDirectory: directory, baseName: "clip"
        )
    }

    @Test func gifExportKeepsTimingAndSkipsTheStillHalf() async throws {
        let master = try await SyntheticMaster.make()
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }

        let result = try await ExportPipeline.run(request(master, format: .gif, directory: directory)) { _ in }

        #expect(result.url.lastPathComponent == "clip.gif")
        #expect(result.size == PixelSize(width: 160, height: 120))
        #expect(result.fps == 20)
        #expect(!result.overBudget && !result.downgraded)
        let attributes = try FileManager.default.attributesOfItem(atPath: result.url.path)
        #expect((attributes[.size] as? NSNumber)?.int64Value == result.bytes)

        let decoded = try DecodedGIF(url: result.url, width: 160, height: 120)
        // One second of motion at 20 fps, then one long frame for the still second.
        #expect((15...21).contains(decoded.frames.count))
        let total = decoded.delays.reduce(0, +)
        #expect(abs(total - 2.0) < 0.06)
        #expect((decoded.delays.last ?? 0) > 0.8)

        // The square is blue on white, scaled to half size.
        let first = decoded.frames[0]
        let inside = first[50 * 160 + 15]
        let outside = first[10 * 160 + 100]
        #expect(isClose(inside, to: 0x1E6FD9, within: 40))
        #expect(isClose(outside, to: 0xFFFFFF, within: 12))
        // No temporary work files are left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(leftovers == ["clip.gif"])
    }

    @Test func gifOverBudgetIsSteppedDownOnce() async throws {
        let master = try await SyntheticMaster.make()
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }

        let roomy = try await ExportPipeline.run(request(master, format: .gif, directory: directory)) { _ in }
        // A budget just under the natural size forces exactly one step down.
        let tight = try await ExportPipeline.run(
            request(master, format: .gif, directory: directory, budget: roomy.bytes - 1)
        ) { _ in }

        #expect(tight.downgraded)
        #expect(tight.fps < roomy.fps)
        #expect(tight.bytes < roomy.bytes)

        // A budget nothing can meet is reported instead of looping forever.
        let impossible = try await ExportPipeline.run(
            request(master, format: .gif, directory: directory, budget: 100)
        ) { _ in }
        #expect(impossible.downgraded && impossible.overBudget)
    }

    @Test func videoExportResizesAndLimitsFrameRate() async throws {
        let master = try await SyntheticMaster.make(fps: 60)
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }

        let result = try await ExportPipeline.run(request(master, format: .mp4, directory: directory)) { _ in }
        #expect(result.url.lastPathComponent == "clip.mp4")
        #expect(result.size == PixelSize(width: 160, height: 120))

        let asset = AVURLAsset(url: result.url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let size = try await track.load(.naturalSize)
        #expect(size == CGSize(width: 160, height: 120))
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - 2.0) < 0.1)
        #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)

        // 60 source frames in the moving second become about 30, plus the closing frame.
        let frames = try await countVideoFrames(in: asset, track: track)
        #expect((28...33).contains(frames))
    }

    @Test func highVideoPresetKeepsEveryPixelAndFrame() async throws {
        let master = try await SyntheticMaster.make(fps: 60)
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }

        let result = try await ExportPipeline.run(
            request(master, format: .mp4, directory: directory, videoPreset: .high)
        ) { _ in }
        #expect(result.size == master.pixelSize)

        let asset = AVURLAsset(url: result.url)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 320, height: 240))
        // All 60 moving frames survive. The master's closing frame sits exactly at the end time:
        // it only marks how long the last picture stays up, so it is not a frame of its own.
        #expect(try await countVideoFrames(in: asset, track: track) == 60)
        #expect(abs(try await asset.load(.duration).seconds - 2.0) < 0.05)
    }

    @Test func audioIsCarriedIntoTheVideoAndIgnoredByGIF() async throws {
        let master = try await SyntheticMaster.make(withAudio: true)
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }

        let video = try await ExportPipeline.run(request(master, format: .mp4, directory: directory)) { _ in }
        let asset = AVURLAsset(url: video.url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        #expect(audioTracks.count == 1)
        let audioDuration = try await audioTracks[0].load(.timeRange).duration.seconds
        #expect(abs(audioDuration - 2.0) < 0.15)

        let gif = try await ExportPipeline.run(request(master, format: .gif, directory: directory)) { _ in }
        #expect(gif.bytes > 0)
    }

    @Test func progressIsMonotonicAndReachesOne() async throws {
        let master = try await SyntheticMaster.make()
        let directory = try outputDirectory()
        defer {
            try? FileManager.default.removeItem(at: master.url)
            try? FileManager.default.removeItem(at: directory)
        }
        let recorder = ProgressRecorder()
        _ = try await ExportPipeline.run(request(master, format: .gif, directory: directory)) { recorder.add($0) }
        let values = recorder.values
        #expect(values.last == 1)
        #expect(values == values.sorted())
    }

    @Test func missingMasterFailsCleanly() async throws {
        let directory = try outputDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ghost = MasterRecording(
            id: UUID(), url: directory.appendingPathComponent("missing.mp4"),
            pointSize: CGSize(width: 100, height: 100), pixelSize: PixelSize(width: 200, height: 200),
            duration: 1, hasAudio: false, createdAt: Date()
        )
        await #expect(throws: (any Error).self) {
            try await ExportPipeline.run(request(ghost, format: .gif, directory: directory)) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    // MARK: - Helpers

    private func isClose(_ pixel: UInt32, to expected: UInt32, within tolerance: Int) -> Bool {
        [16, 8, 0].allSatisfy { shift in
            abs(Int((pixel >> UInt32(shift)) & 0xFF) - Int((expected >> UInt32(shift)) & 0xFF)) <= tolerance
        }
    }

    private func countVideoFrames(in asset: AVAsset, track: AVAssetTrack) async throws -> Int {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        reader.startReading()
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { count += 1 }
        }
        return count
    }
}

final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double] = []

    func add(_ value: Double) {
        lock.withLock { storage.append(value) }
    }

    var values: [Double] {
        lock.withLock { storage }
    }
}
