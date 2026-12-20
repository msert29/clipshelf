import XCTest
@testable import ClipshelfCore

final class RetentionTests: XCTestCase {
    private var tempDir: URL!
    private var db: ClipDatabase!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipshelfRetention-\(UUID().uuidString)", isDirectory: true)
        db = try ClipDatabase(baseDirectory: tempDir)
    }

    override func tearDownWithError() throws {
        db = nil
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testRetentionPurgesOnlyUnprotectedExpiredClips() throws {
        let now = Date()
        let oldDate = now.addingTimeInterval(-40 * 86400) // 40 days ago
        let recentDate = now.addingTimeInterval(-5 * 86400) // 5 days ago

        let col = ClipCollection(name: "Keepers", colorTint: .green)
        try db.upsertCollection(col)

        let expiredOrdinary = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired plain", plainText: "Expired plain",
            contentHash: BlobStore.sha256Hex("1")
        )
        let recentOrdinary = Clip(
            kind: .text, createdAt: recentDate, lastCopiedAt: recentDate,
            title: "Recent plain", plainText: "Recent plain",
            contentHash: BlobStore.sha256Hex("2")
        )
        let expiredFavorite = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired favorite", plainText: "Fav", isFavorite: true,
            contentHash: BlobStore.sha256Hex("3")
        )
        let expiredPinned = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired pinned", plainText: "Pin", isPinned: true,
            contentHash: BlobStore.sha256Hex("4")
        )
        let expiredInCollection = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired in collection", plainText: "Col", collectionIDs: [col.id],
            contentHash: BlobStore.sha256Hex("5")
        )
        let expiredWithTrigger = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired trigger", plainText: "Welcome", inlineTrigger: ";welcome",
            contentHash: BlobStore.sha256Hex("6")
        )
        let expiredWithReminder = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired reminder", plainText: "Remind me",
            reminder: .onReturnToSourceApp(bundleID: "com.figma.Desktop", appName: "Figma"),
            contentHash: BlobStore.sha256Hex("7")
        )
        let expiredWithSlot = Clip(
            kind: .text, createdAt: oldDate, lastCopiedAt: oldDate,
            title: "Expired slot", plainText: "Slot", keyboardSlot: 1,
            contentHash: BlobStore.sha256Hex("8")
        )

        for clip in [
            expiredOrdinary, recentOrdinary, expiredFavorite, expiredPinned,
            expiredInCollection, expiredWithTrigger, expiredWithReminder, expiredWithSlot
        ] {
            _ = try db.insertOrDedupe(clip)
        }

        // Purge with 30-day policy
        let purgedCount = try db.purgeExpired(policy: .thirtyDays, now: now)
        XCTAssertEqual(purgedCount, 1)

        let remainingIDs = Set(try db.search(filter: ClipFilter(limit: 50)).map(\.id))
        XCTAssertFalse(remainingIDs.contains(expiredOrdinary.id))
        XCTAssertTrue(remainingIDs.contains(recentOrdinary.id))
        XCTAssertTrue(remainingIDs.contains(expiredFavorite.id))
        XCTAssertTrue(remainingIDs.contains(expiredPinned.id))
        XCTAssertTrue(remainingIDs.contains(expiredInCollection.id))
        XCTAssertTrue(remainingIDs.contains(expiredWithTrigger.id))
        XCTAssertTrue(remainingIDs.contains(expiredWithReminder.id))
        XCTAssertTrue(remainingIDs.contains(expiredWithSlot.id))

        // Forever policy purges nothing
        XCTAssertEqual(try db.purgeExpired(policy: .forever, now: now), 0)
    }
}
