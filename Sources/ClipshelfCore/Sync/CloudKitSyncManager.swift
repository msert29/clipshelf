import Foundation
import CloudKit

/// Optional Phase 7 CloudKit private-database sync for clips and collections.
/// Strictly disabled by default so the app performs zero network requests unless opted in.
public final class CloudKitSyncManager: ObservableObject {
    @Published public private(set) var lastSyncDate: Date?
    @Published public private(set) var statusMessage: String = "Off"

    private let database: ClipDatabase
    private let settings: AppSettingsStore
    private let containerIdentifier: String

    public init(
        database: ClipDatabase,
        settings: AppSettingsStore,
        containerIdentifier: String = "iCloud.com.clipshelf.app"
    ) {
        self.database = database
        self.settings = settings
        self.containerIdentifier = containerIdentifier
    }

    public func syncNowIfEnabled() {
        guard settings.cloudKitSyncEnabled else {
            DispatchQueue.main.async { self.statusMessage = "Off" }
            return
        }
        // Only touch CloudKit when running from a properly entitled bundle with iCloud container
        guard Bundle.main.bundleIdentifier != nil else {
            DispatchQueue.main.async { self.statusMessage = "Requires signed app bundle" }
            return
        }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await MainActor.run { self.statusMessage = "Syncing..." }
            let container = CKContainer(identifier: self.containerIdentifier)
            do {
                let status = try await container.accountStatus()
                guard status == .available else {
                    await MainActor.run { self.statusMessage = "iCloud account unavailable" }
                    return
                }
                let privateDB = container.privateCloudDatabase
                let collections = (try? self.database.fetchCollections()) ?? []
                let recentClips = (try? self.database.search(filter: ClipFilter(limit: 200))) ?? []

                var recordsToSave: [CKRecord] = []
                for col in collections {
                    let recordID = CKRecord.ID(recordName: "collection-\(col.id.uuidString)")
                    let record = CKRecord(recordType: "ClipCollection", recordID: recordID)
                    record["name"] = col.name as CKRecordValue
                    record["colorTint"] = col.colorTint.rawValue as CKRecordValue
                    record["sortIndex"] = col.sortIndex as CKRecordValue
                    record["createdAt"] = col.createdAt as CKRecordValue
                    recordsToSave.append(record)
                }

                for clip in recentClips {
                    let recordID = CKRecord.ID(recordName: "clip-\(clip.id.uuidString)")
                    let record = CKRecord(recordType: "ClipItem", recordID: recordID)
                    record["kind"] = clip.kind.rawValue as CKRecordValue
                    record["title"] = clip.title as CKRecordValue
                    record["lastCopiedAt"] = clip.lastCopiedAt as CKRecordValue
                    record["sourceBundleID"] = clip.sourceBundleID as CKRecordValue
                    record["sourceAppName"] = clip.sourceAppName as CKRecordValue
                    record["plainText"] = clip.plainText as CKRecordValue?
                    record["url"] = clip.url as CKRecordValue?
                    record["colorHex"] = clip.colorHex as CKRecordValue?
                    record["isFavorite"] = (clip.isFavorite ? 1 : 0) as CKRecordValue
                    record["isPinned"] = (clip.isPinned ? 1 : 0) as CKRecordValue
                    record["contentHash"] = clip.contentHash as CKRecordValue
                    if let blobPath = clip.blobPath {
                        let url = self.database.blobStore.url(for: blobPath)
                        if FileManager.default.fileExists(atPath: url.path) {
                            record["blobAsset"] = CKAsset(fileURL: url)
                        }
                    }
                    recordsToSave.append(record)
                }

                let op = CKModifyRecordsOperation(recordsToSave: recordsToSave, recordIDsToDelete: nil)
                op.savePolicy = .changedKeys
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    op.modifyRecordsResultBlock = { result in
                        switch result {
                        case .success: cont.resume()
                        case .failure(let err): cont.resume(throwing: err)
                        }
                    }
                    privateDB.add(op)
                }

                await MainActor.run {
                    self.lastSyncDate = Date()
                    self.statusMessage = "Synced \(recentClips.count) clips"
                }
            } catch {
                await MainActor.run {
                    self.statusMessage = "Sync error: \(error.localizedDescription)"
                }
            }
        }
    }
}
