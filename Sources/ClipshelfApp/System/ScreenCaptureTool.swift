import Foundation
import AppKit
import ClipshelfCore

/// Captures a screen region interactively and extracts text via Vision OCR.
public enum ScreenCaptureTool {
    public static func captureTextRegion(completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("clipshelf-ocr-\(UUID().uuidString).png")

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-x", tempURL.path]

            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            guard process.terminationStatus == 0,
                  FileManager.default.fileExists(atPath: tempURL.path) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }

            Task.detached(priority: .userInitiated) {
                let text = await VisionOCRService.recognizeText(at: tempURL)
                try? FileManager.default.removeItem(at: tempURL)
                await MainActor.run {
                    completion(text)
                }
            }
        }
    }
}
