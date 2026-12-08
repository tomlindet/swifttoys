import AppKit
import CoreGraphics
import Foundation
import Vision

public enum TextRecognizer {
    /// Zero-copy CGImage crop in flipped display points (avoids redrawing into a new bitmap context).
    public static func cropForOCR(
        sourceImage: CGImage,
        displayPointSize: CGSize,
        selectionRect: CGRect
    ) -> CGImage? {
        guard selectionRect.width >= 1,
              selectionRect.height >= 1,
              displayPointSize.width > 0,
              displayPointSize.height > 0 else {
            return nil
        }

        let scaleX = CGFloat(sourceImage.width) / displayPointSize.width
        let scaleY = CGFloat(sourceImage.height) / displayPointSize.height

        let imageBounds = CGRect(x: 0, y: 0, width: sourceImage.width, height: sourceImage.height)
        let rawCropRect = CGRect(
            x: (selectionRect.minX * scaleX).rounded(),
            y: (selectionRect.minY * scaleY).rounded(),
            width: max(1, (selectionRect.width * scaleX).rounded()),
            height: max(1, (selectionRect.height * scaleY).rounded())
        )
        let cropRect = rawCropRect.intersection(imageBounds)
        guard !cropRect.isEmpty else { return nil }
        return sourceImage.cropping(to: cropRect)
    }

    /// Extracts text from `cgImage` using Apple's on-device Vision framework (`RecognizeTextRequest`)
    /// off the main actor. Specifying explicit languages (default `["en-US", "fr-FR"]`) skips Vision's
    /// slow multi-script auto-detection pass across all supported world scripts.
    public static func recognizeText(
        in cgImage: CGImage,
        languages: [String] = ["en-US", "fr-FR"],
        fast: Bool = false
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            var request = RecognizeTextRequest()
            request.recognitionLevel = fast ? .fast : .accurate
            request.usesLanguageCorrection = !fast

            if languages.isEmpty {
                request.automaticallyDetectsLanguage = true
            } else {
                request.automaticallyDetectsLanguage = false
                request.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
            }

            let observations = try await request.perform(on: cgImage)
            let lines = observations.compactMap { observation -> String? in
                let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
                return (text?.isEmpty == false) ? text : nil
            }
            return lines.joined(separator: "\n")
        }.value
    }

    /// Pre-warms Apple Vision's Neural Engine pipeline lazily on a tiny blank image so the first
    /// real OCR call doesn't pay cold model-compilation latency.
    public static func warmUp(languages: [String] = ["en-US", "fr-FR"], fast: Bool = false) {
        Task.detached(priority: .utility) {
            let cs = CGColorSpace(name: CGColorSpace.sRGB)!
            guard let ctx = CGContext(
                data: nil,
                width: 32,
                height: 16,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let tiny = ctx.makeImage() else {
                return
            }
            _ = try? await recognizeText(in: tiny, languages: languages, fast: fast)
        }
    }

    @MainActor
    public static func copyTextToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
