import Foundation
import SQLite3

public enum DatabaseError: Error, LocalizedError {
    case openFailed(String)
    case executeFailed(String)
    case prepareFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .executeFailed(let msg): return "SQLite execute failed: \(msg)"
        case .prepareFailed(let msg): return "SQLite prepare failed: \(msg)"
        }
    }
}

public enum ClearHistoryScope: Sendable {
    case lastHour
    case today
    case allNonFavorites
    case everything
}

public struct ClipFilter: Equatable, Sendable {
    public var searchQuery: String
    public var kind: ClipKind?
    public var collectionID: UUID?
    public var sourceBundleID: String?
    public var favoritesOnly: Bool
    public var recentOpenedOnly: Bool
    public var limit: Int

    public init(
        searchQuery: String = "",
        kind: ClipKind? = nil,
        collectionID: UUID? = nil,
        sourceBundleID: String? = nil,
        favoritesOnly: Bool = false,
        recentOpenedOnly: Bool = false,
        limit: Int = 500
    ) {
        self.searchQuery = searchQuery
        self.kind = kind
        self.collectionID = collectionID
        self.sourceBundleID = sourceBundleID
        self.favoritesOnly = favoritesOnly
        self.recentOpenedOnly = recentOpenedOnly
        self.limit = limit
    }
}

public struct AppSourceSummary: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let appName: String
    public let count: Int
}

