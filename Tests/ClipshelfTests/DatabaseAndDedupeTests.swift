import XCTest
@testable import ClipshelfCore

final class DatabaseAndDedupeTests: XCTestCase {
    private var tempDir: URL!
    private var db: ClipDatabase!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipshelfTests-\(UUID().uuidString)", isDirectory: true)
        db = try ClipDatabase(baseDirectory: tempDir)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testDedupeMovesExistingClipToTopInsteadOfInsertingDuplicate() throws {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let t3 = Date(timeIntervalSince1970: 1_700_000_200)

        let clipA = Clip(
            kind: .text,
            createdAt: t1,
            lastCopiedAt: t1,
            sourceBundleID: "com.apple.Notes",
            sourceAppName: "Notes",
            title: "First note",
            plainText: "First note",
            byteSize: 10,
            contentHash: BlobStore.sha256Hex("text:First note")
        )
        let clipB = Clip(
            kind: .text,
            createdAt: t2,
            lastCopiedAt: t2,
            sourceBundleID: "com.apple.Notes",
            sourceAppName: "Notes",
            title: "Second note",
            plainText: "Second note",
            byteSize: 11,
            contentHash: BlobStore.sha256Hex("text:Second note")
        )

        let resA = try db.insertOrDedupe(clipA)
        XCTAssertFalse(resA.wasDeduped)
        _ = try db.insertOrDedupe(clipB)

        // Copy clipA again at t3
        let clipADupe = Clip(
            kind: .text,
            createdAt: t3,
            lastCopiedAt: t3,
            sourceBundleID: "com.apple.Notes",
            sourceAppName: "Notes",
            title: "First note",
            plainText: "First note",
            byteSize: 10,
            contentHash: BlobStore.sha256Hex("text:First note")
        )
        let resDupe = try db.insertOrDedupe(clipADupe)
        XCTAssertTrue(resDupe.wasDeduped)
        XCTAssertEqual(resDupe.clip.id, clipA.id)

        // Count must still be 2 and clipA must now be first!
        XCTAssertEqual(try db.totalClipCount(), 2)
        let ordered = try db.search(filter: ClipFilter())
        XCTAssertEqual(ordered.map(\.id), [clipA.id, clipB.id])
    }

    func testFTS5SearchesTitlePlainTextOCRAndSourceApp() throws {
        let screenshot = Clip(
            kind: .screenshot,
            sourceBundleID: "com.apple.screencaptureui",
            sourceAppName: "Screenshot",
            title: "Screenshot 2026.png",
            byteSize: 4096,
            ocrText: "Quarterly revenue reached $4.2M in Q3",
            contentHash: BlobStore.sha256Hex("ss-1")
        )
        _ = try db.insertOrDedupe(screenshot)

        let results = try db.search(filter: ClipFilter(searchQuery: "revenue"))
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.id, screenshot.id)

        // Prefix search as user types
        let prefixResults = try db.search(filter: ClipFilter(searchQuery: "quart"))
        XCTAssertEqual(prefixResults.count, 1)
    }

    func testCollectionsAndCustomSlots() throws {
        let col = ClipCollection(name: "Design Assets", colorTint: .purple, sortIndex: 0)
        try db.upsertCollection(col)

        let clip = Clip(
            kind: .color,
            sourceBundleID: "com.figma.Desktop",
            sourceAppName: "Figma",
            title: "#FF5500",
            plainText: "#FF5500",
            colorHex: "#FF5500",
            byteSize: 7,
            keyboardSlot: 3,
            collectionIDs: [col.id],
            contentHash: BlobStore.sha256Hex("color:#FF5500")
        )
        _ = try db.insertOrDedupe(clip)

        let colClips = try db.search(filter: ClipFilter(collectionID: col.id))
        XCTAssertEqual(colClips.count, 1)
        XCTAssertEqual(colClips.first?.collectionIDs, [col.id])

        let slots = try db.fetchRecentForSlots(limit: 10)
        XCTAssertEqual(slots[3]?.id, clip.id)
    }
}
