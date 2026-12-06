import AppKit
import Vision

/// The languages text recognition looks for. English is always among them.
enum TextLanguage: String, CaseIterable, Identifiable, Sendable {
    case simplifiedChinese, traditionalChinese, japanese, korean, english

    var id: String { rawValue }

    /// Vision's language codes, the most likely first.
    var codes: [String] {
        switch self {
        case .simplifiedChinese: ["zh-Hans", "en-US"]
        case .traditionalChinese: ["zh-Hant", "en-US"]
        case .japanese: ["ja-JP", "en-US"]
        case .korean: ["ko-KR", "en-US"]
        case .english: ["en-US"]
        }
    }
}

/// One run of text as it was found in the picture. The box is in pixels, origin top-left.
struct TextFragment: Equatable, Sendable {
    var text: String
    var box: CGRect
}

/// Puts recognised fragments into reading order. Pure logic, so it can be tested without Vision.
enum TextLayout {
    /// Top to bottom, left to right. Fragments on one line are joined with a space, and a gap
    /// of a line or more between two lines becomes an empty line.
    static func compose(_ fragments: [TextFragment]) -> String {
        let sorted = fragments
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.box.midY < $1.box.midY }

        var rows: [[TextFragment]] = []
        for fragment in sorted {
            if let anchor = rows.last?.first,
               abs(fragment.box.midY - anchor.box.midY) < min(fragment.box.height, anchor.box.height) / 2 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }

        var text = ""
        var previous: CGRect?
        for row in rows {
            let box = row.dropFirst().reduce(row[0].box) { $0.union($1.box) }
            if let previous {
                let gap = box.minY - previous.maxY
                text += gap >= min(box.height, previous.height) ? "\n\n" : "\n"
            }
            text += row.sorted { $0.box.minX < $1.box.minX }
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .joined(separator: " ")
            previous = box
        }
        return text
    }

    /// Joins the lines of each paragraph: directly where Chinese or Japanese text meets the
    /// break, with a space elsewhere. Empty lines keep paragraphs apart.
    static func mergingLines(_ text: String) -> String {
        var paragraphs: [String] = []
        var current = ""
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first else {
                if !current.isEmpty {
                    paragraphs.append(current)
                    current = ""
                }
                continue
            }
            if let last = current.last {
                current += isWide(last) || isWide(first) ? trimmed : " " + trimmed
            } else {
                current = trimmed
            }
        }
        if !current.isEmpty {
            paragraphs.append(current)
        }
        return paragraphs.joined(separator: "\n\n")
    }

    /// What the result panel calls "N characters": everything but white space.
    static func characterCount(_ text: String) -> Int {
        text.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
    }

    /// Characters of scripts written without spaces between words, and their punctuation.
    private static func isWide(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        switch value {
        case 0x2E80...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x2FFFF: return true
        default: return false
        }
    }
}

/// Reads the text in a picture with the system's recogniser. Nothing leaves this Mac.
enum TextRecognizer {
    /// - Returns: what was found, boxes in pixels from the top-left corner of `image`.
    static func fragments(in image: CGImage, language: TextLanguage) async throws -> [TextFragment] {
        let request = VNRecognizeTextRequest()
        // The fast level knows no Chinese, Japanese or Korean.
        request.recognitionLevel = .accurate
        request.recognitionLanguages = language.codes
        request.usesLanguageCorrection = true

        let boxedRequest = UncheckedSendable(request)
        let boxedImage = UncheckedSendable(image)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let image = boxedImage.value
                    let request = boxedRequest.value
                    do {
                        try VNImageRequestHandler(cgImage: image).perform([request])
                        let width = CGFloat(image.width), height = CGFloat(image.height)
                        let fragments = (request.results ?? []).compactMap { observation -> TextFragment? in
                            guard let text = observation.topCandidates(1).first?.string else { return nil }
                            // Vision's boxes are fractions of the picture, origin bottom-left.
                            let box = observation.boundingBox
                            return TextFragment(text: text, box: CGRect(
                                x: box.minX * width, y: (1 - box.maxY) * height,
                                width: box.width * width, height: box.height * height
                            ))
                        }
                        continuation.resume(returning: fragments)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            boxedRequest.value.cancel()
        }
    }

    static func recognize(_ image: CGImage, language: TextLanguage) async throws -> String {
        TextLayout.compose(try await fragments(in: image, language: language))
    }

    /// The first request in a new process loads the model, which takes half a second or more.
    /// Reading a few words at launch moves that wait away from the first real use.
    static func warmUp(language: TextLanguage) async {
        guard let context = CGContext(
            data: nil, width: 320, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 64))
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "MoShot 文字识别",
            attributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black]
        ))
        context.textPosition = CGPoint(x: 12, y: 20)
        CTLineDraw(line, context)
        guard let image = context.makeImage() else { return }
        _ = try? await fragments(in: image, language: language)
    }
}
