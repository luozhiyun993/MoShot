import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ScreenshotFormat: String, Codable, CaseIterable, Sendable, Identifiable {
    case png
    case jpeg

    var id: String { rawValue }
    var fileExtension: String { self == .png ? "png" : "jpg" }
    var label: String { self == .png ? "PNG" : "JPEG" }
    var contentType: UTType { self == .png ? .png : .jpeg }
}

/// A finished screenshot: the pixels plus how many of them make one point on screen.
struct RenderedScreenshot: @unchecked Sendable {
    var image: CGImage
    /// Pixels per point. Written to the file as 72 × scale dpi, so the image shows at the
    /// size it had on screen wherever it is pasted.
    var scale: CGFloat

    var pointSize: CGSize {
        CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }
}

/// Turns the frozen screen, a selection and the annotations into the final image.
@MainActor
enum ScreenshotRenderer {
    /// - Parameters:
    ///   - base: the screen image, `canvasSize` points across at `baseScale` pixels per point.
    ///   - selection: the part to keep, in canvas points.
    ///   - outputScale: pixels per point of the result; pass 1 to save at 1x on a Retina screen.
    static func render(
        base: CGImage, canvasSize: CGSize, selection: CGRect, items: [Annotation],
        mosaic: MosaicProvider?, outputScale: CGFloat
    ) -> RenderedScreenshot? {
        let width = Int((selection.width * outputScale).rounded())
        let height = Int((selection.height * outputScale).rounded())
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }

        // From here on the context uses canvas points with the origin at the top-left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: outputScale, y: -outputScale)
        context.translateBy(x: -selection.minX, y: -selection.minY)
        context.interpolationQuality = .high

        AnnotationRenderer.drawUpright(base, in: CGRect(origin: .zero, size: canvasSize), context: context)
        AnnotationRenderer.draw(items, in: context, mosaic: mosaic, canvasSize: canvasSize)

        guard let image = context.makeImage() else { return nil }
        return RenderedScreenshot(image: image, scale: outputScale)
    }
}

/// Encoding, saving and copying of still images.
enum ImageWriter {
    static func data(for shot: RenderedScreenshot, format: ScreenshotFormat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.contentType.identifier as CFString, 1, nil) else {
            return nil
        }
        let dpi = 72 * shot.scale
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        CGImageDestinationAddImage(destination, shot.image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The same picture at another pixel density, for saving a Retina capture at one pixel a point.
    static func resampled(_ shot: RenderedScreenshot, toScale scale: CGFloat) -> RenderedScreenshot? {
        let size = shot.pointSize
        let width = max(Int((size.width * scale).rounded()), 1), height = max(Int((size.height * scale).rounded()), 1)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(shot.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().map { RenderedScreenshot(image: $0, scale: scale) }
    }

    /// Writes the image into `directory`, never replacing an existing file.
    static func save(_ shot: RenderedScreenshot, format: ScreenshotFormat, directory: URL, baseName: String) throws -> URL {
        try FileLocations.ensureDirectory(directory)
        var url = directory.appendingPathComponent(baseName).appendingPathExtension(format.fileExtension)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(baseName) \(counter)").appendingPathExtension(format.fileExtension)
            counter += 1
        }
        try write(shot, format: format, to: url)
        return url
    }

    static func write(_ shot: RenderedScreenshot, format: ScreenshotFormat, to url: URL) throws {
        guard let data = data(for: shot, format: format) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
    }

    /// Puts the picture itself on the clipboard, as PNG and TIFF, so chat apps paste it directly.
    @MainActor
    @discardableResult
    static func copy(_ shot: RenderedScreenshot, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let png = data(for: shot, format: .png) else { return false }
        pasteboard.clearContents()
        var written = pasteboard.setData(png, forType: .png)
        let representation = NSBitmapImageRep(cgImage: shot.image)
        representation.size = shot.pointSize
        if let tiff = representation.tiffRepresentation {
            written = pasteboard.setData(tiff, forType: .tiff) || written
        }
        return written
    }

    /// The first picture on the clipboard: image data, or an image file that was copied in Finder.
    @MainActor
    static func imageFromPasteboard(_ pasteboard: NSPasteboard = .general) -> RenderedScreenshot? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingContentsConformToTypes: [UTType.image.identifier]]
        let image: NSImage?
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first {
            image = NSImage(contentsOf: url)
        } else {
            image = NSImage(pasteboard: pasteboard)
        }
        guard let image, image.size.width > 0,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        return RenderedScreenshot(image: cgImage, scale: max(CGFloat(cgImage.width) / image.size.width, 0.1))
    }
}
