import AVFoundation
import Foundation
import os
import Testing
@testable import MoShot

/// Stands in for `AVAssetWriter`. Everything about an encoder that hangs or fails is tested with
/// this and never with the real one: a hardware encoder that is starved and then killed has taken
/// a whole Mac down.
///
/// Where the real one raises an exception and so ends the app, this one records an issue.
final class FakeWriter: SampleWriter, @unchecked Sendable {
    enum Ending { case completes, fails, never }

    private struct State {
        var status = AVAssetWriter.Status.writing
        var calls: [String] = []
        var waiting: CheckedContinuation<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    let ending: Ending
    /// Cancelling blocks until this is signalled, or for five seconds.
    let cancelGate: DispatchSemaphore?
    let error: (any Error)? = CocoaError(.fileWriteOutOfSpace)

    init(ending: Ending = .completes, cancelGate: DispatchSemaphore? = nil) {
        self.ending = ending
        self.cancelGate = cancelGate
    }

    var status: AVAssetWriter.Status {
        get { state.withLockUnchecked { $0.status } }
        set { state.withLockUnchecked { $0.status = newValue } }
    }

    var calls: [String] { state.withLockUnchecked { $0.calls } }

    func startSession(atSourceTime startTime: CMTime) { note("start") }
    func endSession(atSourceTime endTime: CMTime) { note("end \(endTime.seconds)") }

    func finishWriting() async {
        note("finish")
        switch ending {
        case .completes: status = .completed
        case .fails: status = .failed
        case .never: await withCheckedContinuation { continuation in state.withLockUnchecked { $0.waiting = continuation } }
        }
    }

    func cancelWriting() {
        note("cancel")
        _ = cancelGate?.wait(timeout: .now() + 5)
        status = .cancelled
    }

    /// Ends a `finishWriting` that never returns, so the test leaves nothing behind.
    func letGo() {
        state.withLockUnchecked { state in
            defer { state.waiting = nil }
            return state.waiting
        }?.resume()
    }

    func note(_ call: String) {
        let status = state.withLockUnchecked { state in
            state.calls.append(call)
            return state.status
        }
        if status != .writing {
            Issue.record("\(call) on a writer whose status is \(status.rawValue)")
        }
    }
}

/// Stands in for `AVAssetWriterInput` and for the adaptor that hands it pictures.
final class FakeInput: SampleInput, PictureInput {
    var ready: () -> Bool
    var accepts = true
    private(set) var times: [Double] = []
    private(set) var isFinished = false
    private let writer: FakeWriter?

    /// - Parameter writer: when given, using this input after that writer stopped is an issue.
    init(writer: FakeWriter? = nil, ready: @escaping () -> Bool = { true }) {
        self.writer = writer
        self.ready = ready
    }

    var isReadyForMoreMediaData: Bool { ready() }

    func append(_ sampleBuffer: CMSampleBuffer) -> Bool {
        take(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    func append(_ pixelBuffer: CVPixelBuffer, withPresentationTime presentationTime: CMTime) -> Bool {
        take(presentationTime)
    }

    func markAsFinished() {
        writer?.note("mark")
        isFinished = true
    }

    private func take(_ time: CMTime) -> Bool {
        guard accepts else { return false }
        times.append(time.seconds)
        return true
    }
}

/// A sample with a time and nothing in it.
func emptySample(at seconds: Double) throws -> CMSampleBuffer {
    var timing = CMSampleTimingInfo(
        duration: .invalid, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 600), decodeTimeStamp: .invalid
    )
    var buffer: CMSampleBuffer?
    CMSampleBufferCreate(
        allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil,
        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
        sampleBufferOut: &buffer
    )
    return try #require(buffer)
}
