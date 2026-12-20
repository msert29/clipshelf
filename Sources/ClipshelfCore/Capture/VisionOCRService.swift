import Foundation
import Vision
import CoreGraphics
import ImageIO

public enum VisionOCRService {
    /// Runs Vision text recognition off the main thread on an image URL.
    public static func recognizeText(at imageURL: URL) async -> String? {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                return nil
            }
            return recognizeTextSync(cgImage: cgImage)
        }.value
    }

    /// Runs Vision text recognition off the main thread on a CGImage.
    public static func recognizeText(cgImage: CGImage) async -> String? {
        await Task.detached(priority: .utility) {
            recognizeTextSync(cgImage: cgImage)
        }.value
    }

    private static func recognizeTextSync(cgImage: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let lines = (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first?.string
            }
            let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            return nil
        }
    }
}
