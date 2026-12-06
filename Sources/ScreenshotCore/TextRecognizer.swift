import AppKit
import CoreGraphics
import Foundation
import Vision

public enum TextRecognizer {
    /// Extracts text from `cgImage` using Apple Vision's Neural Engine accurate OCR
    /// with automatic language detection (English, French, etc.).
    public static func recognizeText(in cgImage: CGImage) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true

        let observations = try await request.perform(on: cgImage)
        let lines = observations.compactMap { observation -> String? in
            let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return (text?.isEmpty == false) ? text : nil
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    public static func copyTextToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
