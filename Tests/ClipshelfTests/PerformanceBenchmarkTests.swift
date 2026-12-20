import XCTest
@testable import ClipshelfCore

/// Verifies Acceptance Criterion 10:
/// With 10,000 clips, shelf open snapshot loads in < 100 ms and live FTS5 search responds in < 50 ms.
final class PerformanceBenchmarkTests: XCTestCase {
    private var tempDir: URL!
    private var db: ClipDatabase!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipshelfBench-\(UUID().uuidString)", isDirectory: true)
        db = try ClipDatabase(baseDirectory: tempDir)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testTenThousandClipsShelfOpenUnder100msAndSearchUnder50ms() throws {
        let now = Date()
        var batch: [Clip] = []
        batch.reserveCapacity(10_000)

        let apps = [
            ("com.apple.Safari", "Safari"),
            ("com.apple.dt.Xcode", "Xcode"),
            ("com.figma.Desktop", "Figma"),
            ("com.apple.Notes", "Notes"),
            ("com.apple.mail", "Mail")
        ]

        for i in 0..<10_000 {
            let app = apps[i % apps.count]
            let isNeedle = (i == 4_200 || i == 7_777 || i == 9_500)
            let body = isNeedle
                ? "Clipshelf quarterly launch architecture needle-\(i) for macOS Sonoma"
                : "Sample clipboard item #\(i) captured from \(app.1) with payload token_\(i % 250)"
            let ts = now.addingTimeInterval(-Double(i) * 15)
            batch.append(
                Clip(
                    kind: i % 5 == 0 ? .code : .text,
                    createdAt: ts,
                    lastCopiedAt: ts,
                    sourceBundleID: app.0,
                    sourceAppName: app.1,
                    title: "Item \(i): \(isNeedle ? "Launch needle" : app.1)",
                    plainText: body,
                    byteSize: Int64(body.utf8.count),
                    ocrText: i == 7_777 ? "Invoice approved unicorn_ocr_token" : nil,
                    contentHash: "hash-\(i)"
                )
            )
        }

        try db.bulkInsert(batch)
        XCTAssertEqual(try db.totalClipCount(), 10_000)

        // 1. Measure Shelf open data load (initial strip fetch + counts + slot mapping)
        let openStart = CFAbsoluteTimeGetCurrent()
        let shelfClips = try db.search(filter: ClipFilter(limit: 250))
        _ = try db.fetchCollections()
        _ = try db.fetchRecentForSlots(limit: 10)
        let openElapsedMs = (CFAbsoluteTimeGetCurrent() - openStart) * 1000.0

        XCTAssertEqual(shelfClips.count, 250)
        XCTAssertLessThan(openElapsedMs, 100.0, "Shelf open load took \(openElapsedMs) ms (limit 100 ms)")

        // 2. Measure FTS5 search over 10,000 clips (plain text + prefix + OCR)
        let searchStart1 = CFAbsoluteTimeGetCurrent()
        let textHits = try db.search(filter: ClipFilter(searchQuery: "architecture needle"))
        let searchElapsedMs1 = (CFAbsoluteTimeGetCurrent() - searchStart1) * 1000.0

        XCTAssertEqual(textHits.count, 3)
        XCTAssertLessThan(searchElapsedMs1, 50.0, "FTS5 text search took \(searchElapsedMs1) ms (limit 50 ms)")

        let searchStart2 = CFAbsoluteTimeGetCurrent()
        let ocrHits = try db.search(filter: ClipFilter(searchQuery: "unicorn_ocr"))
        let searchElapsedMs2 = (CFAbsoluteTimeGetCurrent() - searchStart2) * 1000.0

        XCTAssertEqual(ocrHits.count, 1)
        XCTAssertLessThan(searchElapsedMs2, 50.0, "FTS5 OCR prefix search took \(searchElapsedMs2) ms (limit 50 ms)")

        print(String(
            format: "[Clipshelf Benchmark 10k clips] Shelf open: %.2f ms (<100 ms) | FTS5 text search: %.2f ms (<50 ms) | FTS5 OCR prefix search: %.2f ms (<50 ms)",
            openElapsedMs, searchElapsedMs1, searchElapsedMs2
        ))
    }
}