public struct InsertResult: Sendable {
    public let clip: Clip
    public let wasDeduped: Bool
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class ClipDatabase: @unchecked Sendable {
    public let databaseURL: URL
    public let blobStore: BlobStore
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.clipshelf.database", qos: .userInitiated)
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(baseDirectory: URL = BlobStore.defaultBaseDirectory) throws {
        self.blobStore = try BlobStore(baseDirectory: baseDirectory)
        self.databaseURL = baseDirectory.appendingPathComponent("clipshelf.sqlite")
        try openAndMigrate()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func openAndMigrate() throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(databaseURL.path, &handle, flags, nil) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            sqlite3_close(handle)
            throw DatabaseError.openFailed(msg)
        }
        self.db = handle

        try executeUnchecked("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;
            PRAGMA temp_store = MEMORY;
            PRAGMA cache_size = -16000;
            """)

        try executeUnchecked("""
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                created_at REAL NOT NULL,
                last_copied_at REAL NOT NULL,
                last_opened_at REAL,
                source_bundle_id TEXT NOT NULL,
                source_app_name TEXT NOT NULL,
                title TEXT NOT NULL,
                plain_text TEXT,
                rtf_data BLOB,
                url TEXT,
                color_hex TEXT,
                svg_markup TEXT,
                blob_path TEXT,
                thumbnail_path TEXT,
                pixel_width INTEGER,
                pixel_height INTEGER,
                byte_size INTEGER NOT NULL DEFAULT 0,
                ocr_text TEXT,
                link_meta_json TEXT,
                is_favorite INTEGER NOT NULL DEFAULT 0,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                keyboard_slot INTEGER,
                inline_trigger TEXT,
                reminder_json TEXT,
                content_hash TEXT NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_clips_last_copied ON clips(is_pinned DESC, last_copied_at DESC);
            CREATE INDEX IF NOT EXISTS idx_clips_hash ON clips(content_hash);
            CREATE INDEX IF NOT EXISTS idx_clips_kind ON clips(kind);
            CREATE INDEX IF NOT EXISTS idx_clips_app ON clips(source_bundle_id);
            CREATE INDEX IF NOT EXISTS idx_clips_fav ON clips(is_favorite) WHERE is_favorite = 1;
            CREATE INDEX IF NOT EXISTS idx_clips_trigger ON clips(inline_trigger) WHERE inline_trigger IS NOT NULL;
            CREATE INDEX IF NOT EXISTS idx_clips_opened ON clips(last_opened_at DESC) WHERE last_opened_at IS NOT NULL;

            CREATE TABLE IF NOT EXISTS collections (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                color_tint TEXT NOT NULL,
                sort_index INTEGER NOT NULL DEFAULT 0,
                created_at REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS clip_collections (
                clip_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                PRIMARY KEY (clip_id, collection_id)
            );

            CREATE INDEX IF NOT EXISTS idx_clip_collections_col ON clip_collections(collection_id);

            CREATE TABLE IF NOT EXISTS clip_children (
                parent_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                child_id TEXT NOT NULL REFERENCES clips(id) ON DELETE CASCADE,
                position INTEGER NOT NULL,
                PRIMARY KEY (parent_id, child_id)
            );

            CREATE VIRTUAL TABLE IF NOT EXISTS clips_fts USING fts5(
                clip_id UNINDEXED,
                title,
                plain_text,
                ocr_text,
                url,
                color_hex,
                source_app_name,
                tokenize='unicode61 remove_diacritics 2',
                prefix='2 3'
            );
            """)
    }

    private func executeUnchecked(_ sql: String) throws {
        guard let db else { throw DatabaseError.openFailed("Closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQL error"
            sqlite3_free(errMsg)
            throw DatabaseError.executeFailed(msg)
        }
    }

    // MARK: - Insert / Dedupe

    public func insertOrDedupe(_ clip: Clip) throws -> InsertResult {
        try queue.sync {
            // Check existing clip with same content_hash
            if let existingID = try findClipIDByHashUnchecked(clip.contentHash) {
                let now = clip.lastCopiedAt.timeIntervalSince1970
                try runStatement("UPDATE clips SET last_copied_at = ? WHERE id = ?;") { stmt in
                    sqlite3_bind_double(stmt, 1, now)
                    sqlite3_bind_text(stmt, 2, existingID.uuidString, -1, SQLITE_TRANSIENT)
                }
                // Clean up newly created duplicate blobs if they differ from existing
                if var updated = try fetchClipUnchecked(id: existingID) {
                    if let newBlob = clip.blobPath, newBlob != updated.blobPath {
                        blobStore.deleteBlob(at: newBlob)
                    }
                    if let newThumb = clip.thumbnailPath, newThumb != updated.thumbnailPath {
                        blobStore.deleteBlob(at: newThumb)
                    }
                    updated.lastCopiedAt = clip.lastCopiedAt
                    return InsertResult(clip: updated, wasDeduped: true)
                }
            }

            try insertClipUnchecked(clip)
            return InsertResult(clip: clip, wasDeduped: false)
        }
    }

    /// Bulk insert helper (wrapped in a single SQLite transaction) useful for imports and benchmarks.
    public func bulkInsert(_ clips: [Clip]) throws {
        try queue.sync {
            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for clip in clips {
                    try insertClipUnchecked(clip)
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
        }
    }

    private func insertClipUnchecked(_ clip: Clip) throws {
        let sql = """
            INSERT INTO clips (
                id, kind, created_at, last_copied_at, last_opened_at,
                source_bundle_id, source_app_name, title, plain_text, rtf_data,
                url, color_hex, svg_markup, blob_path, thumbnail_path,
                pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                content_hash
            ) VALUES (
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?, ?, ?, ?, ?,
                ?
            );
            """
        try runStatement(sql) { stmt in
            bindClip(clip, to: stmt)
        }
        try upsertFTSUnchecked(clip)
        try replaceClipCollectionsUnchecked(clipID: clip.id, collectionIDs: clip.collectionIDs)
        try replaceClipChildrenUnchecked(parentID: clip.id, childIDs: clip.childIDs)
    }

    public func update(_ clip: Clip) throws {
        try queue.sync {
            // If assigning a custom keyboardSlot, clear it from any other clip first
            if let slot = clip.keyboardSlot {
                try runStatement("UPDATE clips SET keyboard_slot = NULL WHERE keyboard_slot = ? AND id != ?;") { stmt in
                    sqlite3_bind_int(stmt, 1, Int32(slot))
                    sqlite3_bind_text(stmt, 2, clip.id.uuidString, -1, SQLITE_TRANSIENT)
                }
            }

            let sql = """
                UPDATE clips SET
                    kind = ?, created_at = ?, last_copied_at = ?, last_opened_at = ?,
                    source_bundle_id = ?, source_app_name = ?, title = ?, plain_text = ?, rtf_data = ?,
                    url = ?, color_hex = ?, svg_markup = ?, blob_path = ?, thumbnail_path = ?,
                    pixel_width = ?, pixel_height = ?, byte_size = ?, ocr_text = ?, link_meta_json = ?,
                    is_favorite = ?, is_pinned = ?, keyboard_slot = ?, inline_trigger = ?, reminder_json = ?,
                    content_hash = ?
                WHERE id = ?;
                """
            try runStatement(sql) { stmt in
                sqlite3_bind_text(stmt, 1, clip.kind.rawValue, -1, SQLITE_TRANSIENT)
                sqlite3_bind_double(stmt, 2, clip.createdAt.timeIntervalSince1970)
                sqlite3_bind_double(stmt, 3, clip.lastCopiedAt.timeIntervalSince1970)
                bindOptionalDouble(stmt, 4, clip.lastOpenedAt?.timeIntervalSince1970)
                sqlite3_bind_text(stmt, 5, clip.sourceBundleID, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 6, clip.sourceAppName, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 7, clip.title, -1, SQLITE_TRANSIENT)
                bindOptionalText(stmt, 8, clip.plainText)
                bindOptionalData(stmt, 9, clip.rtfData)
                bindOptionalText(stmt, 10, clip.url)
                bindOptionalText(stmt, 11, clip.colorHex)
                bindOptionalText(stmt, 12, clip.svgMarkup)
                bindOptionalText(stmt, 13, clip.blobPath)
                bindOptionalText(stmt, 14, clip.thumbnailPath)
                bindOptionalInt(stmt, 15, clip.pixelSize?.width)
                bindOptionalInt(stmt, 16, clip.pixelSize?.height)
                sqlite3_bind_int64(stmt, 17, clip.byteSize)
                bindOptionalText(stmt, 18, clip.ocrText)
                bindOptionalText(stmt, 19, encodeJSON(clip.linkMeta))
                sqlite3_bind_int(stmt, 20, clip.isFavorite ? 1 : 0)
                sqlite3_bind_int(stmt, 21, clip.isPinned ? 1 : 0)
                bindOptionalInt(stmt, 22, clip.keyboardSlot)
                bindOptionalText(stmt, 23, clip.inlineTrigger)
                bindOptionalText(stmt, 24, encodeJSON(clip.reminder))
                sqlite3_bind_text(stmt, 25, clip.contentHash, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 26, clip.id.uuidString, -1, SQLITE_TRANSIENT)
            }
            try upsertFTSUnchecked(clip)
            try replaceClipCollectionsUnchecked(clipID: clip.id, collectionIDs: clip.collectionIDs)
            try replaceClipChildrenUnchecked(parentID: clip.id, childIDs: clip.childIDs)
        }
    }

    public func updateOCRText(clipID: UUID, ocrText: String) throws {
        try queue.sync {
            try runStatement("UPDATE clips SET ocr_text = ? WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, ocrText, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, clipID.uuidString, -1, SQLITE_TRANSIENT)
            }
            if let clip = try fetchClipUnchecked(id: clipID) {
                try upsertFTSUnchecked(clip)
            }
        }
    }

    public func updateLinkMeta(clipID: UUID, linkMeta: ClipLinkMeta, title: String?, thumbnailPath: String?) throws {
        try queue.sync {
            try runStatement("""
                UPDATE clips
                SET link_meta_json = ?,
                    title = COALESCE(?, title),
                    thumbnail_path = COALESCE(?, thumbnail_path)
                WHERE id = ?;
                """) { stmt in
                bindOptionalText(stmt, 1, encodeJSON(linkMeta))
                bindOptionalText(stmt, 2, title)
                bindOptionalText(stmt, 3, thumbnailPath)
                sqlite3_bind_text(stmt, 4, clipID.uuidString, -1, SQLITE_TRANSIENT)
            }
            if let clip = try fetchClipUnchecked(id: clipID) {
                try upsertFTSUnchecked(clip)
            }
        }
    }

    public func markOpened(clipID: UUID, at date: Date = Date()) throws {
        try queue.sync {
            try runStatement("UPDATE clips SET last_opened_at = ? WHERE id = ?;") { stmt in
                sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
                sqlite3_bind_text(stmt, 2, clipID.uuidString, -1, SQLITE_TRANSIENT)
            }
        }
    }

    public func delete(ids: [UUID]) throws {
        guard !ids.isEmpty else { return }
        try queue.sync {
            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for id in ids {
                    if let clip = try fetchClipUnchecked(id: id) {
                        blobStore.deleteBlob(at: clip.blobPath)
                        blobStore.deleteBlob(at: clip.thumbnailPath)
                        blobStore.deleteBlob(at: clip.linkMeta?.faviconPath)
                    }
                    try runStatement("DELETE FROM clips_fts WHERE clip_id = ?;") { stmt in
                        sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT)
                    }
                    try runStatement("DELETE FROM clips WHERE id = ?;") { stmt in
                        sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT)
                    }
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
        }
    }

    // MARK: - Queries & Full-Text Search

    public func fetchClip(id: UUID) throws -> Clip? {
        try queue.sync {
            try fetchClipUnchecked(id: id)
        }
    }

    public func fetchClips(ids: [UUID]) throws -> [Clip] {
        guard !ids.isEmpty else { return [] }
        return try queue.sync {
            var results: [Clip] = []
            for id in ids {
                if let clip = try fetchClipUnchecked(id: id) {
                    results.append(clip)
                }
            }
            return results
        }
    }

    public func search(filter: ClipFilter = ClipFilter()) throws -> [Clip] {
        try queue.sync {
            var joins = ""
            var clauses: [String] = []
            var bindings: [(OpaquePointer, Int32) -> Void] = []

            let trimmedQuery = filter.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedQuery.isEmpty {
                let ftsQuery = buildFTSQuery(trimmedQuery)
                joins += " INNER JOIN clips_fts f ON f.clip_id = c.id "
                clauses.append("clips_fts MATCH ?")
                bindings.append { stmt, idx in
                    sqlite3_bind_text(stmt, idx, ftsQuery, -1, SQLITE_TRANSIENT)
                }
            }

            if let kind = filter.kind {
                clauses.append("c.kind = ?")
                bindings.append { stmt, idx in
                    sqlite3_bind_text(stmt, idx, kind.rawValue, -1, SQLITE_TRANSIENT)
                }
            }

            if let colID = filter.collectionID {
                joins += " INNER JOIN clip_collections cc ON cc.clip_id = c.id "
                clauses.append("cc.collection_id = ?")
                bindings.append { stmt, idx in
                    sqlite3_bind_text(stmt, idx, colID.uuidString, -1, SQLITE_TRANSIENT)
                }
            }

            if let bundleID = filter.sourceBundleID, !bundleID.isEmpty {
                clauses.append("c.source_bundle_id = ?")
                bindings.append { stmt, idx in
                    sqlite3_bind_text(stmt, idx, bundleID, -1, SQLITE_TRANSIENT)
                }
            }

            if filter.favoritesOnly {
                clauses.append("c.is_favorite = 1")
            }

            if filter.recentOpenedOnly {
                clauses.append("c.last_opened_at IS NOT NULL")
            }

            let whereClause = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
            let orderClause = filter.recentOpenedOnly
                ? " ORDER BY c.last_opened_at DESC "
                : " ORDER BY c.is_pinned DESC, c.last_copied_at DESC "

            let sql = """
                SELECT c.id, c.kind, c.created_at, c.last_copied_at, c.last_opened_at,
                       c.source_bundle_id, c.source_app_name, c.title, c.plain_text, c.rtf_data,
                       c.url, c.color_hex, c.svg_markup, c.blob_path, c.thumbnail_path,
                       c.pixel_width, c.pixel_height, c.byte_size, c.ocr_text, c.link_meta_json,
                       c.is_favorite, c.is_pinned, c.keyboard_slot, c.inline_trigger, c.reminder_json,
                       c.content_hash
                FROM clips c
                \(joins)
                \(whereClause)
                \(orderClause)
                LIMIT ?;
                """

            var clips: [Clip] = []
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }

            var idx: Int32 = 1
            for binder in bindings {
                binder(stmt, idx)
                idx += 1
            }
            sqlite3_bind_int(stmt, idx, Int32(filter.limit))

            while sqlite3_step(stmt) == SQLITE_ROW {
                clips.append(readClipRow(stmt))
            }

            if !clips.isEmpty {
                try hydrateRelationsUnchecked(&clips)
            }
            return clips
        }
    }

    public func fetchRecentForSlots(limit: Int = 10) throws -> [Int: Clip] {
        queue.sync {
            // 1. Custom slots take priority
            var result: [Int: Clip] = [:]
            var stmt: OpaquePointer?
            let customSQL = """
                SELECT id, kind, created_at, last_copied_at, last_opened_at,
                       source_bundle_id, source_app_name, title, plain_text, rtf_data,
                       url, color_hex, svg_markup, blob_path, thumbnail_path,
                       pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                       is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                       content_hash
                FROM clips WHERE keyboard_slot IS NOT NULL;
                """
            if sqlite3_prepare_v2(db, customSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let clip = readClipRow(stmt)
                    if let slot = clip.keyboardSlot, (0...9).contains(slot) {
                        result[slot] = clip
                    }
                }
            }

            // 2. Fill remaining slots 0..9 with most recent clips
            let recentSQL = """
                SELECT id, kind, created_at, last_copied_at, last_opened_at,
                       source_bundle_id, source_app_name, title, plain_text, rtf_data,
                       url, color_hex, svg_markup, blob_path, thumbnail_path,
                       pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                       is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                       content_hash
                FROM clips ORDER BY last_copied_at DESC LIMIT 20;
                """
            var recentClips: [Clip] = []
            var recentStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, recentSQL, -1, &recentStmt, nil) == SQLITE_OK, let recentStmt {
                defer { sqlite3_finalize(recentStmt) }
                while sqlite3_step(recentStmt) == SQLITE_ROW {
                    recentClips.append(readClipRow(recentStmt))
                }
            }

            let usedIDs = Set(result.values.map(\.id))
            var recentIter = recentClips.filter { !usedIDs.contains($0.id) }.makeIterator()
            for slot in 0..<min(limit, 10) where result[slot] == nil {
                if let next = recentIter.next() {
                    result[slot] = next
                }
            }
            return result
        }
    }

    public func totalClipCount() throws -> Int {
        try queue.sync {
            try scalarInt("SELECT COUNT(*) FROM clips;")
        }
    }

    public func favoriteCount() throws -> Int {
        try queue.sync {
            try scalarInt("SELECT COUNT(*) FROM clips WHERE is_favorite = 1;")
        }
    }

    public func kindCounts() throws -> [ClipKind: Int] {
        try queue.sync {
            var counts: [ClipKind: Int] = [:]
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT kind, COUNT(*) FROM clips GROUP BY kind;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0),
                   let kind = ClipKind(rawValue: String(cString: cStr)) {
                    counts[kind] = Int(sqlite3_column_int(stmt, 1))
                }
            }
            return counts
        }
    }

    public func sourceAppSummaries() throws -> [AppSourceSummary] {
        try queue.sync {
            var items: [AppSourceSummary] = []
            var stmt: OpaquePointer?
            let sql = """
                SELECT source_bundle_id, MAX(source_app_name), COUNT(*) as cnt
                FROM clips
                WHERE source_bundle_id != ''
                GROUP BY source_bundle_id
                ORDER BY cnt DESC;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let bid = columnText(stmt, 0) ?? ""
                let name = columnText(stmt, 1) ?? bid
                let count = Int(sqlite3_column_int(stmt, 2))
                items.append(AppSourceSummary(bundleID: bid, appName: name, count: count))
            }
            return items
        }
    }

