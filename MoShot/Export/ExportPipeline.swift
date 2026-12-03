import Foundation

struct ExportRequest: Sendable {
    var master: MasterRecording
    var format: OutputFormat
    var gifPreset: GIFPreset
    var videoPreset: VideoPreset
    /// GIF size budget in bytes; 0 disables the check.
    var budgetBytes: Int64
    var outputDirectory: URL
    /// File name without extension.
    var baseName: String
}

struct ExportResult: Equatable, Sendable {
    var url: URL
    var format: OutputFormat
    var size: PixelSize
    var fps: Double
    var duration: TimeInterval
    var bytes: Int64
    /// The GIF is still larger than the budget after stepping down once.
    var overBudget: Bool
    /// The GIF was re-encoded one step below the requested preset to fit the budget.
    var downgraded: Bool
}

/// Master recording plus a preset in, finished file plus its size out.
enum ExportPipeline {
    @concurrent
    static func run(
        _ request: ExportRequest,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> ExportResult {
        try FileLocations.ensureDirectory(request.outputDirectory)
        let finalURL = request.outputDirectory
            .appendingPathComponent(request.baseName)
            .appendingPathExtension(request.format.fileExtension)
        let workURL = request.outputDirectory
            .appendingPathComponent(".\(request.baseName)-\(UUID().uuidString.prefix(8))")
            .appendingPathExtension(request.format.fileExtension)
        defer { try? FileManager.default.removeItem(at: workURL) }

        let master = request.master
        var result: ExportResult

        switch request.format {
        case .gif:
            var spec = ExportSizing.gifSpec(
                preset: request.gifPreset, pointSize: master.pointSize, masterSize: master.pixelSize
            )
            var bytes = try await GIFExporter.export(
                masterURL: master.url, spec: spec, to: workURL, progress: progress
            )
            var downgraded = false
            if request.budgetBytes > 0, bytes > request.budgetBytes {
                let smaller = ExportSizing.downgraded(spec, overshoot: Double(bytes) / Double(request.budgetBytes))
                bytes = try await GIFExporter.export(
                    masterURL: master.url, spec: smaller, to: workURL, progress: progress
                )
                spec = smaller
                downgraded = true
            }
            result = ExportResult(
                url: finalURL, format: .gif, size: spec.size, fps: spec.fps, duration: master.duration,
                bytes: bytes,
                overBudget: request.budgetBytes > 0 && bytes > request.budgetBytes,
                downgraded: downgraded
            )

        case .mp4:
            let spec = ExportSizing.videoSpec(
                preset: request.videoPreset, pointSize: master.pointSize, masterSize: master.pixelSize
            )
            let bytes = try await VideoExporter.export(
                masterURL: master.url, spec: spec, to: workURL, progress: progress
            )
            result = ExportResult(
                url: finalURL, format: .mp4, size: spec.size, fps: spec.fps, duration: master.duration,
                bytes: bytes, overBudget: false, downgraded: false
            )
        }

        try Task.checkCancellation()
        _ = try? FileManager.default.removeItem(at: finalURL)
        try FileManager.default.moveItem(at: workURL, to: finalURL)
        result.url = finalURL
        return result
    }
}
