// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import Foundation
import Vision

/// What Instant Text/QR Recognition found in an image (FEATURES F2, F3).
public enum RecognitionResult: Sendable, Equatable {
    /// One or more QR codes (or other 2-D/1-D barcodes) were decoded. Payloads in reading order.
    case codes([String])
    /// Recognised text, one line per Vision observation, in reading order.
    case text(String)
    /// Nothing readable.
    case nothing

    /// What goes on the clipboard.
    public var clipboardString: String? {
        switch self {
        case .codes(let payloads): payloads.joined(separator: "\n")
        case .text(let text): text
        case .nothing: nil
        }
    }
}

/// On-device text recognition and QR/barcode decoding with Vision. Runs synchronously; call it off
/// the main actor.
public enum TextRecognizer {

    public enum RecognitionError: Error, LocalizedError {
        case visionFailed(String)
        public var errorDescription: String? {
            switch self {
            case .visionFailed(let message): "Text recognition failed: \(message)"
            }
        }
    }

    /// Decodes codes first: a QR code is a deliberate thing to point at, while text around it (a
    /// caption, a URL under the code) is usually incidental. Falls back to text recognition.
    public static func recognize(in image: CGImage) throws -> RecognitionResult {
        let barcodes = VNDetectBarcodesRequest()
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = true
        text.automaticallyDetectsLanguage = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([barcodes, text])
        } catch {
            throw RecognitionError.visionFailed(error.localizedDescription)
        }

        let codes = orderedPayloads(barcodes.results ?? [])
        if !codes.isEmpty { return .codes(codes) }

        let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? .nothing : .text(lines.joined(separator: "\n"))
    }

    /// Payloads top-to-bottom, then left-to-right, without duplicates (Vision can report the same
    /// code under several symbologies).
    private static func orderedPayloads(_ observations: [VNBarcodeObservation]) -> [String] {
        // Vision's coordinates are normalised with the origin at the bottom left.
        let sorted = observations.sorted { a, b in
            let ay = a.boundingBox.midY, by = b.boundingBox.midY
            if abs(ay - by) > 0.02 { return ay > by }
            return a.boundingBox.minX < b.boundingBox.minX
        }
        var seen = Set<String>()
        return sorted.compactMap(\.payloadStringValue).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Joins hard-wrapped lines into one paragraph ("Join Lines" in the toast). Lines ending in a
    /// hyphen are glued without a space.
    public static func joiningLines(_ text: String) -> String {
        var result = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if result.isEmpty {
                result = trimmed
            } else if result.hasSuffix("-") {
                result += trimmed
            } else {
                result += " " + trimmed
            }
        }
        return result
    }
}