    // MARK: - Collections

    public func fetchCollections() throws -> [ClipCollection] {
        try queue.sync {
            var result: [ClipCollection] = []
            var stmt: OpaquePointer?
            let sql = "SELECT id, name, color_tint, sort_index, created_at FROM collections ORDER BY sort_index ASC, created_at ASC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = columnText(stmt, 0), let id = UUID(uuidString: idStr) else { continue }
                let name = columnText(stmt, 1) ?? "Collection"
                let tintRaw = columnText(stmt, 2) ?? CollectionTint.blue.rawValue
                let tint = CollectionTint(rawValue: tintRaw) ?? .blue
                let sortIndex = Int(sqlite3_column_int(stmt, 3))
                let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
                result.append(ClipCollection(id: id, name: name, colorTint: tint, sortIndex: sortIndex, createdAt: createdAt))
            }
            return result
        }
    }

    public func collectionClipCounts() throws -> [UUID: Int] {
        try queue.sync {
            var counts: [UUID: Int] = [:]
            var stmt: OpaquePointer?
            let sql = "SELECT collection_id, COUNT(*) FROM clip_collections GROUP BY collection_id;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let str = columnText(stmt, 0), let uuid = UUID(uuidString: str) {
                    counts[uuid] = Int(sqlite3_column_int(stmt, 1))
                }
            }
            return counts
        }
    }

    public func upsertCollection(_ collection: ClipCollection) throws {
        try queue.sync {
            let sql = """
                INSERT INTO collections (id, name, color_tint, sort_index, created_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    color_tint = excluded.color_tint,
                    sort_index = excluded.sort_index;
                """
            try runStatement(sql) { stmt in
                sqlite3_bind_text(stmt, 1, collection.id.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, collection.name, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 3, collection.colorTint.rawValue, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 4, Int32(collection.sortIndex))
                sqlite3_bind_double(stmt, 5, collection.createdAt.timeIntervalSince1970)
            }
        }
    }

    public func deleteCollection(id: UUID) throws {
        try queue.sync {
            try runStatement("DELETE FROM collections WHERE id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT)
            }
        }
    }

    public func reorderCollections(_ orderedIDs: [UUID]) throws {
        try queue.sync {
            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for (index, id) in orderedIDs.enumerated() {
                    try runStatement("UPDATE collections SET sort_index = ? WHERE id = ?;") { stmt in
                        sqlite3_bind_int(stmt, 1, Int32(index))
                        sqlite3_bind_text(stmt, 2, id.uuidString, -1, SQLITE_TRANSIENT)
                    }
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
        }
    }

    public func addClips(_ clipIDs: [UUID], toCollection collectionID: UUID) throws {
        try queue.sync {
            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for clipID in clipIDs {
                    try runStatement("INSERT OR IGNORE INTO clip_collections (clip_id, collection_id) VALUES (?, ?);") { stmt in
                        sqlite3_bind_text(stmt, 1, clipID.uuidString, -1, SQLITE_TRANSIENT)
                        sqlite3_bind_text(stmt, 2, collectionID.uuidString, -1, SQLITE_TRANSIENT)
                    }
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
        }
    }

    public func removeClip(_ clipID: UUID, fromCollection collectionID: UUID) throws {
        try queue.sync {
            try runStatement("DELETE FROM clip_collections WHERE clip_id = ? AND collection_id = ?;") { stmt in
                sqlite3_bind_text(stmt, 1, clipID.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, collectionID.uuidString, -1, SQLITE_TRANSIENT)
            }
        }
    }

    // MARK: - Inline Triggers & Reminders

    public func fetchInlineTriggerMap() throws -> [String: Clip] {
        try queue.sync {
            var map: [String: Clip] = [:]
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, kind, created_at, last_copied_at, last_opened_at,
                       source_bundle_id, source_app_name, title, plain_text, rtf_data,
                       url, color_hex, svg_markup, blob_path, thumbnail_path,
                       pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                       is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                       content_hash
                FROM clips WHERE inline_trigger IS NOT NULL AND inline_trigger != '';
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                let clip = readClipRow(stmt)
                if let trigger = clip.inlineTrigger {
                    map[trigger] = clip
                }
            }
            return map
        }
    }

    public func isInlineTriggerAvailable(_ trigger: String, excludingClipID: UUID? = nil) throws -> Bool {
        try queue.sync {
            var stmt: OpaquePointer?
            let sql = "SELECT id FROM clips WHERE lower(inline_trigger) = lower(?);"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, trigger, -1, SQLITE_TRANSIENT)
            if sqlite3_step(stmt) == SQLITE_ROW {
                if let idStr = columnText(stmt, 0), let foundID = UUID(uuidString: idStr) {
                    return foundID == excludingClipID
                }
                return false
            }
            return true
        }
    }

    public func fetchClipsWithReminders() throws -> [Clip] {
        try queue.sync {
            var clips: [Clip] = []
            var stmt: OpaquePointer?
            let sql = """
                SELECT id, kind, created_at, last_copied_at, last_opened_at,
                       source_bundle_id, source_app_name, title, plain_text, rtf_data,
                       url, color_hex, svg_markup, blob_path, thumbnail_path,
                       pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                       is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                       content_hash
                FROM clips WHERE reminder_json IS NOT NULL;
                """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                clips.append(readClipRow(stmt))
            }
            return clips
        }
    }

    // MARK: - Retention & Clearing

    @discardableResult
    public func purgeExpired(policy: RetentionPolicy, now: Date = Date()) throws -> Int {
        guard let days = policy.days else { return 0 }
        let cutoff = now.addingTimeInterval(-Double(days) * 86400).timeIntervalSince1970

        return try queue.sync {
            // Find expired clips that are NOT protected:
            // not favorite, not pinned, no keyboard slot, no inline trigger, no reminder, not in any collection
            let selectSQL = """
                SELECT c.id, c.blob_path, c.thumbnail_path, c.link_meta_json
                FROM clips c
                WHERE c.last_copied_at < ?
                  AND c.is_favorite = 0
                  AND c.is_pinned = 0
                  AND c.keyboard_slot IS NULL
                  AND (c.inline_trigger IS NULL OR c.inline_trigger = '')
                  AND c.reminder_json IS NULL
                  AND NOT EXISTS (SELECT 1 FROM clip_collections cc WHERE cc.clip_id = c.id);
                """

            var toDelete: [(String, String?, String?, String?)] = []
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            sqlite3_bind_double(stmt, 1, cutoff)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = columnText(stmt, 0) ?? ""
                let blob = columnText(stmt, 1)
                let thumb = columnText(stmt, 2)
                let linkMetaJSON = columnText(stmt, 3)
                toDelete.append((id, blob, thumb, linkMetaJSON))
            }
            sqlite3_finalize(stmt)

            guard !toDelete.isEmpty else { return 0 }

            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for (id, blob, thumb, linkMetaJSON) in toDelete {
                    blobStore.deleteBlob(at: blob)
                    blobStore.deleteBlob(at: thumb)
                    if let meta: ClipLinkMeta = decodeJSON(linkMetaJSON) {
                        blobStore.deleteBlob(at: meta.faviconPath)
                    }
                    try runStatement("DELETE FROM clips_fts WHERE clip_id = ?;") { s in
                        sqlite3_bind_text(s, 1, id, -1, SQLITE_TRANSIENT)
                    }
                    try runStatement("DELETE FROM clips WHERE id = ?;") { s in
                        sqlite3_bind_text(s, 1, id, -1, SQLITE_TRANSIENT)
                    }
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
            return toDelete.count
        }
    }

    @discardableResult
    public func clearHistory(scope: ClearHistoryScope, now: Date = Date()) throws -> Int {
        return try queue.sync {
            let condition: String
            var cutoff: Double?
            switch scope {
            case .lastHour:
                cutoff = now.addingTimeInterval(-3600).timeIntervalSince1970
                condition = "last_copied_at >= ?"
            case .today:
                cutoff = Calendar.current.startOfDay(for: now).timeIntervalSince1970
                condition = "last_copied_at >= ?"
            case .allNonFavorites:
                condition = "is_favorite = 0 AND is_pinned = 0"
            case .everything:
                condition = "1 = 1"
            }

            let selectSQL = "SELECT id, blob_path, thumbnail_path, link_meta_json FROM clips WHERE \(condition);"
            var targets: [(String, String?, String?, String?)] = []
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw DatabaseError.prepareFailed(lastErrorMessage())
            }
            if let cutoff {
                sqlite3_bind_double(stmt, 1, cutoff)
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                targets.append((columnText(stmt, 0) ?? "", columnText(stmt, 1), columnText(stmt, 2), columnText(stmt, 3)))
            }
            sqlite3_finalize(stmt)

            guard !targets.isEmpty else { return 0 }

            try executeUnchecked("BEGIN TRANSACTION;")
            do {
                for (id, blob, thumb, linkMetaJSON) in targets {
                    blobStore.deleteBlob(at: blob)
                    blobStore.deleteBlob(at: thumb)
                    if let meta: ClipLinkMeta = decodeJSON(linkMetaJSON) {
                        blobStore.deleteBlob(at: meta.faviconPath)
                    }
                    try runStatement("DELETE FROM clips_fts WHERE clip_id = ?;") { s in
                        sqlite3_bind_text(s, 1, id, -1, SQLITE_TRANSIENT)
                    }
                    try runStatement("DELETE FROM clips WHERE id = ?;") { s in
                        sqlite3_bind_text(s, 1, id, -1, SQLITE_TRANSIENT)
                    }
                }
                try executeUnchecked("COMMIT;")
            } catch {
                try? executeUnchecked("ROLLBACK;")
                throw error
            }
            return targets.count
        }
    }

    // MARK: - Internal Helpers

    private func findClipIDByHashUnchecked(_ hash: String) throws -> UUID? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id FROM clips WHERE content_hash = ? LIMIT 1;", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            throw DatabaseError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, hash, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) == SQLITE_ROW, let str = columnText(stmt, 0) {
            return UUID(uuidString: str)
        }
        return nil
    }

    private func fetchClipUnchecked(id: UUID) throws -> Clip? {
        let sql = """
            SELECT id, kind, created_at, last_copied_at, last_opened_at,
                   source_bundle_id, source_app_name, title, plain_text, rtf_data,
                   url, color_hex, svg_markup, blob_path, thumbnail_path,
                   pixel_width, pixel_height, byte_size, ocr_text, link_meta_json,
                   is_favorite, is_pinned, keyboard_slot, inline_trigger, reminder_json,
                   content_hash
            FROM clips WHERE id = ? LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, id.uuidString, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) == SQLITE_ROW {
            var list = [readClipRow(stmt)]
            try hydrateRelationsUnchecked(&list)
            return list.first
        }
        return nil
    }

    private func hydrateRelationsUnchecked(_ clips: inout [Clip]) throws {
        guard !clips.isEmpty else { return }
        let placeholders = clips.map { _ in "?" }.joined(separator: ",")
        var indexByID: [UUID: Int] = [:]
        for (i, clip) in clips.enumerated() {
            indexByID[clip.id] = i
        }

        // Collections
        let colSQL = "SELECT clip_id, collection_id FROM clip_collections WHERE clip_id IN (\(placeholders));"
        var colStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, colSQL, -1, &colStmt, nil) == SQLITE_OK, let colStmt {
            defer { sqlite3_finalize(colStmt) }
            for (i, clip) in clips.enumerated() {
                sqlite3_bind_text(colStmt, Int32(i + 1), clip.id.uuidString, -1, SQLITE_TRANSIENT)
            }
            while sqlite3_step(colStmt) == SQLITE_ROW {
                if let cidStr = columnText(colStmt, 0), let cid = UUID(uuidString: cidStr),
                   let colStr = columnText(colStmt, 1), let colID = UUID(uuidString: colStr),
                   let idx = indexByID[cid] {
                    clips[idx].collectionIDs.append(colID)
                }
            }
        }

        // Multi-clip children
        let childSQL = "SELECT parent_id, child_id FROM clip_children WHERE parent_id IN (\(placeholders)) ORDER BY position ASC;"
        var childStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, childSQL, -1, &childStmt, nil) == SQLITE_OK, let childStmt {
            defer { sqlite3_finalize(childStmt) }
            for (i, clip) in clips.enumerated() {
                sqlite3_bind_text(childStmt, Int32(i + 1), clip.id.uuidString, -1, SQLITE_TRANSIENT)
            }
            while sqlite3_step(childStmt) == SQLITE_ROW {
                if let pidStr = columnText(childStmt, 0), let pid = UUID(uuidString: pidStr),
                   let chStr = columnText(childStmt, 1), let chID = UUID(uuidString: chStr),
                   let idx = indexByID[pid] {
                    clips[idx].childIDs.append(chID)
                }
            }
        }
    }

    private func upsertFTSUnchecked(_ clip: Clip) throws {
        try runStatement("DELETE FROM clips_fts WHERE clip_id = ?;") { stmt in
            sqlite3_bind_text(stmt, 1, clip.id.uuidString, -1, SQLITE_TRANSIENT)
        }
        try runStatement("""
            INSERT INTO clips_fts (clip_id, title, plain_text, ocr_text, url, color_hex, source_app_name)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """) { stmt in
            sqlite3_bind_text(stmt, 1, clip.id.uuidString, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, clip.title, -1, SQLITE_TRANSIENT)
            bindOptionalText(stmt, 3, clip.plainText)
            bindOptionalText(stmt, 4, clip.ocrText)
            bindOptionalText(stmt, 5, clip.url)
            bindOptionalText(stmt, 6, clip.colorHex)
            sqlite3_bind_text(stmt, 7, clip.sourceAppName, -1, SQLITE_TRANSIENT)
        }
    }

    private func replaceClipCollectionsUnchecked(clipID: UUID, collectionIDs: [UUID]) throws {
        try runStatement("DELETE FROM clip_collections WHERE clip_id = ?;") { stmt in
            sqlite3_bind_text(stmt, 1, clipID.uuidString, -1, SQLITE_TRANSIENT)
        }
        for colID in collectionIDs {
            try runStatement("INSERT OR IGNORE INTO clip_collections (clip_id, collection_id) VALUES (?, ?);") { stmt in
                sqlite3_bind_text(stmt, 1, clipID.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, colID.uuidString, -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func replaceClipChildrenUnchecked(parentID: UUID, childIDs: [UUID]) throws {
        try runStatement("DELETE FROM clip_children WHERE parent_id = ?;") { stmt in
            sqlite3_bind_text(stmt, 1, parentID.uuidString, -1, SQLITE_TRANSIENT)
        }
        for (idx, childID) in childIDs.enumerated() {
            try runStatement("INSERT OR IGNORE INTO clip_children (parent_id, child_id, position) VALUES (?, ?, ?);") { stmt in
                sqlite3_bind_text(stmt, 1, parentID.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, childID.uuidString, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 3, Int32(idx))
            }
        }
    }

    private func buildFTSQuery(_ input: String) -> String {
        // Tokenize user input into safe FTS5 prefix terms so typing "fig" matches "Figma"
        let tokens = input
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if tokens.isEmpty {
            let escaped = input.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }

    private func bindClip(_ clip: Clip, to stmt: OpaquePointer) {
        sqlite3_bind_text(stmt, 1, clip.id.uuidString, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, clip.kind.rawValue, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(stmt, 3, clip.createdAt.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 4, clip.lastCopiedAt.timeIntervalSince1970)
        bindOptionalDouble(stmt, 5, clip.lastOpenedAt?.timeIntervalSince1970)
        sqlite3_bind_text(stmt, 6, clip.sourceBundleID, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 7, clip.sourceAppName, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 8, clip.title, -1, SQLITE_TRANSIENT)
        bindOptionalText(stmt, 9, clip.plainText)
        bindOptionalData(stmt, 10, clip.rtfData)
        bindOptionalText(stmt, 11, clip.url)
        bindOptionalText(stmt, 12, clip.colorHex)
        bindOptionalText(stmt, 13, clip.svgMarkup)
        bindOptionalText(stmt, 14, clip.blobPath)
        bindOptionalText(stmt, 15, clip.thumbnailPath)
        bindOptionalInt(stmt, 16, clip.pixelSize?.width)
        bindOptionalInt(stmt, 17, clip.pixelSize?.height)
        sqlite3_bind_int64(stmt, 18, clip.byteSize)
        bindOptionalText(stmt, 19, clip.ocrText)
        bindOptionalText(stmt, 20, encodeJSON(clip.linkMeta))
        sqlite3_bind_int(stmt, 21, clip.isFavorite ? 1 : 0)
        sqlite3_bind_int(stmt, 22, clip.isPinned ? 1 : 0)
        bindOptionalInt(stmt, 23, clip.keyboardSlot)
        bindOptionalText(stmt, 24, clip.inlineTrigger)
        bindOptionalText(stmt, 25, encodeJSON(clip.reminder))
        sqlite3_bind_text(stmt, 26, clip.contentHash, -1, SQLITE_TRANSIENT)
    }

    private func readClipRow(_ stmt: OpaquePointer) -> Clip {
        let id = UUID(uuidString: columnText(stmt, 0) ?? "") ?? UUID()
        let kind = ClipKind(rawValue: columnText(stmt, 1) ?? "") ?? .text
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
        let lastCopiedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
        let lastOpenedAt: Date? = sqlite3_column_type(stmt, 4) == SQLITE_NULL
            ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        let sourceBundleID = columnText(stmt, 5) ?? ""
        let sourceAppName = columnText(stmt, 6) ?? "Unknown"
        let title = columnText(stmt, 7) ?? "Untitled"
        let plainText = columnText(stmt, 8)
        let rtfData = columnData(stmt, 9)
        let url = columnText(stmt, 10)
        let colorHex = columnText(stmt, 11)
        let svgMarkup = columnText(stmt, 12)
        let blobPath = columnText(stmt, 13)
        let thumbnailPath = columnText(stmt, 14)

        let pixelSize: PixelSize?
        if sqlite3_column_type(stmt, 15) != SQLITE_NULL && sqlite3_column_type(stmt, 16) != SQLITE_NULL {
            pixelSize = PixelSize(width: Int(sqlite3_column_int(stmt, 15)), height: Int(sqlite3_column_int(stmt, 16)))
        } else {
            pixelSize = nil
        }

        let byteSize = sqlite3_column_int64(stmt, 17)
        let ocrText = columnText(stmt, 18)
        let linkMeta: ClipLinkMeta? = decodeJSON(columnText(stmt, 19))
        let isFavorite = sqlite3_column_int(stmt, 20) != 0
        let isPinned = sqlite3_column_int(stmt, 21) != 0
        let keyboardSlot: Int? = sqlite3_column_type(stmt, 22) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 22))
        let inlineTrigger = columnText(stmt, 23)
        let reminder: ClipReminder? = decodeJSON(columnText(stmt, 24))
        let contentHash = columnText(stmt, 25) ?? ""

        return Clip(
            id: id,
            kind: kind,
            createdAt: createdAt,
            lastCopiedAt: lastCopiedAt,
            lastOpenedAt: lastOpenedAt,
            sourceBundleID: sourceBundleID,
            sourceAppName: sourceAppName,
            title: title,
            plainText: plainText,
            rtfData: rtfData,
            url: url,
            colorHex: colorHex,
            svgMarkup: svgMarkup,
            blobPath: blobPath,
            thumbnailPath: thumbnailPath,
            pixelSize: pixelSize,
            byteSize: byteSize,
            ocrText: ocrText,
            linkMeta: linkMeta,
            isFavorite: isFavorite,
            isPinned: isPinned,
            keyboardSlot: keyboardSlot,
            inlineTrigger: inlineTrigger,
            reminder: reminder,
            collectionIDs: [],
            childIDs: [],
            contentHash: contentHash
        )
    }

    private func runStatement(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt)
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw DatabaseError.executeFailed(lastErrorMessage())
        }
    }

    private func scalarInt(_ sql: String) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DatabaseError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    private func bindOptionalText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalInt(_ stmt: OpaquePointer, _ index: Int32, _ value: Int?) {
        if let value {
            sqlite3_bind_int(stmt, index, Int32(value))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double?) {
        if let value {
            sqlite3_bind_double(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalData(_ stmt: OpaquePointer, _ index: Int32, _ value: Data?) {
        if let value {
            _ = value.withUnsafeBytes { ptr in
                sqlite3_bind_blob(stmt, index, ptr.baseAddress, Int32(value.count), SQLITE_TRANSIENT)
            }
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: ptr)
    }

    private func columnData(_ stmt: OpaquePointer, _ index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, index) else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return Data(bytes: ptr, count: count)
    }

    private func encodeJSON<T: Encodable>(_ value: T?) -> String? {
        guard let value, let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func decodeJSON<T: Decodable>(_ string: String?) -> T? {
        guard let string, let data = string.data(using: .utf8) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database closed" }
        return String(cString: sqlite3_errmsg(db))
    }
}
